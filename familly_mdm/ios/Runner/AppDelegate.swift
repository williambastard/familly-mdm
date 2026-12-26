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
    ParentAlerts.register(push.localAlerts)
    NotificationCenter.default.addObserver(
      self, selector: #selector(background), name: UIScene.didEnterBackgroundNotification, object: nil)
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

  @objc private func background() {
    if parent.parentRemaining() > 0 {
      parent.suspendReads()
    } else {
      lockParent()
    }
  }

  private func lockParent() {
    operation?.cancel()
    parent.lock()
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let channel = FlutterMethodChannel(
      name: "org.familly.mdm/control", binaryMessenger: engineBridge.applicationRegistrar.messenger())
    control = channel
    parent.onRequestsChanged = { [weak self] in
      self?.control?.invokeMethod("requestsChanged", arguments: nil)
    }
    channel.setMethodCallHandler { [self] call, reply in
      switch call.method {
      case "lock":
        lockParent()
        reply(nil)
      case "state":
        reply(parent.state())
      case "parentRemaining", "parentActivity":
        reply(parent.parentRemaining(activity: call.method == "parentActivity" &&
          UIApplication.shared.applicationState == .active))
      default:
        let readOnly = call.method == "screenFrame" || call.method == "subscribe"
        guard readOnly || operation == nil else {
          reply(FlutterError(code: "mdm", message: "Une opération est déjà en cours.", details: nil))
          return
        }
        let task = Task { @MainActor in
          defer { if !readOnly { operation = nil } }
          do {
            try Task.checkCancellation()
            let value = try await parent.handle(call.method, call.arguments as? [String: Any] ?? [:])
            try Task.checkCancellation()
            if let frame = value as? ParentInbox.ScreenFrame {
              reply(["capturedAt": frame.capturedAt, "jpeg": FlutterStandardTypedData(bytes: frame.jpeg)])
            } else {
              reply(value)
            }
          } catch {
            let message = (error as? ParentError)?.errorDescription
              ?? (error is CancellationError ? "Session interrompue." : "Opération impossible. Vérifiez le stockage de l’iPhone.")
            reply(FlutterError(code: "mdm", message: message, details: nil))
          }
        }
        // ParentController owns and cancels the independent reads on lock.
        if !readOnly { operation = task }
      }
    }
  }
}
