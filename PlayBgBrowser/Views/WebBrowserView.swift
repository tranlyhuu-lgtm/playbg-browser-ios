import SwiftUI
import WebKit

private let desktopSafariUA =
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_6) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Safari/605.1.15"

final class BrowserNavModel: ObservableObject {
    @Published var currentURLString: String = "https://m.youtube.com"
    @Published var pageTitle: String = "YouTube"
    @Published var progress: Double = 1.0
    @Published var canGoBack: Bool = false
    @Published var canGoForward: Bool = false
}

struct WebBrowserView: View {
    @ObservedObject var coordinator: PlaybackCoordinator
    @ObservedObject var orientation = OrientationManager.shared
    @ObservedObject var downloadManager = VideoDownloadManager.shared
    @ObservedObject var navModel: BrowserNavModel
    @Binding var pendingURL: URL?
    let onOpenSleepTimer: () -> Void
    let onOpenDownloadSheet: () -> Void

    @State private var urlInput: String = "https://m.youtube.com"
    @State private var showFullscreenControls: Bool = true
    @FocusState private var isUrlFocused: Bool

    private let brandGradient = LinearGradient(
        colors: [Color(red: 0.95, green: 0.25, blue: 0.42), Color(red: 0.49, green: 0.23, blue: 0.93)],
        startPoint: .leading,
        endPoint: .trailing
    )

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color(red: 0.05, green: 0.06, blue: 0.09)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                if !coordinator.isFullscreen {
                    browserHeader
                }

                if navModel.progress > 0.0 && navModel.progress < 1.0 {
                    GeometryReader { geo in
                        Rectangle()
                            .fill(brandGradient)
                            .frame(width: geo.size.width * CGFloat(navModel.progress), height: 2.5)
                    }
                    .frame(height: 2.5)
                }

                BackgroundWKWebView(
                    coordinator: coordinator,
                    navModel: navModel,
                    initialURL: URL(string: navModel.currentURLString) ?? URL(string: "https://m.youtube.com")!
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea(edges: coordinator.isFullscreen ? .all : [])
            }

            // Nút nổi Tải xuống 1 chạm tự hiện khi phát hiện video trên trang
            if !coordinator.isFullscreen && (!downloadManager.detectedOptions.isEmpty || downloadManager.activeDownloadCount > 0) {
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

            // Thanh nổi gọn nhẹ trong chế độ Toàn màn hình (Fullscreen Theater)
            if coordinator.isFullscreen {
                fullscreenFloatingControls
                    .padding(.top, 10)
                    .padding(.trailing, 12)
            }
        }
        .onChange(of: navModel.currentURLString) { newValue in
            if !isUrlFocused {
                urlInput = newValue
            }
            downloadManager.onPageNavigated(url: newValue, title: navModel.pageTitle)
        }
        .onChange(of: navModel.pageTitle) { newTitle in
            downloadManager.onPageNavigated(url: navModel.currentURLString, title: newTitle)
        }
        .onChange(of: pendingURL) { target in
            if let url = target {
                urlInput = url.absoluteString
                coordinator.webView?.load(URLRequest(url: url))
                pendingURL = nil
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
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Button {
                    coordinator.webView?.goBack()
                } label: {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 30, height: 32)
                        .foregroundStyle(navModel.canGoBack ? .white : .gray.opacity(0.45))
                }
                .disabled(!navModel.canGoBack)

                Button {
                    coordinator.webView?.goForward()
                } label: {
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 30, height: 32)
                        .foregroundStyle(navModel.canGoForward ? .white : .gray.opacity(0.45))
                }
                .disabled(!navModel.canGoForward)

                // Thanh địa chỉ dạng viên thuốc kính mờ
                HStack(spacing: 6) {
                    Image(systemName: navModel.currentURLString.hasPrefix("https") ? "lock.fill" : "magnifyingglass")
                        .font(.caption2)
                        .foregroundStyle(navModel.currentURLString.hasPrefix("https") ? Color.green : Color.secondary)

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
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.white.opacity(0.10))
                .overlay(
                    Capsule().stroke(Color.white.opacity(0.12), lineWidth: 1)
                )
                .clipShape(Capsule())

