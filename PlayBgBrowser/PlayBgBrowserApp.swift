import SwiftUI

@main
struct PlayBgBrowserApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @Environment(\.scenePhase) private var scenePhase

    init() {
        _ = PlaybackCoordinator.shared
        _ = BrowserTabManager.shared
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(.dark)
                .onOpenURL { url in
                    PlaybackCoordinator.shared.handleIncomingDeepLink(url)
                }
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
