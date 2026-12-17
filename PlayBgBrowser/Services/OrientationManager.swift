import SwiftUI
import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        OrientationManager.shared.supportedMask
    }
}

@MainActor
final class OrientationManager: ObservableObject {
    static let shared = OrientationManager()

    @Published var isLandscapeLocked: Bool = false
    var supportedMask: UIInterfaceOrientationMask = .allButUpsideDown

    private init() {}

    func toggleLandscape() {
        if isLandscapeLocked {
            unlockToPortrait()
        } else {
            lockLandscape()
        }
    }

    func lockLandscape() {
        isLandscapeLocked = true
        supportedMask = .landscape
        applyGeometry(.landscapeRight)
    }

    func unlockToPortrait() {
        isLandscapeLocked = false
        supportedMask = .allButUpsideDown
        applyGeometry(.portrait)
    }

    private func applyGeometry(_ target: UIInterfaceOrientationMask) {
        guard let windowScene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first else {
            return
        }

        windowScene.windows.forEach { window in
            window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }

        let preferences = UIWindowScene.GeometryPreferences.iOS(interfaceOrientations: target)
        windowScene.requestGeometryUpdate(preferences) { error in
            print("Orientation update notice: \(error.localizedDescription)")
        }
    }
}
