import SwiftUI
import WebKit

private let desktopSafariUA =
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_6) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Safari/605.1.15"

struct WebBrowserView: View {
    @ObservedObject var coordinator: PlaybackCoordinator
    @ObservedObject var tabManager: BrowserTabManager
    @ObservedObject var orientation = OrientationManager.shared
    @ObservedObject var downloadManager = VideoDownloadManager.shared

    @Binding var pendingURL: URL?
    @Binding var pendingAutoPlay: Bool
    let bottomBarVisible: Bool
    let onBrowserScrollDirection: (Bool) -> Void
    let onRevealBottomBar: () -> Void
    let onOpenTabSwitcher: () -> Void
    let onOpenHistory: () -> Void
    let onOpenSleepTimer: () -> Void
    let onOpenDownloadSheet: () -> Void

    @State private var urlInput: String = "https://m.youtube.com"
    @State private var showFullscreenControls: Bool = true
    @State private var quickBarExpanded: Bool = false
    @State private var quickBarInteractionToken: Int = 0
    @FocusState private var isUrlFocused: Bool

    private let brandGradient = LinearGradient(
        colors: [Color(red: 0.95, green: 0.25, blue: 0.42), Color(red: 0.49, green: 0.23, blue: 0.93)],
        startPoint: .leading,
        endPoint: .trailing
    )

    private var activeTab: BrowserTabItem {
        tabManager.activeTab
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color(red: 0.05, green: 0.06, blue: 0.09)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                if !coordinator.isFullscreen {
                    browserHeader
                }

                if activeTab.progress > 0.0 && activeTab.progress < 1.0 {
                    GeometryReader { geo in
                        Rectangle()
                            .fill(brandGradient)
                            .frame(width: geo.size.width * CGFloat(activeTab.progress), height: 2.5)
                    }
                    .frame(height: 2.5)
                }

                BackgroundWKWebView(
                    tabID: activeTab.id,
                    isIncognito: activeTab.isIncognito,
                    coordinator: coordinator,
                    tabManager: tabManager,
                    initialURL: URL(string: activeTab.urlString) ?? URL(string: "https://m.youtube.com")!,
                    onScrollDirection: { scrollingDown in
                        if coordinator.autoHideBarsEnabled && !isUrlFocused {
                            if scrollingDown && quickBarExpanded {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    quickBarExpanded = false
                                }
                            }
                            onBrowserScrollDirection(scrollingDown)
                        }
                    }
                )
                .id(activeTab.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea(edges: coordinator.isFullscreen ? .all : [])
            }