                Button {
                    coordinator.webView?.reload()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 30, height: 32)
                        .foregroundStyle(.white)
                }

                Menu {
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
                        coordinator.addBookmark(title: navModel.pageTitle, url: navModel.currentURLString)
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
                        .font(.system(size: 19))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 30, height: 32)
                }
            }

            // Hàng chip điều khiển nhanh đẹp mắt: Tắt màn hình, Chặn QC, Fullscreen, Xoay ngang, Dấu trang
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    // Phát nền tắt màn hình
                    Button {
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

                    // Chặn quảng cáo YouTube & Web
                    Button {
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

                    // Nút Tải video 1 chạm trên thanh công cụ
                    Button(action: onOpenDownloadSheet) {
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

                    // Nút Toàn màn hình 1 chạm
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

                    // Nút Xoay ngang 1 chạm
                    Button {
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
        }
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .background(Color(red: 0.08, green: 0.09, blue: 0.14))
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
    @ObservedObject var coordinator: PlaybackCoordinator
    @ObservedObject var navModel: BrowserNavModel
    let initialURL: URL

    func makeCoordinator() -> Delegate {
        Delegate(navModel: navModel, playbackCoordinator: coordinator)
    }

    func makeUIView(context: Context) -> WKWebView {
        if let existing = coordinator.webView {
            existing.navigationDelegate = context.coordinator
            existing.uiDelegate = context.coordinator
            return existing
        }

        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.preferredContentMode = coordinator.desktopMode ? .desktop : .mobile
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        config.allowsAirPlayForMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []

        // 1. Script giữ phát nền khi khóa màn hình
        let keepAliveScript = WKUserScript(
            source: BrowserURLHelper.backgroundKeepAliveScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        config.userContentController.addUserScript(keepAliveScript)

        // 2. Đồng bộ trạng thái bật/tắt chặn quảng cáo trước khi script chạy + chặn quảng cáo YouTube + fullscreen native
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

        // 2b. Script tự phát hiện video/HLS/YouTube & bridge gửi về VideoDownloadManager
        let snifferScript = WKUserScript(
            source: VideoSnifferEngine.snifferScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        config.userContentController.addUserScript(snifferScript)
        config.userContentController.add(WeakScriptMessageHandler(target: context.coordinator), name: "playBgSniffer")

        // 3. Bộ lọc mạng WebKit Content Blocker native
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

        if coordinator.desktopMode {
            webView.customUserAgent = desktopSafariUA
        }

        context.coordinator.observe(webView: webView)
        coordinator.webView = webView
        webView.load(URLRequest(url: initialURL))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        let desiredUA = coordinator.desktopMode ? desktopSafariUA : nil
        if uiView.customUserAgent != desiredUA {
            uiView.customUserAgent = desiredUA
        }
    }

    final class Delegate: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        private let navModel: BrowserNavModel
        private weak var playbackCoordinator: PlaybackCoordinator?
        private var progressObs: NSKeyValueObservation?
        private var titleObs: NSKeyValueObservation?
        private var urlObs: NSKeyValueObservation?
        private var backObs: NSKeyValueObservation?
        private var fwdObs: NSKeyValueObservation?

        init(navModel: BrowserNavModel, playbackCoordinator: PlaybackCoordinator) {
            self.navModel = navModel
            self.playbackCoordinator = playbackCoordinator
        }

        func observe(webView: WKWebView) {
            progressObs = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] wv, _ in
                DispatchQueue.main.async { self?.navModel.progress = wv.estimatedProgress }
            }
            titleObs = webView.observe(\.title, options: [.new]) { [weak self] wv, _ in
                DispatchQueue.main.async {
                    if let t = wv.title, !t.isEmpty { self?.navModel.pageTitle = t }
                }
            }
            urlObs = webView.observe(\.url, options: [.new]) { [weak self] wv, _ in
                DispatchQueue.main.async {
                    if let u = wv.url?.absoluteString { self?.navModel.currentURLString = u }
                }
            }
            backObs = webView.observe(\.canGoBack, options: [.new]) { [weak self] wv, _ in
                DispatchQueue.main.async { self?.navModel.canGoBack = wv.canGoBack }
            }
            fwdObs = webView.observe(\.canGoForward, options: [.new]) { [weak self] wv, _ in
                DispatchQueue.main.async { self?.navModel.canGoForward = wv.canGoForward }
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
            webView.evaluateJavaScript(BrowserURLHelper.backgroundKeepAliveScript, completionHandler: nil)
            webView.evaluateJavaScript(AdBlockerEngine.adSkipperAndFullscreenScript, completionHandler: nil)
            webView.evaluateJavaScript(VideoSnifferEngine.snifferScript, completionHandler: nil)
            webView.evaluateJavaScript("window.__playBgAdBlockEnabled = \(adEnabled ? "true" : "false");", completionHandler: nil)
            if let u = webView.url?.absoluteString {
                Task { @MainActor in
                    VideoDownloadManager.shared.onPageNavigated(url: u, title: webView.title ?? "")
                }
            }
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "playBgSniffer",
                  let payload = message.body as? [String: Any] else { return }
            Task { @MainActor in
                VideoDownloadManager.shared.handleJsMessage(payload)
            }
        }

        // Chặn popup quảng cáo mở tab mới; link hợp lệ thì mở ngay trong tab hiện tại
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
