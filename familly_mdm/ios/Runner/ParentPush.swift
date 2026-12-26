import UIKit
import UserNotifications

@MainActor
protocol PushDevice {
  var localAlerts: ParentAlerts? { get }
  func registration(ask: Bool) async throws -> String
  func cancel()
  func unregister()
}

extension PushDevice {
  var localAlerts: ParentAlerts? { nil }
}

/// Keep the current APNs token in memory only. A new process asks Apple again
/// during the first unlocked sync. Subsequent syncs also pick up token changes.
@MainActor
final class ParentPush: PushDevice {
  private let provider: String?
  let localAlerts: ParentAlerts?
  private var token: Data?
  private var pending: CheckedContinuation<Data, Error>?
  private var timeout: Task<Void, Never>?

  init() {
    switch Bundle.main.object(forInfoDictionaryKey: "FamillyAPNsEnvironment") as? String {
    case "development": provider = "apns-sandbox"
    case "production": provider = "apns"
    default: provider = nil
    }
    localAlerts = provider == nil ? ParentAlerts() : nil
  }

  func registration(ask: Bool) async throws -> String {
    let center = UNUserNotificationCenter.current()
    var settings = await center.notificationSettings()
    // An earlier build without APNs could save the preference before iOS ever asked.
    if ask || settings.authorizationStatus == .notDetermined {
      try Task.checkCancellation()
      do { _ = try await center.requestAuthorization(options: [.alert, .sound]) }
      catch { throw ParentError("Impossible de demander l’autorisation des notifications.") }
      settings = await center.notificationSettings()
    }
    guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
      localAlerts?.stop()
      throw ParentError("Autorisez les notifications de Familly Parent dans les réglages de l’iPhone.")
    }
    try Task.checkCancellation()
    guard let provider else { return "redis:poll" }
    let deviceToken: Data
    if let token {
      deviceToken = token
    } else {
      deviceToken = try await withCheckedThrowingContinuation { continuation in
        pending = continuation
        timeout = Task { [weak self] in
          do { try await Task.sleep(nanoseconds: 7_000_000_000) } catch { return }
          self?.registered(nil)
        }
        UIApplication.shared.registerForRemoteNotifications()
      }
    }
    return provider + ":" + deviceToken.map { String(format: "%02x", $0) }.joined()
  }

  func registered(_ value: Data?) {
    timeout?.cancel()
    timeout = nil
    token = value
    if let value {
      pending?.resume(returning: value)
    } else {
      pending?.resume(throwing: ParentError("Inscription Apple impossible. Vérifiez le réseau et la configuration APNs."))
    }
    pending = nil
  }

  func cancel() {
    timeout?.cancel()
    timeout = nil
    pending?.resume(throwing: CancellationError())
    pending = nil
  }

  func unregister() {
    cancel()
    token = nil
    if let localAlerts { localAlerts.stop() }
    else { UIApplication.shared.unregisterForRemoteNotifications() }
    UNUserNotificationCenter.current().removeAllDeliveredNotifications()
  }
}
