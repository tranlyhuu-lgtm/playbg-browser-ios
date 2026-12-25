import AVFoundation
import AVKit
import Combine
import Foundation
import MediaPlayer
import UIKit
import WebKit

@MainActor
final class PlaybackCoordinator: NSObject, ObservableObject {
    static let shared = PlaybackCoordinator()

    @Published var source: PlaybackSource = .none
    @Published var currentTitle: String = "PlayBg Browser"
    @Published var currentSubtitle: String = "Phát nền khi tắt màn hình"
    @Published var isPlaying: Bool = false
    @Published var backgroundPlayEnabled: Bool = true {
        didSet {
            UserDefaults.standard.set(backgroundPlayEnabled, forKey: Keys.backgroundPlay)
        }
    }
    @Published var desktopMode: Bool = false {
        didSet {
            UserDefaults.standard.set(desktopMode, forKey: Keys.desktopMode)
            if let wv = webView {
                wv.customUserAgent = desktopMode
                    ? "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_6) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Safari/605.1.15"
                    : nil
                wv.configuration.defaultWebpagePreferences.preferredContentMode = desktopMode ? .desktop : .mobile
            }
        }
    }
    @Published var adBlockEnabled: Bool = true {
        didSet {
            UserDefaults.standard.set(adBlockEnabled, forKey: Keys.adBlockEnabled)
            if let wv = webView {
                AdBlockerEngine.shared.applyContentRules(to: wv.configuration.userContentController, enabled: adBlockEnabled)
                wv.evaluateJavaScript("window.__playBgAdBlockEnabled = \(adBlockEnabled ? "true" : "false");", completionHandler: nil)
            }
        }
    }
    @Published var autoHideBarsEnabled: Bool = true {
        didSet {
            UserDefaults.standard.set(autoHideBarsEnabled, forKey: Keys.autoHideBarsEnabled)
        }
    }
    @Published var videoDownloadEnabled: Bool = false {
        didSet {
            UserDefaults.standard.set(videoDownloadEnabled, forKey: Keys.videoDownloadEnabled)
            if videoDownloadEnabled, let wv = webView {
                VideoDownloadManager.shared.rescanCurrentPage(webView: wv)
            }
        }
    }
    @Published var incomingExternalURL: URL?
    @Published var incomingAutoPlay: Bool = false
    @Published var isFullscreen: Bool = false
    @Published var isAppInBackground: Bool = false
    @Published var playbackSpeed: Float = 1.0
    @Published var repeatOne: Bool = false
    @Published var audioOnlyMode: Bool = false
    @Published var sleepTimerRemainingSec: Int = 0
    @Published var activeMediaURL: URL?
    @Published var playerError: String?
    @Published var toastMessage: String?

    @Published var offlineItems: [OfflineMediaItem] = []
    @Published var bookmarks: [BookmarkItem] = BookmarkItem.defaults

    let avPlayer: AVPlayer = {
        let player = AVPlayer()
        player.automaticallyWaitsToMinimizeStalling = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        return player
    }()

    weak var webView: WKWebView?
    weak var activePlayerViewController: AVPlayerViewController?
    var isPictureInPictureActive: Bool = false

    private var shouldResumeAVPlayerInBackground: Bool = false
    private var isAudioSessionConfigured: Bool = false
    private var bgTransitionTaskID: UIBackgroundTaskIdentifier = .invalid
    private var sleepTimerTask: Task<Void, Never>?
    private var playerRateObserver: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var lifecycleObservers: [NSObjectProtocol] = []

    private enum Keys {
        static let backgroundPlay = "playbg_enabled"
        static let desktopMode = "playbg_desktop_mode"
        static let adBlockEnabled = "playbg_adblock_enabled"
        static let autoHideBarsEnabled = "playbg_autohide_bars"
        static let videoDownloadEnabled = "playbg_video_download_enabled"
        static let bookmarks = "playbg_bookmarks"
    }

