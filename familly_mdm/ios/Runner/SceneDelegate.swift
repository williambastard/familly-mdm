import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  private let cover = UIView()

  override func sceneWillResignActive(_ scene: UIScene) {
    // Hide private messages and pairing information in the app switcher.
    if let window {
      cover.frame = window.bounds
      cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      cover.backgroundColor = UIColor(red: 0.08, green: 0.24, blue: 0.22, alpha: 1)
      window.addSubview(cover)
    }
    super.sceneWillResignActive(scene)
  }

  override func sceneDidBecomeActive(_ scene: UIScene) {
    super.sceneDidBecomeActive(scene)
    cover.removeFromSuperview()
  }
}
