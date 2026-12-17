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
    @ObservedObject var navModel: BrowserNavModel
    @Binding var pendingURL: URL?
    let onOpenSleepTimer: () -> Void

    @State private var urlInput: String = "https://m.youtube.com"
    @FocusState private var isUrlFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            // Thanh địa chỉ & điều hướng
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    Button {
                        coordinator.webView?.goBack()
                    } label: {
                        Image(systemName: "chevron.backward")
                            .frame(width: 28, height: 28)
                    }
                    .disabled(!navModel.canGoBack)

                    Button {
                        coordinator.webView?.goForward()
                    } label: {
                        Image(systemName: "chevron.forward")
                            .frame(width: 28, height: 28)
                    }
                    .disabled(!navModel.canGoForward)

                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                            .font(.footnote)
                        TextField("Nhập link hoặc tìm video...", text: $urlInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.webSearch)
                            .submitLabel(.go)
                            .focused($isUrlFocused)
                            .onSubmit {
                                loadInput()
                            }
                        if !urlInput.isEmpty && isUrlFocused {
                            Button {
                                urlInput = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color(.secondarySystemBackground))
                    .clipShape(Capsule())

                    Button {
                        coordinator.webView?.reload()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .frame(width: 28, height: 28)
                    }

                    Menu {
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

                        Button {
                            onOpenSleepTimer()
                        } label: {
                            Label("Hẹn giờ tắt phát", systemImage: "timer")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .frame(width: 28, height: 28)
                    }
                }

                // Thanh chip phát nền + dấu trang nhanh
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Button {
                            coordinator.backgroundPlayEnabled.toggle()
                            coordinator.showToast(
                                coordinator.backgroundPlayEnabled
                                    ? "Đã BẬT phát nền khi tắt màn hình"
                                    : "Đã TẮT chế độ phát nền"
                            )
                        } label: {
                            Label(
                                coordinator.backgroundPlayEnabled ? "Tắt màn hình: BẬT" : "Tắt màn hình: TẮT",
                                systemImage: "headphones"
                            )
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(coordinator.backgroundPlayEnabled ? Color.accentColor : Color(.secondarySystemBackground))
                            .foregroundStyle(coordinator.backgroundPlayEnabled ? Color.white : Color.primary)
                            .clipShape(Capsule())
                        }

                        if coordinator.sleepTimerRemainingSec > 0 {
                            Button(action: onOpenSleepTimer) {
                                Label(
                                    BrowserURLHelper.formatDuration(Double(coordinator.sleepTimerRemainingSec)),
                                    systemImage: "timer"
                                )
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.orange.opacity(0.18))
                                .foregroundStyle(.orange)
                                .clipShape(Capsule())
                            }
                        }

                        ForEach(coordinator.bookmarks.prefix(6)) { bm in
                            Button {
                                if let url = URL(string: bm.url) {
                                    urlInput = bm.url
                                    coordinator.webView?.load(URLRequest(url: url))
                                }
                            } label: {
                                Text(bm.title)
                                    .font(.caption)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color(.secondarySystemBackground))
                                    .foregroundStyle(.primary)
                                    .clipShape(Capsule())
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(.bar)

            if navModel.progress > 0.0 && navModel.progress < 1.0 {
                ProgressView(value: navModel.progress)
                    .progressViewStyle(.linear)
            }

            BackgroundWKWebView(
                coordinator: coordinator,
                navModel: navModel,
                initialURL: URL(string: navModel.currentURLString) ?? URL(string: "https://m.youtube.com")!
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: navModel.currentURLString) { newValue in
            if !isUrlFocused {
                urlInput = newValue
            }
        }
        .onChange(of: pendingURL) { target in
            if let url = target {
                urlInput = url.absoluteString
                coordinator.webView?.load(URLRequest(url: url))
                pendingURL = nil
            }
        }
        .task {
            // Theo dõi trạng thái video đang chạy trong WKWebView để cập nhật màn hình khóa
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

    private func loadInput() {
        let url = BrowserURLHelper.normalizeURL(urlInput)
        urlInput = url.absoluteString
        coordinator.webView?.load(URLRequest(url: url))
        isUrlFocused = false
    }

    private func applyDesktopModeAndReload() {
        guard let wv = coordinator.webView else { return }
        wv.customUserAgent = coordinator.desktopMode ? desktopSafariUA : nil
        wv.reload()
    }
}

private struct BackgroundWKWebView: UIViewRepresentable {
    @ObservedObject var coordinator: PlaybackCoordinator
    @ObservedObject var navModel: BrowserNavModel
    let initialURL: URL

    func makeCoordinator() -> Delegate {
        Delegate(navModel: navModel)
    }

    func makeUIView(context: Context) -> WKWebView {
        if let existing = coordinator.webView {
            existing.navigationDelegate = context.coordinator
            return existing
        }

        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        config.allowsAirPlayForMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []

        let userScript = WKUserScript(
            source: BrowserURLHelper.backgroundKeepAliveScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        config.userContentController.addUserScript(userScript)

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.allowsBackForwardNavigationGestures = true
        webView.navigationDelegate = context.coordinator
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

    final class Delegate: NSObject, WKNavigationDelegate {
        private let navModel: BrowserNavModel
        private var progressObs: NSKeyValueObservation?
        private var titleObs: NSKeyValueObservation?
        private var urlObs: NSKeyValueObservation?
        private var backObs: NSKeyValueObservation?
        private var fwdObs: NSKeyValueObservation?

        init(navModel: BrowserNavModel) {
            self.navModel = navModel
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

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            webView.evaluateJavaScript(BrowserURLHelper.backgroundKeepAliveScript, completionHandler: nil)
        }
    }
}
