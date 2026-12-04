import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  // holo:// links from the widgets and the Live Activity (RecordingActivity.open).
  override func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    connectionOptions.urlContexts.forEach { RecordingActivity.open($0.url) }
  }

  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    let other = URLContexts.filter { !RecordingActivity.open($0.url) }
    if !other.isEmpty { super.scene(scene, openURLContexts: other) }
  }
}
