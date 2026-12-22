import SwiftUI

struct ContentView: View {
    @ObservedObject var coordinator = PlaybackCoordinator.shared
    @ObservedObject var tabManager = BrowserTabManager.shared

    @State private var selectedTab: Int = 0
    @State private var pendingBrowserURL: URL?
    @State private var pendingAutoPlay: Bool = false
    @State private var showSleepSheet: Bool = false
    @State private var showDownloadSheet: Bool = false
    @State private var showTabSwitcher: Bool = false
    @State private var showHistorySheet: Bool = false
    @State private var browserBottomBarVisible: Bool = true
    @State private var bottomBarRevealToken: Int = 0

    private let accentRose = Color(red: 0.96, green: 0.26, blue: 0.44)

    private var shouldHideTabBar: Bool {
        if coordinator.isFullscreen { return true }
        if selectedTab == 0 && coordinator.autoHideBarsEnabled && !browserBottomBarVisible {
            return true
        }
        return false
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $selectedTab) {
                WebBrowserView(
                    coordinator: coordinator,
                    tabManager: tabManager,
                    pendingURL: $pendingBrowserURL,
                    pendingAutoPlay: $pendingAutoPlay,
                    bottomBarVisible: !shouldHideTabBar,
                    onBrowserScrollDirection: { scrollingDown in
                        guard coordinator.autoHideBarsEnabled else { return }
                        withAnimation(.easeInOut(duration: 0.22)) {
                            if scrollingDown {
                                browserBottomBarVisible = false
                            } else {
                                browserBottomBarVisible = true
                                bottomBarRevealToken += 1
                            }
                        }
                    },
                    onRevealBottomBar: {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            browserBottomBarVisible = true
                            bottomBarRevealToken += 1
                        }
                    },
                    onOpenTabSwitcher: { showTabSwitcher = true },
                    onOpenHistory: { showHistorySheet = true },
                    onOpenSleepTimer: { showSleepSheet = true },
                    onOpenDownloadSheet: { showDownloadSheet = true }
                )
                .toolbar(shouldHideTabBar ? .hidden : .visible, for: .tabBar)
                .tabItem {
                    Label("Trình duyệt", systemImage: "safari.fill")
                }
                .tag(0)

                OfflinePlayerView(
                    coordinator: coordinator,
                    onOpenSleepTimer: { showSleepSheet = true }
                )
                .toolbar(coordinator.isFullscreen ? .hidden : .visible, for: .tabBar)
                .tabItem {
                    Label("Video Offline", systemImage: "play.square.stack.fill")
                }
                .tag(1)

                StreamSettingsView(
                    coordinator: coordinator,
                    tabManager: tabManager,
                    onOpenHistory: { showHistorySheet = true },
                    onPlayDirectURL: { url, title in
                        coordinator.playWithAVPlayer(url: url, title: title, subtitle: "Stream Online • AVPlayer")
                        selectedTab = 1
                    },
                    onOpenBookmark: { url in
                        pendingBrowserURL = url
                        selectedTab = 0
                    }
                )
                .toolbar(coordinator.isFullscreen ? .hidden : .visible, for: .tabBar)
                .tabItem {
                    Label("Link & Cài đặt", systemImage: "slider.horizontal.3")
                }
                .tag(2)
            }
            .tint(accentRose)

            if shouldShowMiniBar && !coordinator.isFullscreen {
                miniPlayerBar
                    .padding(.horizontal, 10)
                    .padding(.bottom, shouldHideTabBar ? 18 : 56)
            }

            if let toast = coordinator.toastMessage {
                Text(toast)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color(red: 0.14, green: 0.16, blue: 0.24).opacity(0.95))
                    .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 1))
                    .clipShape(Capsule())
                    .padding(.bottom, (shouldShowMiniBar && !coordinator.isFullscreen) ? 118 : (shouldHideTabBar ? 42 : 64))
                    .transition(.opacity)
            }
        }
        .statusBarHidden(coordinator.isFullscreen)
        .animation(.easeInOut(duration: 0.2), value: coordinator.toastMessage)
        .task(id: "\(selectedTab)_\(coordinator.autoHideBarsEnabled)_\(browserBottomBarVisible)_\(bottomBarRevealToken)") {
            if selectedTab != 0 || !coordinator.autoHideBarsEnabled {
                browserBottomBarVisible = true
                return
            }
            if browserBottomBarVisible {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if !Task.isCancelled && selectedTab == 0 && coordinator.autoHideBarsEnabled {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        browserBottomBarVisible = false
                    }
                }
            }
        }
        .onChange(of: coordinator.incomingExternalURL) { targetURL in
            if let url = targetURL {
                selectedTab = 0
                pendingAutoPlay = coordinator.incomingAutoPlay
                pendingBrowserURL = url
                coordinator.incomingExternalURL = nil
            }
        }
        .onChange(of: coordinator.videoDownloadEnabled) { enabled in
            if !enabled {
                showDownloadSheet = false
            }
        }
        .sheet(isPresented: $showDownloadSheet) {
            VideoDownloadSheetView(
                onRescan: {
                    VideoDownloadManager.shared.rescanCurrentPage(webView: coordinator.webView)
                },
                onPlayDownloaded: { task in
                    if let fileURL = task.savedFileURL {
                        coordinator.playWithAVPlayer(
                            url: fileURL,
                            title: task.title,
                            subtitle: "Đã tải • \(task.qualityLabel)"
                        )
                        selectedTab = 1
                    }
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showTabSwitcher) {
            TabSwitcherSheetView(
                tabManager: tabManager,
                coordinator: coordinator,
                onOpenHistory: { showHistorySheet = true }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showHistorySheet) {
            HistorySheetView(
                tabManager: tabManager,
                onOpenInCurrentTab: { url in
                    pendingBrowserURL = url
                    selectedTab = 0
                },
                onOpenInNewTab: { url, title in
                    tabManager.openNewTab(urlString: url.absoluteString, title: title, isIncognito: false)
                    selectedTab = 0
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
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
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(coordinator.currentSubtitle)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.7))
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
                    .foregroundStyle(.white)
            }

            Button {
                coordinator.togglePlayPause()
            } label: {
                Image(systemName: coordinator.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3)
                    .foregroundStyle(accentRose)
            }

            Button {
                coordinator.seek(bySeconds: 10)
            } label: {
                Image(systemName: "goforward.10")
                    .foregroundStyle(.white)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.14), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
    }
}
