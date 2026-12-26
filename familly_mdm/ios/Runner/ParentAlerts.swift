import BackgroundTasks
import Security
import UIKit
import UserNotifications

/// Local alerts for builds signed without APNs. Background work only consumes
/// generic queue signals. It cannot open the inbox or decrypt a request.
@MainActor
final class ParentAlerts {
  private static let identifier = "org.familly.mdm.parent.refresh-alerts"
  private static let item: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: identifier,
    kSecAttrAccount as String: "subscriptions",
  ]

  private struct Subscription: Codable {
    let server: String
    let device: String
    let credentials: [String: String]
  }

  private var generation = 0
  private var scheduled = false
  private var registered = false

  var hasSubscription: Bool {
    SecItemCopyMatching(Self.item as CFDictionary, nil) == errSecSuccess
  }

  static func register(_ alerts: ParentAlerts?) {
    let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
      Task { @MainActor in
        guard let alerts else { task.setTaskCompleted(success: true); return }
        alerts.scheduled = false
        let worker = Task { await alerts.refresh() }
        task.expirationHandler = { worker.cancel() }
        let success = await worker.value
        task.setTaskCompleted(success: success)
      }
    }
    alerts?.registered = registered
    if alerts == nil || !ParentStore().configured {
      BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
      SecItemDelete(item as CFDictionary)
    }
  }

  private func schedule() -> Bool {
    guard registered, UIApplication.shared.backgroundRefreshStatus == .available else { return false }
    if scheduled { return true }
    let request = BGAppRefreshTaskRequest(identifier: Self.identifier)
    request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
    do {
      try BGTaskScheduler.shared.submit(request)
      scheduled = true
      return true
    } catch { return false }
  }

  func stop() {
    generation += 1
    scheduled = false
    BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.identifier)
    SecItemDelete(Self.item as CFDictionary)
  }

  // Never copy the account password, pairing keys or a shared relay token.
  func start(relay: ParentRelay, device: String, credentials: [String: String]) -> String {
    let foreground = "Alertes à la synchronisation dans l’app."
    guard relay.usesChannelAuth, !credentials.isEmpty else { stop(); return foreground }
    let subscription = Subscription(server: relay.server, device: device, credentials: credentials)
    guard let data = try? JSONEncoder().encode(subscription) else { stop(); return foreground }
    let fields: [String: Any] = [
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
      kSecValueData as String: data,
    ]
    var status = SecItemUpdate(Self.item as CFDictionary, fields as CFDictionary)
    if status == errSecItemNotFound {
      status = SecItemAdd(Self.item.merging(fields) { _, value in value } as CFDictionary, nil)
    }
    guard status == errSecSuccess else { stop(); return foreground }
    guard schedule() else {
      return foreground + " Vérifiez l’actualisation en arrière-plan dans les réglages de l’iPhone."
    }
    return "Alertes à la synchronisation. En arrière-plan, iOS choisit quand vérifier les demandes."
  }

  private func refresh() async -> Bool {
    let started = generation
    var query = Self.item
    query[kSecReturnData as String] = true
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    if status == errSecItemNotFound { return true }
    _ = schedule()
    guard status == errSecSuccess, let bytes = result as? Data,
      let config = try? JSONDecoder().decode(Subscription.self, from: bytes),
      let relay = try? ParentRelay.configure(server: config.server, token: "", previous: nil)
    else { return false }
    let permission = await UNUserNotificationCenter.current().notificationSettings()
    guard generation == started, !Task.isCancelled else { return false }
    guard permission.authorizationStatus == .authorized || permission.authorizationStatus == .provisional
    else { stop(); return true }

    var success = true
    for (channel, auth) in config.credentials {
      guard generation == started, !Task.isCancelled else { return false }
      do {
        if try await relay.pollAlert(channel: channel, id: config.device, auth: auth) {
          guard generation == started, !Task.isCancelled else { return false }
          try await notify()
        }
      } catch { success = false }
    }
    return success
  }

  func notify() async throws {
    try Task.checkCancellation()
    let content = UNMutableNotificationContent()
    content.title = "Demande d’installation"
    content.body = "Ouvrez Familly Parent pour accepter ou refuser la demande."
    content.sound = .default
    content.userInfo = ["kind": "install_request"]
    let request = UNNotificationRequest(identifier: "install_request", content: content, trigger: nil)
    try await UNUserNotificationCenter.current().add(request)
  }
}
