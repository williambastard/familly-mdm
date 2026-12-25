import UIKit
import UserNotifications

@MainActor
protocol PushDevice {
  func registration(ask: Bool) async throws -> String
  func cancel()
  func unregister()
}

/// Keep the current APNs token in memory only. A new process asks Apple again
/// during the first unlocked sync. Subsequent syncs also pick up token changes.
@MainActor
final class ParentPush: PushDevice {
  private var token: Data?
  private var pending: CheckedContinuation<Data, Error>?
  private var timeout: Task<Void, Never>?

  func registration(ask: Bool) async throws -> String {
    let provider: String
    switch Bundle.main.object(forInfoDictionaryKey: "FamillyAPNsEnvironment") as? String {
    case "development": provider = "apns-sandbox"
    case "production": provider = "apns"
    default: throw ParentError("Cette version de Familly Parent ne prend pas en charge les notifications Apple.")
    }
    let center = UNUserNotificationCenter.current()
    if ask {
      do { _ = try await center.requestAuthorization(options: [.alert, .sound]) }
      catch { throw ParentError("Impossible de demander l’autorisation des notifications.") }
    }
    let settings = await center.notificationSettings()
    guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
      throw ParentError("Autorisez les notifications de Familly Parent dans les réglages de l’iPhone.")
    }
    try Task.checkCancellation()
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
    UIApplication.shared.unregisterForRemoteNotifications()
    UNUserNotificationCenter.current().removeAllDeliveredNotifications()
  }
}