            // Thanh tay cầm mũi tên ▲ siêu mỏng ở mép dưới khi thanh điều hướng đang tự ẩn
            if !coordinator.isFullscreen && coordinator.autoHideBarsEnabled && !bottomBarVisible {
                VStack {
                    Spacer()
                    Button(action: onRevealBottomBar) {
                        Image(systemName: "chevron.up")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white.opacity(0.9))
                            .frame(width: 54, height: 22)
                            .background(Color.black.opacity(0.56))
                            .overlay(Capsule().stroke(Color.white.opacity(0.24), lineWidth: 0.8))
                            .clipShape(Capsule())
                    }
                    .padding(.bottom, 8)
                }
                .frame(maxWidth: .infinity)
                .transition(.opacity)
            }

            // Nút nổi Tải xuống 1 chạm CHỈ hiện khi bật công tắc Tính năng tải Video trong Cài đặt
            if !coordinator.isFullscreen &&
                coordinator.videoDownloadEnabled &&
                (!downloadManager.detectedOptions.isEmpty || downloadManager.activeDownloadCount > 0) {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Button(action: onOpenDownloadSheet) {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.down.circle.fill")
                                    .font(.system(size: 16, weight: .bold))
                                Text(
                                    downloadManager.activeDownloadCount > 0
                                        ? "Đang tải (\(downloadManager.activeDownloadCount))"
                                        : "Tải 1 chạm (\(downloadManager.detectedOptions.count))"
                                )
                                .font(.caption.weight(.bold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(brandGradient)
                            .overlay(Capsule().stroke(Color.white.opacity(0.28), lineWidth: 1))
                            .clipShape(Capsule())
                            .shadow(color: .black.opacity(0.42), radius: 8, y: 4)
                        }
                        .padding(.trailing, 14)
                        .padding(.bottom, 16)
                    }
                }
                .transition(.scale.combined(with: .opacity))
            }

            if coordinator.isFullscreen {
                fullscreenFloatingControls
                    .padding(.top, 10)
                    .padding(.trailing, 12)
            }
        }
        .onAppear {
            urlInput = activeTab.urlString
            quickBarExpanded = !coordinator.autoHideBarsEnabled
        }
        .onChange(of: coordinator.autoHideBarsEnabled) { autoHide in
            withAnimation(.easeInOut(duration: 0.2)) {
                quickBarExpanded = !autoHide
            }
        }
        .task(id: "\(quickBarExpanded)_\(quickBarInteractionToken)_\(coordinator.autoHideBarsEnabled)") {
            if coordinator.autoHideBarsEnabled && quickBarExpanded {
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                if !Task.isCancelled && coordinator.autoHideBarsEnabled {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        quickBarExpanded = false
                    }
                }
            }
        }
        .onChange(of: tabManager.activeTabID) { _ in
            if !isUrlFocused {
                urlInput = activeTab.urlString
            }
            if coordinator.videoDownloadEnabled {
                downloadManager.onPageNavigated(url: activeTab.urlString, title: activeTab.title)
            }
        }
        .onChange(of: activeTab.urlString) { newValue in
            if !isUrlFocused {
                urlInput = newValue
            }
            if coordinator.videoDownloadEnabled {
                downloadManager.onPageNavigated(url: newValue, title: activeTab.title)
            }
        }
        .onChange(of: activeTab.title) { newTitle in
            if coordinator.videoDownloadEnabled {
                downloadManager.onPageNavigated(url: activeTab.urlString, title: newTitle)
            }
        }
        .onChange(of: isUrlFocused) { focused in
            if focused {
                onRevealBottomBar()
            }
        }
        .onChange(of: pendingURL) { target in
            if let url = target {
                let shouldAutoPlay = pendingAutoPlay
                urlInput = url.absoluteString
                tabManager.updateTab(activeTab.id, urlString: url.absoluteString)
                coordinator.webView?.load(URLRequest(url: url))
                pendingURL = nil
                pendingAutoPlay = false
                if shouldAutoPlay {
                    Task {
                        for delayNs in [1_400_000_000 as UInt64, 1_400_000_000, 1_800_000_000] {
                            try? await Task.sleep(nanoseconds: delayNs)
                            coordinator.webView?.evaluateJavaScript("window.__bgPlay && window.__bgPlay();", completionHandler: nil)
                        }
                    }
                }
            }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                if coordinator.backgroundPlayEnabled, let wv = coordinator.webView {
                    wv.evaluateJavaScript("window.__bgIsPlaying && window.__bgIsPlaying();") { result, _ in
                        if let playing = result as? Bool, playing {
                            Task { @MainActor in
                                coordinator.notifyBrowserPlaying(
                                    title: wv.title ?? "Trình duyệt Video",
                                    urlString: wv.url?.absoluteString ?? ""
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    private var browserHeader: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                Button {
                    coordinator.webView?.goBack()
                } label: {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 26, height: 32)
                        .foregroundStyle(activeTab.canGoBack ? .white : .gray.opacity(0.45))
                }
                .disabled(!activeTab.canGoBack)

                Button {
                    coordinator.webView?.goForward()
                } label: {
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 26, height: 32)
                        .foregroundStyle(activeTab.canGoForward ? .white : .gray.opacity(0.45))
                }
                .disabled(!activeTab.canGoForward)

                // Thanh địa chỉ dạng viên thuốc kính mờ
                HStack(spacing: 5) {
                    Image(
                        systemName: activeTab.isIncognito
                            ? "eye.slash.fill"
                            : (activeTab.urlString.hasPrefix("https") ? "lock.fill" : "magnifyingglass")
                    )
                    .font(.caption2)
                    .foregroundStyle(
                        activeTab.isIncognito
                            ? Color.purple
                            : (activeTab.urlString.hasPrefix("https") ? Color.green : Color.secondary)
                    )

                    TextField("Nhập link hoặc tìm kiếm...", text: $urlInput)
                        .font(.subheadline)
                        .foregroundStyle(.white)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.webSearch)
                        .submitLabel(.go)
                        .focused($isUrlFocused)
                        .onSubmit { loadInput() }

                    if !urlInput.isEmpty && isUrlFocused {
                        Button {
                            urlInput = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.white.opacity(0.10))
                .overlay(
                    Capsule().stroke(
                        activeTab.isIncognito ? Color.purple.opacity(0.6) : Color.white.opacity(0.12),
                        lineWidth: 1
                    )
                )
                .clipShape(Capsule())

                // Nút mở/thu gọn dòng công cụ nhanh (Tắt MH, Chặn QC, Xoay ngang...)
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        quickBarExpanded.toggle()
                        quickBarInteractionToken += 1
                    }
                } label: {
                    Image(systemName: quickBarExpanded ? "chevron.up" : "slider.horizontal.3")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 28, height: 32)
                        .foregroundStyle(
                            quickBarExpanded
                                ? Color(red: 0.96, green: 0.26, blue: 0.44)
                                : ((coordinator.backgroundPlayEnabled || coordinator.adBlockEnabled)
                                    ? Color(red: 0.06, green: 0.72, blue: 0.52)
                                    : .white.opacity(0.8))
                        )
                }

                // Nút đếm số Tab chuẩn Chrome
                Button(action: onOpenTabSwitcher) {
                    Text(tabManager.tabs.count > 99 ? "99+" : "\(tabManager.tabs.count)")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(activeTab.isIncognito ? Color.purple : .white)
                        .frame(width: 23, height: 23)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(activeTab.isIncognito ? Color.purple : Color.white.opacity(0.78), lineWidth: 1.5)
                        )
                }
                .padding(.horizontal, 2)

                Menu {
                    Button {
                        tabManager.openNewTab(urlString: "https://www.google.com", isIncognito: false)
                    } label: {
                        Label("Tab mới", systemImage: "plus")
                    }

                    Button {
                        tabManager.openNewTab(urlString: "https://www.google.com", isIncognito: true)
                    } label: {
                        Label("Tab ẩn danh mới", systemImage: "eye.slash")
                    }

                    Button(action: onOpenHistory) {
                        Label("Lịch sử duyệt web", systemImage: "clock.arrow.circlepath")
                    }

                    Button {
                        coordinator.webView?.reload()
                    } label: {
                        Label("Tải lại trang", systemImage: "arrow.clockwise")
                    }

                    Divider()

                    Button {
                        enterVideoNativeFullscreen()
                    } label: {
                        Label("Phóng to video gốc iOS", systemImage: "viewfinder")
                    }

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            coordinator.isFullscreen = true
                        }
                    } label: {
                        Label("Toàn màn hình trình duyệt", systemImage: "arrow.up.left.and.arrow.down.right")
                    }

                    Button {
                        orientation.toggleLandscape()
                    } label: {
                        Label(
                            orientation.isLandscapeLocked ? "Xoay dọc màn hình" : "Xoay ngang màn hình",
                            systemImage: "rotate.right"
                        )
                    }

                    Divider()

                    Button {
                        coordinator.addBookmark(title: activeTab.title, url: activeTab.urlString)
                    } label: {
                        Label("Lưu dấu trang này", systemImage: "bookmark.fill")
                    }

                    Button {
                        coordinator.desktopMode.toggle()
                        applyDesktopModeAndReload()
                    } label: {
                        Label(
                            coordinator.desktopMode ? "Về giao diện Di động" : "Chế độ Máy tính (Desktop)",
                            systemImage: "desktopcomputer"
                        )
                    }

                    Button(action: onOpenSleepTimer) {
                        Label("Hẹn giờ tắt phát", systemImage: "timer")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 28, height: 32)
                }
            }

            // Hàng chip điều khiển nhanh (tự ẩn khi không cần, bấm biểu tượng Tune để mở)
            if quickBarExpanded || !coordinator.autoHideBarsEnabled {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        Button {
                            quickBarInteractionToken += 1
                            coordinator.backgroundPlayEnabled.toggle()
                            coordinator.showToast(
                                coordinator.backgroundPlayEnabled
                                    ? "Đã BẬT phát nền khi tắt màn hình"
                                    : "Đã TẮT chế độ phát nền"
                            )
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "headphones")
                                Text(coordinator.backgroundPlayEnabled ? "Tắt MH: BẬT" : "Tắt MH: TẮT")
                            }
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                coordinator.backgroundPlayEnabled
                                    ? AnyShapeStyle(brandGradient)
                                    : AnyShapeStyle(Color.white.opacity(0.10))
                            )
                            .foregroundStyle(.white)
                            .clipShape(Capsule())
                        }

                        Button {
                            quickBarInteractionToken += 1
                            coordinator.adBlockEnabled.toggle()
                            coordinator.showToast(
                                coordinator.adBlockEnabled
                                    ? "Đã BẬT chặn quảng cáo YouTube"
                                    : "Đã TẮT chặn quảng cáo"
                            )
                            coordinator.webView?.reload()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: coordinator.adBlockEnabled ? "shield.checkered" : "shield.slash")
                                Text(coordinator.adBlockEnabled ? "Chặn QC" : "QC: Tắt")
                            }
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                coordinator.adBlockEnabled
                                    ? Color(red: 0.06, green: 0.65, blue: 0.48)
                                    : Color.white.opacity(0.10)
                            )
                            .foregroundStyle(.white)
                            .clipShape(Capsule())
                        }

                        if coordinator.videoDownloadEnabled {
                            Button {
                                quickBarInteractionToken += 1
                                onOpenDownloadSheet()
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.down.to.line")
                                    Text(
                                        downloadManager.activeDownloadCount > 0
                                            ? "Đang tải (\(downloadManager.activeDownloadCount))"
                                            : (!downloadManager.detectedOptions.isEmpty
                                                ? "Tải (\(downloadManager.detectedOptions.count))"
                                                : "Tải video")
                                    )
                                }
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    (!downloadManager.detectedOptions.isEmpty || downloadManager.activeDownloadCount > 0)
                                        ? AnyShapeStyle(brandGradient)
                                        : AnyShapeStyle(Color.white.opacity(0.12))
                                )
                                .foregroundStyle(.white)
                                .clipShape(Capsule())
                            }
                        }

                        Button {
                            quickBarExpanded = false
                            onOpenHistory()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "clock.arrow.circlepath")
                                Text("Lịch sử")
                            }
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.white.opacity(0.12))
                            .foregroundStyle(.white)
                            .clipShape(Capsule())
                        }

                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                coordinator.isFullscreen = true
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                Text("Full")
                            }
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.white.opacity(0.12))
                            .foregroundStyle(.white)
                            .clipShape(Capsule())
                        }

                        Button {
                            quickBarInteractionToken += 1
                            orientation.toggleLandscape()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: orientation.isLandscapeLocked ? "iphone" : "iphone.landscape")
                                Text(orientation.isLandscapeLocked ? "Dọc" : "Xoay ngang")
                            }
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                orientation.isLandscapeLocked
                                    ? Color.blue
                                    : Color.white.opacity(0.12)
                            )
                            .foregroundStyle(.white)
                            .clipShape(Capsule())
                        }

                        if coordinator.sleepTimerRemainingSec > 0 {
                            Button(action: onOpenSleepTimer) {
                                HStack(spacing: 4) {
                                    Image(systemName: "timer")
                                    Text(BrowserURLHelper.formatDuration(Double(coordinator.sleepTimerRemainingSec)))
                                }
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.orange.opacity(0.25))
                                .foregroundStyle(.orange)
                                .clipShape(Capsule())
                            }
                        }

                        ForEach(coordinator.bookmarks.prefix(5)) { bm in
                            Button {
                                quickBarExpanded = false
                                if let url = URL(string: bm.url) {
                                    urlInput = bm.url
                                    coordinator.webView?.load(URLRequest(url: url))
                                }
                            } label: {
                                Text(bm.title)
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color.white.opacity(0.08))
                                    .foregroundStyle(.white.opacity(0.9))
                                    .clipShape(Capsule())
                            }
                        }
                    }
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 4)
        .padding(.bottom, 6)
        .background(activeTab.isIncognito ? Color(red: 0.13, green: 0.08, blue: 0.21) : Color(red: 0.08, green: 0.09, blue: 0.14))
    }

    private var fullscreenFloatingControls: some View {
        HStack(spacing: 8) {
            if showFullscreenControls {
                Button {
                    enterVideoNativeFullscreen()
                } label: {
                    Image(systemName: "viewfinder")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.black.opacity(0.62))
                        .clipShape(Circle())
                }

                Button {
                    orientation.toggleLandscape()
                } label: {
                    Image(systemName: orientation.isLandscapeLocked ? "iphone" : "iphone.landscape")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.black.opacity(0.62))
                        .clipShape(Circle())
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        coordinator.isFullscreen = false
                    }
                    if orientation.isLandscapeLocked {
                        orientation.unlockToPortrait()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                        Text("Thoát")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .background(Color.black.opacity(0.68))
                    .clipShape(Capsule())
                }
            }

            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    showFullscreenControls.toggle()
                }
            } label: {
                Image(systemName: showFullscreenControls ? "chevron.right" : "ellipsis")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: 30, height: 30)
                    .background(Color.black.opacity(0.45))
                    .clipShape(Circle())
            }
        }
    }

    private func loadInput() {
        let url = BrowserURLHelper.normalizeURL(urlInput)
        urlInput = url.absoluteString
        coordinator.webView?.load(URLRequest(url: url))
        isUrlFocused = false
    }

    private func applyDesktopModeAndReload() {
        guard let wv = coordinator.webView else { return }
        wv.customUserAgent = coordinator.desktopMode ? desktopSafariUA : nil
        wv.configuration.defaultWebpagePreferences.preferredContentMode = coordinator.desktopMode ? .desktop : .mobile

        if let currentURL = wv.url,
           var components = URLComponents(url: currentURL, resolvingAgainstBaseURL: false),
           let host = components.host?.lowercased() {
            if !coordinator.desktopMode && host == "www.youtube.com" {
                components.host = "m.youtube.com"
                if let mobileURL = components.url {
                    wv.load(URLRequest(url: mobileURL))
                    return
                }
            } else if coordinator.desktopMode && host == "m.youtube.com" {
                components.host = "www.youtube.com"
                if let desktopURL = components.url {
                    wv.load(URLRequest(url: desktopURL))
                    return
                }
            }
        }
        wv.reload()
    }

    private func enterVideoNativeFullscreen() {
        coordinator.webView?.evaluateJavaScript("window.__bgEnterVideoFullscreen && window.__bgEnterVideoFullscreen();") { res, _ in
            let ok = (res as? Bool) == true
            if !ok {
                Task { @MainActor in
                    withAnimation { coordinator.isFullscreen = true }
                    orientation.lockLandscape()
                }
            }
        }
    }
}

