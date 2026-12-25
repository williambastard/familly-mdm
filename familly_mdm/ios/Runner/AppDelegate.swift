import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let parent = ParentController()
  private var operation: Task<Void, Never>?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    NotificationCenter.default.addObserver(
      self, selector: #selector(lockParent), name: UIScene.didEnterBackgroundNotification, object: nil)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  @objc private func lockParent() {
    operation?.cancel()
    parent.lock()
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let channel = FlutterMethodChannel(
      name: "org.familly.mdm/control", binaryMessenger: engineBridge.applicationRegistrar.messenger())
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
