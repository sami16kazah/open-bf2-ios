import SwiftUI
import UIKit

final class OpenBF2AppDelegate: NSObject, UIApplicationDelegate {
    static var orientationLock: UIInterfaceOrientationMask = .allButUpsideDown

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        Self.orientationLock
    }
}

@main
struct OpenBF2App: App {
    @UIApplicationDelegateAdaptor(OpenBF2AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            LauncherView()
        }
    }
}