    private override init() {
        super.init()
        if UserDefaults.standard.object(forKey: Keys.backgroundPlay) != nil {
            backgroundPlayEnabled = UserDefaults.standard.bool(forKey: Keys.backgroundPlay)
        }
        if UserDefaults.standard.object(forKey: Keys.adBlockEnabled) != nil {
            adBlockEnabled = UserDefaults.standard.bool(forKey: Keys.adBlockEnabled)
        }
        if UserDefaults.standard.object(forKey: Keys.autoHideBarsEnabled) != nil {
            autoHideBarsEnabled = UserDefaults.standard.bool(forKey: Keys.autoHideBarsEnabled)
        }
        if UserDefaults.standard.object(forKey: Keys.videoDownloadEnabled) != nil {
            videoDownloadEnabled = UserDefaults.standard.bool(forKey: Keys.videoDownloadEnabled)
        }
        desktopMode = UserDefaults.standard.bool(forKey: Keys.desktopMode)
        loadBookmarks()
        configureAudioSession()
        configureRemoteCommands()
        observePlayerState()
        observeAppLifecycleAndInterruptions()
        refreshOfflineLibrary()
    }

    func handleIncomingDeepLink(_ url: URL) {
        let scheme = (url.scheme ?? "").lowercased()
        if scheme == "playbg" {
            let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            if let rawTarget = comps?.queryItems?.first(where: { $0.name == "url" })?.value,
               let targetURL = URL(string: rawTarget) {
                incomingAutoPlay = comps?.queryItems?.first(where: { $0.name == "autoplay" })?.value != "0"
                incomingExternalURL = targetURL
                showToast("Đang mở từ Nova AI...")
            }
        } else if scheme == "http" || scheme == "https" {
            incomingAutoPlay = true
            incomingExternalURL = url
        }
    }

    // MARK: - Audio Session & Lock Screen Controls

    func configureAudioSession(force: Bool = false) {
        let session = AVAudioSession.sharedInstance()
        do {
            // Với category .playback, iOS tự hỗ trợ AirPlay & Bluetooth A2DP.
            // Không truyền .allowBluetooth / .allowAirPlay vì iOS trả lỗi OSStatus -50 khi dùng với .playback.
            // Tránh gọi lặp lại setCategory/setActive khi đang phát WKWebView để không gây tự pause video.
            if force || !isAudioSessionConfigured || session.category != .playback {
                try session.setCategory(.playback, mode: .moviePlayback, options: [])
                isAudioSessionConfigured = true
            }
            if force || source == .avPlayer {
                try session.setActive(true)
            }
        } catch {
            print("AVAudioSession setup error: \(error.localizedDescription)")
        }
    }

