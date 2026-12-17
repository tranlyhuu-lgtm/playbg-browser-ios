import SwiftUI

struct ContentView: View {
    @ObservedObject var coordinator = PlaybackCoordinator.shared
    @StateObject private var browserNav = BrowserNavModel()

    @State private var selectedTab: Int = 0
    @State private var pendingBrowserURL: URL?
    @State private var showSleepSheet: Bool = false

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $selectedTab) {
                WebBrowserView(
                    coordinator: coordinator,
                    navModel: browserNav,
                    pendingURL: $pendingBrowserURL,
                    onOpenSleepTimer: { showSleepSheet = true }
                )
                .tabItem {
                    Label("Trình duyệt", systemImage: "globe")
                }
                .tag(0)

                OfflinePlayerView(
                    coordinator: coordinator,
                    onOpenSleepTimer: { showSleepSheet = true }
                )
                .tabItem {
                    Label("Video Offline", systemImage: "film.stack")
                }
                .tag(1)

                StreamSettingsView(
                    coordinator: coordinator,
                    onPlayDirectURL: { url, title in
                        coordinator.playWithAVPlayer(url: url, title: title, subtitle: "Stream Online • AVPlayer")
                        selectedTab = 1
                    },
                    onOpenBookmark: { url in
                        pendingBrowserURL = url
                        selectedTab = 0
                    }
                )
                .tabItem {
                    Label("Link & Cài đặt", systemImage: "slider.horizontal.3")
                }
                .tag(2)
            }

            // Thanh Mini-Player nổi phía trên TabBar khi đang phát ở tab khác
            if shouldShowMiniBar {
                miniPlayerBar
                    .padding(.horizontal, 10)
                    .padding(.bottom, 56)
            }

            if let toast = coordinator.toastMessage {
                Text(toast)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Color.black.opacity(0.82))
                    .clipShape(Capsule())
                    .padding(.bottom, shouldShowMiniBar ? 118 : 64)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: coordinator.toastMessage)
        .confirmationDialog("Hẹn giờ tự tắt phát", isPresented: $showSleepSheet, titleVisibility: .visible) {
            Button("Sau 15 phút") { coordinator.startSleepTimer(minutes: 15) }
            Button("Sau 30 phút") { coordinator.startSleepTimer(minutes: 30) }
            Button("Sau 45 phút") { coordinator.startSleepTimer(minutes: 45) }
            Button("Sau 60 phút") { coordinator.startSleepTimer(minutes: 60) }
            if coordinator.sleepTimerRemainingSec > 0 {
                Button("Hủy hẹn giờ", role: .destructive) { coordinator.startSleepTimer(minutes: 0) }
            }
            Button("Đóng", role: .cancel) {}
        }
    }

    private var shouldShowMiniBar: Bool {
        guard coordinator.source != .none else { return false }
        return (coordinator.source == .avPlayer && selectedTab != 1) ||
            (coordinator.source == .browser && selectedTab != 0)
    }

    private var miniPlayerBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(coordinator.currentTitle)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(coordinator.currentSubtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .onTapGesture {
                selectedTab = (coordinator.source == .avPlayer) ? 1 : 0
            }

            Spacer()

            Button {
                coordinator.seek(bySeconds: -10)
            } label: {
                Image(systemName: "gobackward.10")
            }

            Button {
                coordinator.togglePlayPause()
            } label: {
                Image(systemName: coordinator.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3)
            }

            Button {
                coordinator.seek(bySeconds: 10)
            } label: {
                Image(systemName: "goforward.10")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
    }
}
