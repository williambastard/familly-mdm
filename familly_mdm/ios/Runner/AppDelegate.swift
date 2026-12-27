import Flutter
import BackgroundTasks
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let push = ParentPush()
  private lazy var parent = ParentController(push: push)
  private var control: FlutterMethodChannel?
  private var operation: Task<Void, Never>?
  private var operationID = 0
  private var syncing = false
  private let childTaskID = "org.familly.mdm.parent.child-alerts"

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = self
    ParentAlerts.register(push.localAlerts)
    BGTaskScheduler.shared.register(forTaskWithIdentifier: childTaskID, using: .main) { [weak self] task in
      let refresh = Task { @MainActor in
        guard let self else { task.setTaskCompleted(success: false); return }
        self.scheduleChildAlerts()
        let success = await self.parent.refreshChildAlerts()
        task.setTaskCompleted(success: success)
      }
      task.expirationHandler = { refresh.cancel() }
    }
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

  override func applicationWillTerminate(_ application: UIApplication) {
    lockParent()
    super.applicationWillTerminate(application)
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

  private func scheduleChildAlerts() {
    guard parent.childAlertsEnabled else {
      BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: childTaskID)
      return
    }
    let task = BGAppRefreshTaskRequest(identifier: childTaskID)
    task.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
    try? BGTaskScheduler.shared.submit(task)
  }

  @objc private func background() {
    scheduleChildAlerts()
    if parent.parentRemaining() != 0 {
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
    registerControl(channel, console: false)
    registerControl(FlutterMethodChannel(
      name: "org.familly.mdm/parent", binaryMessenger: engineBridge.applicationRegistrar.messenger()),
      console: true)
  }

  private func registerControl(_ channel: FlutterMethodChannel, console: Bool) {
    channel.setMethodCallHandler { [self] call, reply in
      if console && UIApplication.shared.applicationState != .active {
        reply(FlutterError(code: "mdm", message: "Session interrompue.", details: nil))
        return
      }
      switch call.method {
      case "lock":
        lockParent()
        reply(nil)
      case "state":
        reply(parent.state(console: console))
      case "parentRemaining", "parentActivity":
        reply(parent.parentRemaining(activity: call.method == "parentActivity" &&
          UIApplication.shared.applicationState == .active))
      default:
        let readOnly = ["screenFrame", "screenReply", "subscribe"].contains(call.method)
        // A foreground action can interrupt a mailbox sync. Wait for its
        // cancellation to finish before entering the controller's single writer.
        let previous = readOnly ? nil : operation
        guard previous == nil || syncing else {
          reply(FlutterError(code: "mdm", message: "Une opération est déjà en cours.", details: nil))
          return
        }
        if !readOnly {
          operationID += 1
          syncing = call.method == "sync"
        }
        let id = operationID
        let task = Task { @MainActor in
          defer {
            if !readOnly && operationID == id { operation = nil; syncing = false }
          }
          previous?.cancel()
          await previous?.value
          do {
            try Task.checkCancellation()
            let value = try await parent.handle(call.method, call.arguments as? [String: Any] ?? [:],
              console: console)
            try Task.checkCancellation()
            if let frame = value as? ParentInbox.ScreenFrame {
              var payload: [String: Any] = ["capturedAt": frame.capturedAt,
                "jpeg": FlutterStandardTypedData(bytes: frame.jpeg)]
              payload["tag"] = frame.tag
              reply(payload)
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