private struct BackgroundWKWebView: UIViewRepresentable {
    let tabID: UUID
    let isIncognito: Bool
    @ObservedObject var coordinator: PlaybackCoordinator
    @ObservedObject var tabManager: BrowserTabManager
    let initialURL: URL
    let onScrollDirection: (Bool) -> Void

    func makeCoordinator() -> Delegate {
        Delegate(
            tabID: tabID,
            tabManager: tabManager,
            playbackCoordinator: coordinator,
            onScrollDirection: onScrollDirection
        )
    }

    func makeUIView(context: Context) -> WKWebView {
        if let existing = tabManager.webView(for: tabID) {
            existing.navigationDelegate = context.coordinator
            existing.uiDelegate = context.coordinator
            existing.scrollView.delegate = context.coordinator
            context.coordinator.observe(webView: existing)
            coordinator.webView = existing
            return existing
        }

        let config = WKWebViewConfiguration()
        if isIncognito {
            config.websiteDataStore = .nonPersistent()
        }
        config.defaultWebpagePreferences.preferredContentMode = coordinator.desktopMode ? .desktop : .mobile
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        config.allowsAirPlayForMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []

        let keepAliveScript = WKUserScript(
            source: BrowserURLHelper.backgroundKeepAliveScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        config.userContentController.addUserScript(keepAliveScript)

        let adStateScript = WKUserScript(
            source: "window.__playBgAdBlockEnabled = \(coordinator.adBlockEnabled ? "true" : "false");",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        config.userContentController.addUserScript(adStateScript)

        let adScript = WKUserScript(
            source: AdBlockerEngine.adSkipperAndFullscreenScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        config.userContentController.addUserScript(adScript)

        let snifferScript = WKUserScript(
            source: VideoSnifferEngine.snifferScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        config.userContentController.addUserScript(snifferScript)
        config.userContentController.add(WeakScriptMessageHandler(target: context.coordinator), name: "playBgSniffer")

        AdBlockerEngine.shared.applyContentRules(
            to: config.userContentController,
            enabled: coordinator.adBlockEnabled
        )

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = UIColor(red: 0.05, green: 0.06, blue: 0.09, alpha: 1.0)
        webView.scrollView.backgroundColor = UIColor(red: 0.05, green: 0.06, blue: 0.09, alpha: 1.0)
        webView.allowsBackForwardNavigationGestures = true
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.scrollView.delegate = context.coordinator

        if coordinator.desktopMode {
            webView.customUserAgent = desktopSafariUA
        }

        context.coordinator.observe(webView: webView)
        tabManager.register(webView: webView, for: tabID)
        coordinator.webView = webView
        webView.load(URLRequest(url: initialURL))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.onScrollDirection = onScrollDirection
        let desiredUA = coordinator.desktopMode ? desktopSafariUA : nil
        if uiView.customUserAgent != desiredUA {
            uiView.customUserAgent = desiredUA
        }
    }

    final class Delegate: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, UIScrollViewDelegate {
        private let tabID: UUID
        private weak var tabManager: BrowserTabManager?
        private weak var playbackCoordinator: PlaybackCoordinator?
        var onScrollDirection: (Bool) -> Void

        private var progressObs: NSKeyValueObservation?
        private var titleObs: NSKeyValueObservation?
        private var urlObs: NSKeyValueObservation?
        private var backObs: NSKeyValueObservation?
        private var fwdObs: NSKeyValueObservation?
        private var lastContentOffsetY: CGFloat = 0

        init(
            tabID: UUID,
            tabManager: BrowserTabManager,
            playbackCoordinator: PlaybackCoordinator,
            onScrollDirection: @escaping (Bool) -> Void
        ) {
            self.tabID = tabID
            self.tabManager = tabManager
            self.playbackCoordinator = playbackCoordinator
            self.onScrollDirection = onScrollDirection
        }

        func observe(webView: WKWebView) {
            let tid = tabID
            progressObs = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] wv, _ in
                Task { @MainActor in self?.tabManager?.updateTab(tid, progress: wv.estimatedProgress) }
            }
            titleObs = webView.observe(\.title, options: [.new]) { [weak self] wv, _ in
                Task { @MainActor in
                    if let t = wv.title, !t.isEmpty { self?.tabManager?.updateTab(tid, title: t) }
                }
            }
            urlObs = webView.observe(\.url, options: [.new]) { [weak self] wv, _ in
                Task { @MainActor in
                    if let u = wv.url?.absoluteString { self?.tabManager?.updateTab(tid, urlString: u) }
                }
            }
            backObs = webView.observe(\.canGoBack, options: [.new]) { [weak self] wv, _ in
                Task { @MainActor in self?.tabManager?.updateTab(tid, canGoBack: wv.canGoBack) }
            }
            fwdObs = webView.observe(\.canGoForward, options: [.new]) { [weak self] wv, _ in
                Task { @MainActor in self?.tabManager?.updateTab(tid, canGoForward: wv.canGoForward) }
            }
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            let currentY = scrollView.contentOffset.y
            let delta = currentY - lastContentOffsetY
            if abs(delta) >= 24 {
                if delta > 0 && currentY > 20 {
                    DispatchQueue.main.async { self.onScrollDirection(true) }
                } else if delta < -28 {
                    DispatchQueue.main.async { self.onScrollDirection(false) }
                }
                lastContentOffsetY = currentY
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            preferences: WKWebpagePreferences,
            decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
        ) {
            preferences.preferredContentMode = (playbackCoordinator?.desktopMode == true) ? .desktop : .mobile
            decisionHandler(.allow, preferences)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            let adEnabled = playbackCoordinator?.adBlockEnabled ?? true
            let downloadEnabled = playbackCoordinator?.videoDownloadEnabled ?? false
            webView.evaluateJavaScript(BrowserURLHelper.backgroundKeepAliveScript, completionHandler: nil)
            webView.evaluateJavaScript(AdBlockerEngine.adSkipperAndFullscreenScript, completionHandler: nil)
            if downloadEnabled {
                webView.evaluateJavaScript(VideoSnifferEngine.snifferScript, completionHandler: nil)
            }
            webView.evaluateJavaScript("window.__playBgAdBlockEnabled = \(adEnabled ? "true" : "false");", completionHandler: nil)
            if let u = webView.url?.absoluteString {
                let title = webView.title ?? ""
                let tid = tabID
                Task { @MainActor in
                    self.tabManager?.recordVisit(tabID: tid, title: title, urlString: u)
                    if downloadEnabled {
                        VideoDownloadManager.shared.onPageNavigated(url: u, title: title)
                    }
                }
            }
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "playBgSniffer",
                  let payload = message.body as? [String: Any] else { return }
            Task { @MainActor in
                guard self.playbackCoordinator?.videoDownloadEnabled == true else { return }
                VideoDownloadManager.shared.handleJsMessage(payload)
            }
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
                let host = (url.host ?? "").lowercased()
                let adHosts = ["doubleclick.net", "googlesyndication.com", "googleadservices.com", "popads.net", "adservice.google"]
                if adHosts.contains(where: { host.contains($0) }) {
                    return nil
                }
                webView.load(navigationAction.request)
            }
            return nil
        }
    }
}

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var target: WKScriptMessageHandler?

    init(target: WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}