    private func configureRemoteCommands() {
        UIApplication.shared.beginReceivingRemoteControlEvents()
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resumeActive() }
            return .success
        }

        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pauseAll() }
            return .success
        }

        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }

        center.skipForwardCommand.isEnabled = true
        center.skipForwardCommand.preferredIntervals = [10]
        center.skipForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.seek(bySeconds: 10) }
            return .success
        }

        center.skipBackwardCommand.isEnabled = true
        center.skipBackwardCommand.preferredIntervals = [10]
        center.skipBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.seek(bySeconds: -10) }
            return .success
        }
    }

    private func updateNowPlayingInfo() {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: currentTitle,
            MPMediaItemPropertyArtist: currentSubtitle,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(playbackSpeed) : 0.0
        ]
        if source == .avPlayer, let item = avPlayer.currentItem {
            let duration = CMTimeGetSeconds(item.duration)
            let elapsed = CMTimeGetSeconds(avPlayer.currentTime())
            if duration.isFinite && duration > 0 {
                info[MPMediaItemPropertyPlaybackDuration] = duration
            }
            if elapsed.isFinite && elapsed >= 0 {
                info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed
            }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func observePlayerState() {
        playerRateObserver = avPlayer.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            Task { @MainActor [weak self] in
                guard let self, self.source == .avPlayer else { return }
                self.isPlaying = (player.timeControlStatus == .playing)
                self.updateNowPlayingInfo()
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard let finishedItem = notification.object as? AVPlayerItem,
                      finishedItem === self.avPlayer.currentItem else { return }
                if self.repeatOne {
                    self.avPlayer.seek(to: .zero)
                    self.avPlayer.playImmediately(atRate: self.playbackSpeed)
                } else {
                    self.isPlaying = false
                    self.updateNowPlayingInfo()
                }
            }
        }
    }

    // MARK: - App Lifecycle (Background Video Keep-Alive)

    private func observeAppLifecycleAndInterruptions() {
        let nc = NotificationCenter.default

        nc.addObserver(
            self,
            selector: #selector(onAppWillResignActive),
            name: UIApplication.willResignActiveNotification,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(onAppDidEnterBackground),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(onAppWillEnterForeground),
            name: UIApplication.willEnterForegroundNotification,
            object: nil
        )

        let interruptObs = nc.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor [weak self] in
                self?.handleAudioInterruption(notification)
            }
        }

        lifecycleObservers = [interruptObs]
    }

    @objc private func onAppWillResignActive() {
        // KHÔNG gọi configureAudioSession(force: true) ở đây vì sẽ làm gián đoạn audio của WKWebView!
        if backgroundPlayEnabled && source == .browser {
            webView?.evaluateJavaScript("window.__bgMarkEnteringBg && window.__bgMarkEnteringBg();", completionHandler: nil)
        }
        if source == .avPlayer {
            let activelyPlaying = (avPlayer.timeControlStatus == .playing || avPlayer.rate > 0)
            if activelyPlaying {
                shouldResumeAVPlayerInBackground = true
            }
        }
    }

    @objc private func onAppDidEnterBackground() {
        handleDidEnterBackground()
    }

    @objc private func onAppWillEnterForeground() {
        handleWillEnterForeground()
    }

    private func handleAudioInterruption(_ notification: Notification) {
        guard let userInfo = notification.userInfo,
              let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else {
            return
        }
        if type == .ended,
           let optionsValue = userInfo[AVAudioSessionInterruptionOptionKey] as? UInt {
            let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)
            if options.contains(.shouldResume) && backgroundPlayEnabled {
                if source == .avPlayer {
            configureAudioSession(force: true)
        } else {
            configureAudioSession(force: false)
        }
                if source == .avPlayer && shouldResumeAVPlayerInBackground {
                    avPlayer.playImmediately(atRate: playbackSpeed)
                } else if source == .browser {
                    webView?.evaluateJavaScript("window.__bgResumeIfWasPlaying && window.__bgResumeIfWasPlaying();", completionHandler: nil)
                }
            }
        }
    }

    func handleDidEnterBackground() {
        let wasAlreadyInBackground = isAppInBackground
        isAppInBackground = true
        if !backgroundPlayEnabled {
            pauseAll()
            return
        }
        if source == .avPlayer {
            configureAudioSession(force: true)
        } else {
            configureAudioSession(force: false)
        }

        if source == .avPlayer {
            let wantPlaying = shouldResumeAVPlayerInBackground ||
                avPlayer.timeControlStatus == .playing ||
                avPlayer.rate > 0 ||
                isPlaying

            if wantPlaying {
                shouldResumeAVPlayerInBackground = true
            }

            // Tách player khỏi AVPlayerViewController ngay lập tức (đồng bộ) khi khóa màn hình
            // để AVKit không tự tạm dừng âm thanh của video offline.
            if !isPictureInPictureActive, let vc = activePlayerViewController, vc.player != nil {
                vc.player = nil
            }

            if wantPlaying {
                if avPlayer.timeControlStatus != .playing {
                    avPlayer.playImmediately(atRate: playbackSpeed)
                }
                if !wasAlreadyInBackground {
                    for delay in [0.15, 0.5] {
                        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                            guard let self,
                                  self.isAppInBackground,
                                  self.backgroundPlayEnabled,
                                  self.source == .avPlayer,
                                  self.shouldResumeAVPlayerInBackground else { return }
                            self.configureAudioSession()
                            if !self.isPictureInPictureActive,
                               let vc = self.activePlayerViewController,
                               vc.player != nil {
                                vc.player = nil
                            }
                            if self.avPlayer.timeControlStatus != .playing {
                                self.avPlayer.playImmediately(atRate: self.playbackSpeed)
                            }
                            self.updateNowPlayingInfo()
                        }
                    }
                }
            }
        } else if source == .browser && !wasAlreadyInBackground {
            // Giữ background task ngắn (3.5s) để iOS không đóng băng timer/JS của WKWebView trong lúc khóa màn hình
            if bgTransitionTaskID != .invalid {
                UIApplication.shared.endBackgroundTask(bgTransitionTaskID)
                bgTransitionTaskID = .invalid
            }
            bgTransitionTaskID = UIApplication.shared.beginBackgroundTask(withName: "PlayBgResume") { [weak self] in
                if let self, self.bgTransitionTaskID != .invalid {
                    UIApplication.shared.endBackgroundTask(self.bgTransitionTaskID)
                    self.bgTransitionTaskID = .invalid
                }
            }

            // Đánh dấu + khôi phục liên tục từ 0ms đến 1.8s (bao trọn thời điểm WKWebView tự pause ở ~0.7s-1.0s)
            webView?.evaluateJavaScript("window.__bgMarkEnteringBg && window.__bgMarkEnteringBg();", completionHandler: nil)
            for delay in [0.05, 0.15, 0.35, 0.70, 1.15, 1.80] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self, self.isAppInBackground, self.backgroundPlayEnabled, self.source == .browser else { return }
                    self.webView?.evaluateJavaScript("window.__bgResumeIfWasPlaying && window.__bgResumeIfWasPlaying();", completionHandler: nil)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [weak self] in
                if let self, self.bgTransitionTaskID != .invalid {
                    UIApplication.shared.endBackgroundTask(self.bgTransitionTaskID)
                    self.bgTransitionTaskID = .invalid
                }
            }
        }
        updateNowPlayingInfo()
    }

    func handleWillEnterForeground() {
        isAppInBackground = false
        if let vc = activePlayerViewController, vc.player !== avPlayer {
            vc.player = avPlayer
        }
        updateNowPlayingInfo()
    }

    // MARK: - Playback Controls

    func playWithAVPlayer(url: URL, title: String, subtitle: String) {
        pauseWebViewOnly()
        if source == .avPlayer {
            configureAudioSession(force: true)
        } else {
            configureAudioSession(force: false)
        }

        playerError = nil
        activeMediaURL = url
        source = .avPlayer
        currentTitle = title
        currentSubtitle = subtitle
        shouldResumeAVPlayerInBackground = true

        let item = AVPlayerItem(url: url)
        avPlayer.replaceCurrentItem(with: item)
        if !isAppInBackground, let vc = activePlayerViewController, vc.player !== avPlayer {
            vc.player = avPlayer
        }
        avPlayer.playImmediately(atRate: playbackSpeed)
        isPlaying = true
        updateNowPlayingInfo()
    }

    func notifyBrowserPlaying(title: String, urlString: String) {
        let switchedToBrowser = (source != .browser)
        if source == .avPlayer && avPlayer.timeControlStatus == .playing {
            avPlayer.pause()
        }
        shouldResumeAVPlayerInBackground = false
        if switchedToBrowser {
            configureAudioSession()
        }
        let cleanTitle = title.isEmpty ? "Trình duyệt Video" : title
        let host = URL(string: urlString)?.host ?? "Online"
        let cleanSubtitle = "Trình duyệt • \(host)"

        let metadataChanged = switchedToBrowser ||
            currentTitle != cleanTitle ||
            currentSubtitle != cleanSubtitle ||
            !isPlaying

        source = .browser
        currentTitle = cleanTitle
        currentSubtitle = cleanSubtitle
        isPlaying = true

        if metadataChanged {
            updateNowPlayingInfo()
        }
    }

    func togglePlayPause() {
        switch source {
        case .avPlayer:
            if avPlayer.timeControlStatus == .playing {
                shouldResumeAVPlayerInBackground = false
                avPlayer.pause()
                isPlaying = false
            } else {
                configureAudioSession()
                shouldResumeAVPlayerInBackground = true
                avPlayer.playImmediately(atRate: playbackSpeed)
                isPlaying = true
            }
            updateNowPlayingInfo()

        case .browser:
            webView?.evaluateJavaScript("window.__bgToggle && window.__bgToggle();") { [weak self] result, _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let state = (result as? String) ?? ""
                    self.isPlaying = (state == "playing")
                    self.updateNowPlayingInfo()
                }
            }

        case .none:
            break
        }
    }

    func resumeActive() {
        configureAudioSession()
        switch source {
        case .avPlayer:
            shouldResumeAVPlayerInBackground = true
            avPlayer.playImmediately(atRate: playbackSpeed)
            isPlaying = true
        case .browser:
            webView?.evaluateJavaScript("window.__bgPlay && window.__bgPlay();", completionHandler: nil)
            isPlaying = true
        case .none:
            break
        }
        updateNowPlayingInfo()
    }

    func pauseAll() {
        shouldResumeAVPlayerInBackground = false
        avPlayer.pause()
        pauseWebViewOnly()
        isPlaying = false
        updateNowPlayingInfo()
    }

    private func pauseWebViewOnly() {
        webView?.evaluateJavaScript("window.__bgPause && window.__bgPause();", completionHandler: nil)
    }

    func seek(bySeconds delta: Double) {
        switch source {
        case .avPlayer:
            let current = CMTimeGetSeconds(avPlayer.currentTime())
            guard current.isFinite else { return }
            let target = max(0, current + delta)
            avPlayer.seek(to: CMTime(seconds: target, preferredTimescale: 600))
            updateNowPlayingInfo()

        case .browser:
            webView?.evaluateJavaScript("window.__bgSeek && window.__bgSeek(\(Int(delta)));", completionHandler: nil)

        case .none:
            break
        }
    }

    func cyclePlaybackSpeed() {
        let speeds: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0, 0.5]
        if let idx = speeds.firstIndex(of: playbackSpeed) {
            playbackSpeed = speeds[(idx + 1) % speeds.count]
        } else {
            playbackSpeed = 1.0
        }
        if source == .avPlayer && isPlaying {
            avPlayer.rate = playbackSpeed
        }
        updateNowPlayingInfo()
    }

    // MARK: - Sleep Timer

    func startSleepTimer(minutes: Int) {
        sleepTimerTask?.cancel()
        guard minutes > 0 else {
            sleepTimerRemainingSec = 0
            showToast("Đã hủy hẹn giờ tắt")
            return
        }
        sleepTimerRemainingSec = minutes * 60
        showToast("Đã hẹn giờ tắt phát sau \(minutes) phút")

        sleepTimerTask = Task { [weak self] in
            while let self, self.sleepTimerRemainingSec > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
                self.sleepTimerRemainingSec -= 1
            }
            guard let self, !Task.isCancelled else { return }
            self.pauseAll()
            self.showToast("Đã tự dừng phát theo hẹn giờ")
        }
    }

    // MARK: - Offline Library (Documents/OfflineVideos)

    var offlineDirectoryURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dir = docs.appendingPathComponent("OfflineVideos", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    func refreshOfflineLibrary() {
        let dir = offlineDirectoryURL
        let docsRoot = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let supportedExts: Set<String> = ["mp4", "mov", "m4v", "mkv", "webm", "mp3", "m4a", "wav", "aac", "flac"]
        let audioExts: Set<String> = ["mp3", "m4a", "wav", "aac", "flac"]

        Task.detached(priority: .userInitiated) {
            var collected: [URL] = []
            for folder in [dir, docsRoot] {
                if let files = try? FileManager.default.contentsOfDirectory(
                    at: folder,
                    includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
                    options: [.skipsHiddenFiles]
                ) {
                    for file in files where supportedExts.contains(file.pathExtension.lowercased()) {
                        collected.append(file)
                    }
                }
            }

            let unique = Array(Set(collected))
            var built: [OfflineMediaItem] = []
            for fileURL in unique {
                let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey])
                let size = Int64(values?.fileSize ?? 0)
                let asset = AVURLAsset(url: fileURL)
                let durationTime = try? await asset.load(.duration)
                let durationSec = durationTime.map { CMTimeGetSeconds($0) } ?? 0
                built.append(
                    OfflineMediaItem(
                        id: fileURL.path,
                        title: fileURL.lastPathComponent,
                        fileURL: fileURL,
                        durationSeconds: durationSec.isFinite ? durationSec : 0,
                        fileSizeBytes: size,
                        isAudioOnly: audioExts.contains(fileURL.pathExtension.lowercased())
                    )
                )
            }
            built.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            await MainActor.run {
                self.offlineItems = built
            }
        }
    }

    func importOfflineFile(from sourceURL: URL) {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if accessed { sourceURL.stopAccessingSecurityScopedResource() }
        }
        let dest = uniqueDestinationURL(for: sourceURL.lastPathComponent)
        do {
            try FileManager.default.copyItem(at: sourceURL, to: dest)
            refreshOfflineLibrary()
            playWithAVPlayer(url: dest, title: dest.lastPathComponent, subtitle: "Video Offline • iPhone")
            showToast("Đã nhập: \(dest.lastPathComponent)")
        } catch {
            showToast("Không thể nhập tệp: \(error.localizedDescription)")
        }
    }

    func saveTemporaryImportedData(data: Data, suggestedName: String) {
        let dest = uniqueDestinationURL(for: suggestedName)
        do {
            try data.write(to: dest, options: .atomic)
            refreshOfflineLibrary()
            playWithAVPlayer(url: dest, title: dest.lastPathComponent, subtitle: "Video Offline • Thư viện Ảnh")
            showToast("Đã nhập video từ Ảnh")
        } catch {
            showToast("Lỗi lưu video: \(error.localizedDescription)")
        }
    }

    func deleteOfflineItem(_ item: OfflineMediaItem) {
        if activeMediaURL == item.fileURL {
            avPlayer.pause()
            avPlayer.replaceCurrentItem(with: nil)
            activeMediaURL = nil
            source = .none
            isPlaying = false
        }
        try? FileManager.default.removeItem(at: item.fileURL)
        refreshOfflineLibrary()
    }

    private func uniqueDestinationURL(for fileName: String) -> URL {
        var candidate = offlineDirectoryURL.appendingPathComponent(fileName)
        if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        let base = candidate.deletingPathExtension().lastPathComponent
        let ext = candidate.pathExtension
        var index = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            let name = ext.isEmpty ? "\(base) (\(index))" : "\(base) (\(index)).\(ext)"
            candidate = offlineDirectoryURL.appendingPathComponent(name)
            index += 1
        }
        return candidate
    }

    // MARK: - Bookmarks

    private func loadBookmarks() {
        guard let data = UserDefaults.standard.data(forKey: Keys.bookmarks),
              let decoded = try? JSONDecoder().decode([BookmarkItem].self, from: data),
              !decoded.isEmpty else {
            bookmarks = BookmarkItem.defaults
            return
        }
        bookmarks = decoded
    }

    func addBookmark(title: String, url: String) {
        let cleanURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanURL.isEmpty else { return }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = BookmarkItem(title: cleanTitle.isEmpty ? cleanURL : cleanTitle, url: cleanURL)
        bookmarks.removeAll { $0.url == cleanURL }
        bookmarks.insert(item, at: 0)
        persistBookmarks()
        showToast("Đã lưu dấu trang: \(item.title)")
    }

    func removeBookmark(url: String) {
        bookmarks.removeAll { $0.url == url }
        persistBookmarks()
    }

    private func persistBookmarks() {
        if let data = try? JSONEncoder().encode(bookmarks) {
            UserDefaults.standard.set(data, forKey: Keys.bookmarks)
        }
    }

    func showToast(_ message: String) {
        toastMessage = message
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            if self?.toastMessage == message {
                self?.toastMessage = nil
            }
        }
    }
}
