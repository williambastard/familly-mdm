import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let push = ParentPush()
  private lazy var parent = ParentController(push: push)
  private var control: FlutterMethodChannel?
  private var operation: Task<Void, Never>?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = self
    NotificationCenter.default.addObserver(
      self, selector: #selector(lockParent), name: UIScene.didEnterBackgroundNotification, object: nil)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    push.registered(deviceToken)
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
  }

  override func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
    push.registered(nil)
    super.application(application, didFailToRegisterForRemoteNotificationsWithError: error)
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    let isRequest = notification.request.content.userInfo["kind"] as? String == "install_request"
    completionHandler(isRequest ? [.banner, .list, .sound] : [])
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    if response.actionIdentifier == UNNotificationDefaultActionIdentifier,
      response.notification.request.content.userInfo["kind"] as? String == "install_request" {
      // On cold start the protected request list is already the default after unlock.
      DispatchQueue.main.async { self.control?.invokeMethod("openRequests", arguments: nil) }
    }
    completionHandler()
  }

  @objc private func lockParent() {
    operation?.cancel()
    parent.lock()
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let channel = FlutterMethodChannel(
      name: "org.familly.mdm/control", binaryMessenger: engineBridge.applicationRegistrar.messenger())
    control = channel
    channel.setMethodCallHandler { [self] call, reply in
      switch call.method {
      case "lock":
        lockParent()
        reply(nil)
      case "state":
        reply(parent.state())
      default:
        guard operation == nil else {
          reply(FlutterError(code: "mdm", message: "Une opération est déjà en cours.", details: nil))
          return
        }
        operation = Task { @MainActor in
          defer { operation = nil }
          do {
            try Task.checkCancellation()
            let value = try await parent.handle(call.method, call.arguments as? [String: Any] ?? [:])
            try Task.checkCancellation()
            reply(value)
          } catch {
            let message = (error as? ParentError)?.errorDescription
              ?? (Task.isCancelled ? "Session interrompue." : "Opération impossible. Vérifiez le stockage de l’iPhone.")
            reply(FlutterError(code: "mdm", message: message, details: nil))
          }
        }
      }
    }
  }
}
