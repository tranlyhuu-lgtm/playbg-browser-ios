import SwiftUI

@main
struct PlayBgBrowserApp: App {
    @Environment(\.scenePhase) private var scenePhase

    init() {
        _ = PlaybackCoordinator.shared
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .onChange(of: scenePhase) { newPhase in
            switch newPhase {
            case .background:
                PlaybackCoordinator.shared.handleDidEnterBackground()
            case .active:
                PlaybackCoordinator.shared.handleWillEnterForeground()
            default:
                break
            }
        }
    }
}
