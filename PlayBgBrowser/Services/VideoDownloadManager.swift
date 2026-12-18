import AVFoundation
import CommonCrypto
import Foundation
import WebKit

@MainActor
final class VideoDownloadManager: ObservableObject {
    static let shared = VideoDownloadManager()

    @Published var detectedOptions: [DetectedMediaOption] = []
    @Published var isScanning: Bool = false
    @Published var tasks: [DownloadTaskState] = []

    var activeDownloadCount: Int {
        tasks.filter {
            $0.status == .queued || $0.status == .downloading || $0.status == .processing
        }.count
    }

    private var currentTrackedKey: String = ""
    private var currentPageUrl: String = ""
    private var currentPageTitle: String = ""
    private var capturedPoToken: String = ""
    private var capturedVisitorData: String = ""

    private var expandedHlsUrls: Set<String> = []
    private var resolveTask: Task<Void, Never>?
    private var activeTasks: [String: Task<Void, Never>] = [:]

    private let defaultMobileUA =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_3 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.3 Mobile/15E148 Safari/604.1"

    private init() {}

    // MARK: - Page & Sniffer Events

    func updateBotGuardTokens(poToken: String, visitorData: String) {
        let p = poToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let v = visitorData.trimmingCharacters(in: .whitespacesAndNewlines)
        if p.count >= 16 { capturedPoToken = p }
        if v.count >= 10 { capturedVisitorData = v }
    }

    func onPageNavigated(url: String, title: String) {
        let cleanUrl = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUrl.isEmpty else { return }
        let cleanTitle = title
            .replacingOccurrences(of: " - YouTube", with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        currentPageUrl = cleanUrl
        if !cleanTitle.isEmpty { currentPageTitle = cleanTitle }

        let ytId = VideoSnifferEngine.extractYouTubeVideoId(from: cleanUrl)
        let key = ytId != nil ? "yt:\(ytId!)" : "page:\(cleanUrl.components(separatedBy: "#").first ?? cleanUrl)"
        if key == currentTrackedKey {
            if !cleanTitle.isEmpty {
                refreshTitlesInDetected(cleanTitle)
            }
            return
        }

        currentTrackedKey = key
        expandedHlsUrls.removeAll()
        resolveTask?.cancel()
        detectedOptions = []

        if let vid = ytId {
            resolveYouTubeFallback(videoId: vid, pageUrl: cleanUrl, title: cleanTitle)
        } else {
            isScanning = false
        }
    }

    func rescanCurrentPage(webView: WKWebView?) {
        webView?.evaluateJavaScript("window.__bgPlay && window.__bgPlay();", completionHandler: nil)
        webView?.evaluateJavaScript("window.__playBgScanMediaNow && window.__playBgScanMediaNow();", completionHandler: nil)
        let url = webView?.url?.absoluteString ?? currentPageUrl
        let title = webView?.title ?? currentPageTitle
        if let vid = VideoSnifferEngine.extractYouTubeVideoId(from: url) {
            resolveYouTubeFallback(videoId: vid, pageUrl: url, title: title)
        }
        PlaybackCoordinator.shared.showToast("Đang phát & quét luồng video gốc...")
    }

    func handleJsMessage(_ body: [String: Any]) {
        guard let type = body["type"] as? String else { return }
        switch type {
        case "ytTokens":
            let pot = body["poToken"] as? String ?? ""
            let vd = body["visitorData"] as? String ?? ""
            updateBotGuardTokens(poToken: pot, visitorData: vd)

        case "directElement":
            guard let url = body["url"] as? String, !url.isEmpty else { return }
            let isAudio = (body["isAudio"] as? Bool) ?? false
            let title = (body["title"] as? String) ?? currentPageTitle
            let pageUrl = (body["pageUrl"] as? String) ?? currentPageUrl
            let height = (body["height"] as? Int) ?? 0
            Task {
                let headers = await buildWebViewHeaders(for: url, referer: pageUrl)
                let options = VideoSnifferEngine.buildDirectElementOptions(
                    mediaUrl: url,
                    isAudio: isAudio,
                    title: title,
                    pageUrl: pageUrl,
                    videoHeight: height,
                    headers: headers
                )
                mergeOptions(options)
                expandHlsMastersIfNeeded(options)
            }

        case "mediaUrl":
            guard let url = body["url"] as? String, !url.isEmpty else { return }
            let title = (body["title"] as? String) ?? currentPageTitle
            let pageUrl = (body["pageUrl"] as? String) ?? currentPageUrl
            Task {
                let headers = await buildWebViewHeaders(for: url, referer: pageUrl)
                let options = VideoSnifferEngine.detectMediaFromUrl(
                    urlString: url,
                    title: title,
                    pageUrl: pageUrl,
                    headers: headers
                )
                mergeOptions(options)
                expandHlsMastersIfNeeded(options)
            }

        case "ytPlayerJson":
            guard let json = body["json"] as? String, !json.isEmpty else { return }
            let title = (body["title"] as? String) ?? currentPageTitle
            let pageUrl = (body["pageUrl"] as? String) ?? currentPageUrl
            Task {
                let headers = await buildWebViewHeaders(for: pageUrl, referer: pageUrl)
                let options = VideoSnifferEngine.parseYouTubePlayerJSON(
                    json,
                    pageUrl: pageUrl,
                    fallbackTitle: title,
                    headers: headers,
                    isLive: true
                )
                mergeOptions(options)
                expandHlsMastersIfNeeded(options)
            }

        default:
            break
        }
    }

    private func resolveYouTubeFallback(videoId: String, pageUrl: String, title: String) {
        resolveTask?.cancel()
        let tracked = currentTrackedKey
        resolveTask = Task {
            isScanning = true
            defer { isScanning = false }

            let iosUA = "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)"
            let androidUA = "com.google.android.youtube/20.10.38 (Linux; U; Android 14) gzip"

            let profiles: [(name: String, ver: String, id: String, ua: String, make: String, model: String, os: String, osVer: String)] = [
                ("IOS", "20.10.4", "5", iosUA, "Apple", "iPhone16,2", "iPhone", "18.3.2.22D82"),
                ("ANDROID", "20.10.38", "3", androidUA, "Google", "Pixel 8", "Android", "14")
            ]

            for profile in profiles {
                if Task.isCancelled { return }
                guard let url = URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false") else { continue }
                var req = URLRequest(url: url)
                req.httpMethod = "POST"
                req.timeoutInterval = 10
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.setValue(profile.ua, forHTTPHeaderField: "User-Agent")
                req.setValue(profile.id, forHTTPHeaderField: "X-YouTube-Client-Name")
                req.setValue(profile.ver, forHTTPHeaderField: "X-YouTube-Client-Version")

                var clientDict: [String: Any] = [
                    "clientName": profile.name,
                    "clientVersion": profile.ver,
                    "hl": "vi",
                    "gl": "VN",
                    "deviceMake": profile.make,
                    "deviceModel": profile.model,
                    "osName": profile.os,
                    "osVersion": profile.osVer
                ]
                if !capturedVisitorData.isEmpty {
                    clientDict["visitorData"] = capturedVisitorData
                }

                var payload: [String: Any] = [
                    "videoId": videoId,
                    "contentCheckOk": true,
                    "racyCheckOk": true,
                    "context": ["client": clientDict]
                ]
                if !capturedPoToken.isEmpty {
                    payload["serviceIntegrityDimensions"] = ["poToken": capturedPoToken]
                }

                guard let bodyData = try? JSONSerialization.data(withJSONObject: payload) else { continue }
                req.httpBody = bodyData

                if let (data, resp) = try? await URLSession.shared.data(for: req),
                   let http = resp as? HTTPURLResponse,
                   (200...299).contains(http.statusCode),
                   let jsonStr = String(data: data, encoding: .utf8) {
                    let headers = ["User-Agent": profile.ua]
                    let parsed = VideoSnifferEngine.parseYouTubePlayerJSON(
                        jsonStr,
                        pageUrl: pageUrl,
                        fallbackTitle: title,
                        headers: headers,
                        isLive: false
                    )
                    // Chỉ giữ lại luồng Innertube nếu đã xác thực tải được qua mốc 2 MB (tránh hiện link 403 sau 60s!)
                    let hlsItems = parsed.filter { $0.streamKind == .hlsMaster }
                    if let firstHls = hlsItems.first,
                       let text = try? await fetchText(urlString: firstHls.mediaUrl, headers: firstHls.headers),
                       text.contains("#EXTM3U"),
                       currentTrackedKey == tracked {
                        mergeOptions(hlsItems)
                        expandHlsMastersIfNeeded(hlsItems)
                        break
                    }
                    if let probe = parsed.first(where: { $0.streamKind == .directAudio || $0.streamKind == .directVideo }),
                       await verifyDeepOffsetDownloadable(urlString: probe.mediaUrl, headers: probe.headers),
                       currentTrackedKey == tracked {
                        mergeOptions(parsed)
                        break
                    }
                }
            }
        }
    }

    /// Kiểm tra tải thực tế tại vị trí 2 MB (sau mốc 60 giây) để loại bỏ hoàn toàn link YouTube bị chặn 403.
    private func verifyDeepOffsetDownloadable(urlString: String, headers: [String: String]) async -> Bool {
        let sep = urlString.contains("?") ? "&" : "?"
        let probeUrl = "\(urlString)\(sep)range=2000000-2001023"
        guard let url = URL(string: probeUrl) else { return false }
        var req = URLRequest(url: url)
        req.timeoutInterval = 6
        applyHeaders(headers, to: &req)
        guard let (_, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse else {
            return false
        }
        return (200...299).contains(http.statusCode)
    }

    private func expandHlsMastersIfNeeded(_ options: [DetectedMediaOption]) {
        for opt in options where opt.streamKind == .hlsMaster {
            guard expandedHlsUrls.insert(opt.mediaUrl).inserted else { continue }
            Task {
                guard let text = try? await fetchText(urlString: opt.mediaUrl, headers: opt.headers) else { return }
                let variants = VideoSnifferEngine.parseHlsMasterPlaylist(playlistText: text, parent: opt)
                guard !variants.isEmpty else { return }
                let filtered = detectedOptions.filter { !($0.streamKind == .hlsMaster && $0.mediaUrl == opt.mediaUrl) }
                detectedOptions = dedupeAndSort(filtered + variants)
            }
        }
    }

    private func mergeOptions(_ incoming: [DetectedMediaOption]) {
        guard !incoming.isEmpty else { return }
        detectedOptions = dedupeAndSort(detectedOptions + incoming)
    }

    private func dedupeAndSort(_ items: [DetectedMediaOption]) -> [DetectedMediaOption] {
        var map: [String: DetectedMediaOption] = [:]
        var order: [String] = []
        for item in items {
            let baseUrl = item.mediaUrl.components(separatedBy: "?").first ?? item.mediaUrl
            let key: String
            if item.itag > 0 {
                key = "\(item.mediaType.rawValue)|itag_\(item.itag)|\(item.isLiveCaptured)"
            } else {
                key = "\(item.mediaType.rawValue)|\(item.height)|\(item.fileExtension)|\(baseUrl)"
            }
            if let existing = map[key] {
                if item.isLiveCaptured || item.estimatedSizeBytes > existing.estimatedSizeBytes {
                    map[key] = item
                }
            } else {
                map[key] = item
                order.append(key)
            }
        }
        let unique = order.compactMap { map[$0] }
        return unique.sorted {
            if $0.mediaType != $1.mediaType {
                return $0.mediaType == .video
            }
            return $0.sortScore > $1.sortScore
        }.prefix(24).map { $0 }
    }

    private func refreshTitlesInDetected(_ newTitle: String) {
        detectedOptions = detectedOptions.map { opt in
            if opt.title.isEmpty || opt.title == "YouTube" || opt.title == "Video tải xuống" || opt.title == "Video HLS" {
                return DetectedMediaOption(
                    id: opt.id,
                    title: newTitle,
                    sourcePageUrl: opt.sourcePageUrl,
                    mediaUrl: opt.mediaUrl,
                    mediaType: opt.mediaType,
                    streamKind: opt.streamKind,
                    qualityLabel: opt.qualityLabel,
                    height: opt.height,
                    bitrateKbps: opt.bitrateKbps,
                    fileExtension: opt.fileExtension,
                    estimatedSizeBytes: opt.estimatedSizeBytes,
                    audioPairUrl: opt.audioPairUrl,
                    audioPairIsHls: opt.audioPairIsHls,
                    headers: opt.headers,
                    extractAudioAfterDownload: opt.extractAudioAfterDownload,
                    isLiveCaptured: opt.isLiveCaptured,
                    itag: opt.itag,
                    sourceTag: opt.sourceTag
                )
            }
            return opt
        }
    }

    // MARK: - 1-Tap Download Execution

    func startDownload(option: DetectedMediaOption) {
        let taskId = UUID().uuidString
        let initial = DownloadTaskState(
            id: taskId,
            title: option.title,
            qualityLabel: option.qualityLabel,
            mediaType: option.mediaType,
            status: .queued,
            progressPercent: 0,
            totalBytes: option.estimatedSizeBytes,
            statusDetail: "Đang kết nối...",
            retryOption: option
        )
        tasks.insert(initial, at: 0)
        if tasks.count > 25 { tasks = Array(tasks.prefix(25)) }
        PlaybackCoordinator.shared.showToast("Bắt đầu tải: \(option.qualityLabel)")

        let job = Task {
            let workDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("playbg_dl_\(taskId)", isDirectory: true)
            try? FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
            defer {
                try? FileManager.default.removeItem(at: workDir)
                activeTasks.removeValue(forKey: taskId)
            }

            do {
                let output = try await executeDownloadWithFallback(taskId: taskId, option: option, workDir: workDir)
                try Task.checkCancellation()

                updateTask(taskId) {
                    $0.status = .processing
                    $0.progressPercent = 96
                    $0.statusDetail = "Đang lưu vào Video Offline..."
                }

                let safeTitle = sanitizeFileName(option.title)
                let qTag = (option.mediaType == .video && option.height > 0) ? "_\(option.height)p" : ""
                let destName = "\(safeTitle)\(qTag).\(output.ext)"
                let destURL = uniqueOfflineDestination(fileName: destName)

                if FileManager.default.fileExists(atPath: destURL.path) {
                    try? FileManager.default.removeItem(at: destURL)
                }
                try FileManager.default.moveItem(at: output.fileURL, to: destURL)

                let finalSize = (try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) } ?? 0
                updateTask(taskId) {
                    $0.status = .completed
                    $0.progressPercent = 100
                    $0.downloadedBytes = finalSize
                    $0.totalBytes = finalSize
                    $0.statusDetail = "Hoàn tất • \(BrowserURLHelper.formatFileSize(finalSize))"
                    $0.savedFileURL = destURL
                }
                PlaybackCoordinator.shared.refreshOfflineLibrary()
                PlaybackCoordinator.shared.showToast("Đã tải xong: \(option.title)")
            } catch is CancellationError {
                updateTask(taskId) {
                    $0.status = .cancelled
                    $0.statusDetail = "Đã hủy tải xuống"
                }
            } catch {
                updateTask(taskId) {
                    $0.status = .failed
                    $0.statusDetail = "Tải thất bại"
                    $0.errorMessage = error.localizedDescription
                }
            }
        }
        activeTasks[taskId] = job
    }

    func cancelDownload(taskId: String) {
        activeTasks[taskId]?.cancel()
    }

    func clearFinishedTasks() {
        tasks.removeAll { $0.status == .completed || $0.status == .failed || $0.status == .cancelled }
    }

    private func executeDownloadWithFallback(
        taskId: String,
        option: DetectedMediaOption,
        workDir: URL
    ) async throws -> (fileURL: URL, ext: String) {
        do {
            return try await executeSingleOption(taskId: taskId, option: option, workDir: workDir)
        } catch {
            if error is CancellationError { throw error }
            // Nếu tải luồng API bị 403 -> tự chuyển sang luồng HLS/Video trực tiếp đang phát trong WKWebView!
            if !option.isLiveCaptured,
               let liveAlt = detectedOptions.first(where: { $0.isLiveCaptured && $0.mediaType == option.mediaType }) {
                updateTask(taskId) {
                    $0.progressPercent = 5
                    $0.statusDetail = "Chuyển sang luồng trực tiếp từ trình duyệt..."
                }
                let altDir = workDir.appendingPathComponent("fallback", isDirectory: true)
                try? FileManager.default.createDirectory(at: altDir, withIntermediateDirectories: true)
                return try await executeSingleOption(taskId: taskId, option: liveAlt, workDir: altDir)
            }
            throw error
        }
    }

    private func executeSingleOption(
        taskId: String,
        option: DetectedMediaOption,
        workDir: URL
    ) async throws -> (fileURL: URL, ext: String) {
        switch option.streamKind {
        case .directVideo, .directAudio:
            return try await downloadDirect(taskId: taskId, option: option, workDir: workDir)

        case .adaptiveVideoAudioPair:
            return try await downloadAdaptiveAndMux(taskId: taskId, option: option, workDir: workDir)

        case .hlsMaster, .hlsMedia:
            return try await downloadHls(taskId: taskId, option: option, workDir: workDir)
        }
    }

    // MARK: - Direct Download & Audio Extraction

    private func downloadDirect(
        taskId: String,
        option: DetectedMediaOption,
        workDir: URL
    ) async throws -> (fileURL: URL, ext: String) {
        let rawExt = option.extractAudioAfterDownload ? "mp4" : option.fileExtension
        let rawFile = workDir.appendingPathComponent("direct_raw.\(rawExt)")
        let maxPct = option.extractAudioAfterDownload ? 84 : 95

        try await downloadStream(
            urlString: attachPoTokenIfNeeded(option.mediaUrl),
            headers: option.headers,
            expectedBytes: option.estimatedSizeBytes,
            destination: rawFile
        ) { downloaded, total in
            let pct = total > 0 ? min(maxPct, max(1, Int((downloaded * Int64(maxPct)) / total))) : 20
            let detail = total > 0
                ? "Đang tải \(BrowserURLHelper.formatFileSize(downloaded)) / \(BrowserURLHelper.formatFileSize(total))"
                : "Đang tải \(BrowserURLHelper.formatFileSize(downloaded))..."
            self.updateTask(taskId) {
                $0.status = .downloading
                $0.progressPercent = pct
                $0.downloadedBytes = downloaded
                $0.totalBytes = total > 0 ? total : $0.totalBytes
                $0.statusDetail = detail
            }
        }

        if option.extractAudioAfterDownload {
            updateTask(taskId) {
                $0.status = .processing
                $0.progressPercent = 88
                $0.statusDetail = "Đang tách âm thanh sang M4A..."
            }
            let outM4a = workDir.appendingPathComponent("extracted_audio.m4a")
            try await exportAudioOnlyM4A(sourceURL: rawFile, outputURL: outM4a)
            return (outM4a, "m4a")
        }

        return (rawFile, option.fileExtension)
    }

    // MARK: - Adaptive Video + Audio Muxing (AVMutableComposition)

    private func downloadAdaptiveAndMux(
        taskId: String,
        option: DetectedMediaOption,
        workDir: URL
    ) async throws -> (fileURL: URL, ext: String) {
        guard let audioUrl = option.audioPairUrl else {
            return try await downloadDirect(taskId: taskId, option: option, workDir: workDir)
        }

        let videoFile = workDir.appendingPathComponent("video_track.mp4")
        let audioFile = workDir.appendingPathComponent("audio_track.m4a")

        try await downloadStream(
            urlString: attachPoTokenIfNeeded(option.mediaUrl),
            headers: option.headers,
            expectedBytes: option.estimatedSizeBytes,
            destination: videoFile
        ) { downloaded, total in
            let pct = total > 0 ? min(68, max(1, Int((downloaded * 68) / total))) : 20
            let detail = total > 0
                ? "Đang tải Video \(BrowserURLHelper.formatFileSize(downloaded)) / \(BrowserURLHelper.formatFileSize(total))"
                : "Đang tải Video \(BrowserURLHelper.formatFileSize(downloaded))..."
            self.updateTask(taskId) {
                $0.status = .downloading
                $0.progressPercent = pct
                $0.downloadedBytes = downloaded
                $0.statusDetail = detail
            }
        }

        try await downloadStream(
            urlString: attachPoTokenIfNeeded(audioUrl),
            headers: option.headers,
            expectedBytes: 0,
            destination: audioFile
        ) { downloaded, total in
            let pct = total > 0 ? 68 + min(20, max(1, Int((downloaded * 20) / total))) : 78
            self.updateTask(taskId) {
                $0.status = .downloading
                $0.progressPercent = pct
                $0.statusDetail = "Đang tải Âm thanh (\(pct)%)..."
            }
        }

        updateTask(taskId) {
            $0.status = .processing
            $0.progressPercent = 90
            $0.statusDetail = "Đang ghép hình & tiếng thành MP4..."
        }

        let mergedFile = workDir.appendingPathComponent("merged_video.mp4")
        try await muxVideoAndAudio(videoURL: videoFile, audioURL: audioFile, outputURL: mergedFile)
        return (mergedFile, "mp4")
    }

    // MARK: - HLS (.m3u8) Download + Optional Separate Audio Group Muxing

    private func downloadHls(
        taskId: String,
        option: DetectedMediaOption,
        workDir: URL
    ) async throws -> (fileURL: URL, ext: String) {
        updateTask(taskId) {
            $0.status = .downloading
            $0.progressPercent = 2
            $0.statusDetail = "Đang đọc luồng HLS..."
        }

        var mediaPlaylistUrl = option.mediaUrl
        var pairedAudioHlsUrl = option.audioPairIsHls ? option.audioPairUrl : nil
        var playlistText = try await fetchText(urlString: mediaPlaylistUrl, headers: option.headers)

        if playlistText.contains("#EXT-X-STREAM-INF") {
            let variants = VideoSnifferEngine.parseHlsMasterPlaylist(playlistText: playlistText, parent: option)
            let chosen: DetectedMediaOption?
            if option.extractAudioAfterDownload {
                chosen = variants.first(where: { $0.mediaType == .audio }) ?? variants.last
            } else {
                chosen = variants.first(where: { $0.mediaType == .video }) ?? variants.first
            }
            if let c = chosen {
                mediaPlaylistUrl = c.mediaUrl
                pairedAudioHlsUrl = c.audioPairIsHls ? c.audioPairUrl : nil
                playlistText = try await fetchText(urlString: mediaPlaylistUrl, headers: option.headers)
            }
        }

        let hasSeparateAudio = !option.extractAudioAfterDownload && pairedAudioHlsUrl != nil
        let mainMaxPct = hasSeparateAudio ? 68 : 86

        let mainResult = try await downloadSingleHlsPlaylist(
            playlistUrl: mediaPlaylistUrl,
            playlistText: playlistText,
            headers: option.headers,
            workDir: workDir,
            filePrefix: "hls_main",
            startPct: 4,
            endPct: mainMaxPct,
            labelPrefix: option.extractAudioAfterDownload ? "Đang tải nhạc" : "Đang tải phân đoạn",
            taskId: taskId
        )

        if option.extractAudioAfterDownload {
            updateTask(taskId) {
                $0.status = .processing
                $0.progressPercent = 90
                $0.statusDetail = "Đang xuất tệp âm thanh M4A..."
            }
            let outM4a = workDir.appendingPathComponent("hls_audio.m4a")
            do {
                try await exportAudioOnlyM4A(sourceURL: mainResult.fileURL, outputURL: outM4a)
                return (outM4a, "m4a")
            } catch {
                // Nếu chính file HLS đã là fMP4 audio thuần -> lưu thẳng .m4a
                if mainResult.isFmp4 {
                    return (mainResult.fileURL, "m4a")
                }
                throw error
            }
        }

        if let audioHls = pairedAudioHlsUrl {
            let audioPlaylistText = try await fetchText(urlString: audioHls, headers: option.headers)
            let audioResult = try await downloadSingleHlsPlaylist(
                playlistUrl: audioHls,
                playlistText: audioPlaylistText,
                headers: option.headers,
                workDir: workDir,
                filePrefix: "hls_audio",
                startPct: 68,
                endPct: 88,
                labelPrefix: "Đang tải âm thanh",
                taskId: taskId
            )
            updateTask(taskId) {
                $0.status = .processing
                $0.progressPercent = 91
                $0.statusDetail = "Đang ghép Video + Âm thanh sang MP4..."
            }
            let mergedOut = workDir.appendingPathComponent("hls_merged.mp4")
            try await muxVideoAndAudio(videoURL: mainResult.fileURL, audioURL: audioResult.fileURL, outputURL: mergedOut)
            return (mergedOut, "mp4")
        }

        if mainResult.isFmp4 {
            return (mainResult.fileURL, "mp4")
        }

        updateTask(taskId) {
            $0.status = .processing
            $0.progressPercent = 90
            $0.statusDetail = "Đang đóng gói sang MP4..."
        }
        let remuxedMp4 = workDir.appendingPathComponent("hls_video.mp4")
        if (try? await exportVideoToMP4(sourceURL: mainResult.fileURL, outputURL: remuxedMp4)) != nil {
            return (remuxedMp4, "mp4")
        }
        return (mainResult.fileURL, "mp4")
    }

    private func downloadSingleHlsPlaylist(
        playlistUrl: String,
        playlistText: String,
        headers: [String: String],
        workDir: URL,
        filePrefix: String,
        startPct: Int,
        endPct: Int,
        labelPrefix: String,
        taskId: String
    ) async throws -> (fileURL: URL, isFmp4: Bool) {
        let lines = playlistText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var initMapUrl: String?
        var aesKeyData: Data?
        var aesIvData: Data?
        var segments: [String] = []

        for line in lines {
            if line.hasPrefix("#EXT-X-MAP:") {
                if let uri = VideoSnifferEngine.extractQuotedAttr("URI", from: line) {
                    initMapUrl = VideoSnifferEngine.resolveURL(base: playlistUrl, relative: uri)
                }
            } else if line.hasPrefix("#EXT-X-KEY:") && line.contains("METHOD=AES-128") {
                if let uri = VideoSnifferEngine.extractQuotedAttr("URI", from: line) {
                    let fullKey = VideoSnifferEngine.resolveURL(base: playlistUrl, relative: uri)
                    aesKeyData = try? await fetchData(urlString: fullKey, headers: headers)
                }
                if let range = line.range(of: "IV=0x") {
                    let hex = String(line[range.upperBound...]).prefix(32)
                    aesIvData = hexStringTo16Bytes(String(hex))
                }
            } else if !line.hasPrefix("#") {
                segments.append(VideoSnifferEngine.resolveURL(base: playlistUrl, relative: line))
            }
        }

        guard !segments.isEmpty else {
            throw NSError(domain: "PlayBg", code: -2, userInfo: [NSLocalizedDescriptionKey: "Luồng HLS không có phân đoạn hợp lệ"])
        }

        let isFmp4 = initMapUrl != nil || (segments.first?.lowercased().contains(".m4s") == true) || (segments.first?.lowercased().contains(".mp4") == true)
        let ext = isFmp4 ? "mp4" : "ts"
        let outFile = workDir.appendingPathComponent("\(filePrefix).\(ext)")
        FileManager.default.createFile(atPath: outFile.path, contents: nil)
        let handle = try FileHandle(forWritingTo: outFile)
        defer { try? handle.close() }

        var totalBytes: Int64 = 0
        if let mapUrl = initMapUrl {
            let initBytes = try await fetchData(urlString: mapUrl, headers: headers)
            handle.write(initBytes)
            totalBytes += Int64(initBytes.count)
        }

        let span = max(1, endPct - startPct)
        for (idx, segUrl) in segments.enumerated() {
            try Task.checkCancellation()
            var segData = try await fetchData(urlString: segUrl, headers: headers)
            if let key = aesKeyData, key.count == 16 {
                let iv = aesIvData ?? sequenceTo16Bytes(UInt64(idx))
                if let decrypted = decryptAES128CBC(data: segData, key: key, iv: iv) {
                    segData = decrypted
                }
            }
            handle.write(segData)
            totalBytes += Int64(segData.count)

            let pct = startPct + ((idx + 1) * span) / segments.count
            if idx == 0 || (idx + 1) % 3 == 0 || idx == segments.count - 1 {
                updateTask(taskId) {
                    $0.status = .downloading
                    $0.progressPercent = min(endPct, pct)
                    $0.downloadedBytes = totalBytes
                    $0.statusDetail = "\(labelPrefix) \(idx + 1)/\(segments.count) (\(BrowserURLHelper.formatFileSize(totalBytes)))"
                }
            }
        }

        return (outFile, isFmp4)
    }

    // MARK: - Low-level HTTP Streaming & Chunked Range Downloader

    private func downloadStream(
        urlString: String,
        headers: [String: String],
        expectedBytes: Int64,
        destination: URL,
        onProgress: @escaping @MainActor (Int64, Int64) -> Void
    ) async throws {
        guard let url = URL(string: urlString) else {
            throw NSError(domain: "PlayBg", code: -1, userInfo: [NSLocalizedDescriptionKey: "Đường dẫn tải xuống không hợp lệ"])
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 30
        applyHeaders(headers, to: &req)

        let (asyncBytes, response) = try await URLSession.shared.bytes(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw NSError(domain: "PlayBg", code: -1, userInfo: [NSLocalizedDescriptionKey: "Phản hồi mạng không hợp lệ"])
        }
        if http.statusCode == 403 {
            // Dự phòng tự động: tải trực tiếp qua phiên WKWebView (cùng TLS/Cookie/Origin/poToken của Safari!)
            try await downloadViaWebViewChunks(
                urlString: urlString,
                expectedBytes: expectedBytes,
                destination: destination,
                onProgress: onProgress
            )
            return
        }
        guard (200...299).contains(http.statusCode) else {
            throw NSError(domain: "PlayBg", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "Máy chủ từ chối tải xuống (HTTP \(http.statusCode))"])
        }
        if let mime = http.mimeType?.lowercased(), mime.hasPrefix("text/html") {
            throw NSError(domain: "PlayBg", code: -3, userInfo: [NSLocalizedDescriptionKey: "Liên kết trả về trang web thay vì tệp video"])
        }

        let total = http.expectedContentLength > 0 ? http.expectedContentLength : expectedBytes
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }

        var buffer = Data()
        buffer.reserveCapacity(65_536)
        var downloaded: Int64 = 0
        var lastEmit = Date.distantPast

        for try await byte in asyncBytes {
            try Task.checkCancellation()
            buffer.append(byte)
            if buffer.count >= 65_536 {
                handle.write(buffer)
                downloaded += Int64(buffer.count)
                buffer.removeAll(keepingCapacity: true)
                let now = Date()
                if now.timeIntervalSince(lastEmit) >= 0.25 {
                    lastEmit = now
                    onProgress(downloaded, total)
                }
            }
        }
        if !buffer.isEmpty {
            handle.write(buffer)
            downloaded += Int64(buffer.count)
        }
        guard downloaded > 0 else {
            throw NSError(domain: "PlayBg", code: -4, userInfo: [NSLocalizedDescriptionKey: "Tệp tải về rỗng (0 byte)"])
        }
        onProgress(downloaded, total > 0 ? total : downloaded)
    }

    private func downloadChunkedGoogleVideo(
        baseUrl: String,
        headers: [String: String],
        totalBytes: Int64,
        chunkSize: Int64,
        destination: URL,
        onProgress: @escaping @MainActor (Int64, Int64) -> Void
    ) async throws {
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }

        let sep = baseUrl.contains("?") ? "&" : "?"
        var offset: Int64 = 0
        while offset < totalBytes {
            try Task.checkCancellation()
            let end = min(offset + chunkSize - 1, totalBytes - 1)
            let chunkUrl = "\(baseUrl)\(sep)range=\(offset)-\(end)"
            let data = try await fetchData(urlString: chunkUrl, headers: headers)
            if data.isEmpty { break }
            handle.write(data)
            offset += Int64(data.count)
            onProgress(offset, totalBytes)
        }
    }

    private func fetchText(urlString: String, headers: [String: String]) async throws -> String {
        let data = try await fetchData(urlString: urlString, headers: headers)
        return String(data: data, encoding: .utf8) ?? ""
    }

    private func fetchData(urlString: String, headers: [String: String]) async throws -> Data {
        guard let url = URL(string: urlString) else {
            throw NSError(domain: "PlayBg", code: -1, userInfo: [NSLocalizedDescriptionKey: "URL không hợp lệ"])
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 25
        applyHeaders(headers, to: &req)
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            if http.statusCode == 403, let wvData = try? await fetchSingleChunkViaWebView(urlString: urlString, rangeHeader: nil)?.data, !wvData.isEmpty {
                return wvData
            }
            throw NSError(
                domain: "PlayBg",
                code: http.statusCode,
                userInfo: [NSLocalizedDescriptionKey: "Máy chủ từ chối tải xuống (HTTP \(http.statusCode))"]
            )
        }
        return data
    }

    private func downloadViaWebViewChunks(
        urlString: String,
        expectedBytes: Int64,
        destination: URL,
        onProgress: @escaping @MainActor (Int64, Int64) -> Void
    ) async throws {
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }

        let chunkSize: Int64 = 768 * 1024
        var offset: Int64 = 0
        var total = expectedBytes

        while true {
            try Task.checkCancellation()
            let end = (total > 0) ? min(offset + chunkSize - 1, total - 1) : (offset + chunkSize - 1)
            guard let res = try await fetchSingleChunkViaWebView(urlString: urlString, rangeHeader: "bytes=\(offset)-\(end)") else {
                throw NSError(domain: "PlayBg", code: 403, userInfo: [NSLocalizedDescriptionKey: "YouTube từ chối luồng tải (HTTP 403) — hãy bấm Phát video 2 giây rồi bấm Quét lại"])
            }
            if res.total > 0 { total = res.total }
            if res.data.isEmpty { break }
            handle.write(res.data)
            offset += Int64(res.data.count)
            onProgress(offset, total)
            if total > 0 && offset >= total { break }
            if Int64(res.data.count) < chunkSize { break }
        }
        guard offset > 0 else {
            throw NSError(domain: "PlayBg", code: 403, userInfo: [NSLocalizedDescriptionKey: "Không nhận được dữ liệu tải xuống (HTTP 403)"])
        }
    }

    private func fetchSingleChunkViaWebView(urlString: String, rangeHeader: String?) async throws -> (data: Data, total: Int64)? {
        guard let webView = PlaybackCoordinator.shared.webView else { return nil }
        let args: [String: Any] = [
            "u": urlString,
            "r": rangeHeader ?? ""
        ]
        let js = "return await (window.__playBgFetchBase64 ? window.__playBgFetchBase64(u, r || null) : { status: 0, b64: '', total: 0 });"
        let raw = try await webView.callAsyncJavaScript(js, arguments: args, in: nil, contentWorld: .page)
        guard let dict = raw as? [String: Any],
              let status = dict["status"] as? Int,
              (200...299).contains(status),
              let b64 = dict["b64"] as? String,
              let data = Data(base64Encoded: b64) else {
            return nil
        }
        let total = (dict["total"] as? Int64) ?? Int64((dict["total"] as? Int) ?? 0)
        return (data, total)
    }

    // MARK: - AVFoundation Muxing & Audio Extraction

    private func muxVideoAndAudio(videoURL: URL, audioURL: URL, outputURL: URL) async throws {
        let composition = AVMutableComposition()
        let vAsset = AVURLAsset(url: videoURL)
        let aAsset = AVURLAsset(url: audioURL)

        let vTracks = try await vAsset.loadTracks(withMediaType: .video)
        let aTracks = try await aAsset.loadTracks(withMediaType: .audio)
        let vDuration = try await vAsset.load(.duration)
        let aDuration = try await aAsset.load(.duration)

        guard let srcVideo = vTracks.first,
              let dstVideo = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw NSError(domain: "PlayBg", code: -10, userInfo: [NSLocalizedDescriptionKey: "Không đọc được rãnh hình ảnh để ghép MP4"])
        }
        try dstVideo.insertTimeRange(CMTimeRange(start: .zero, duration: vDuration), of: srcVideo, at: .zero)

        if let srcAudio = aTracks.first,
           let dstAudio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let audioDur = CMTimeMinimum(vDuration, aDuration)
            try dstAudio.insertTimeRange(CMTimeRange(start: .zero, duration: audioDur), of: srcAudio, at: .zero)
        }

        if FileManager.default.fileExists(atPath: outputURL.path) {
            try? FileManager.default.removeItem(at: outputURL)
        }

        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
            throw NSError(domain: "PlayBg", code: -11, userInfo: [NSLocalizedDescriptionKey: "Không khởi tạo được bộ ghép AVFoundation"])
        }
        exporter.outputURL = outputURL
        exporter.outputFileType = .mp4
        exporter.shouldOptimizeForNetworkUse = true
        await exporter.export()

        guard exporter.status == .completed else {
            throw exporter.error ?? NSError(domain: "PlayBg", code: -12, userInfo: [NSLocalizedDescriptionKey: "Ghép Video + Âm thanh thất bại"])
        }
    }

    private func exportAudioOnlyM4A(sourceURL: URL, outputURL: URL) async throws {
        let asset = AVURLAsset(url: sourceURL)
        let aTracks = try await asset.loadTracks(withMediaType: .audio)
        let duration = try await asset.load(.duration)
        guard let srcAudio = aTracks.first else {
            throw NSError(domain: "PlayBg", code: -13, userInfo: [NSLocalizedDescriptionKey: "Video này không có rãnh âm thanh"])
        }

        let comp = AVMutableComposition()
        guard let dstAudio = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw NSError(domain: "PlayBg", code: -14, userInfo: [NSLocalizedDescriptionKey: "Không tạo được rãnh âm thanh"])
        }
        try dstAudio.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: srcAudio, at: .zero)

        if FileManager.default.fileExists(atPath: outputURL.path) {
            try? FileManager.default.removeItem(at: outputURL)
        }

        guard let exporter = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetAppleM4A) else {
            throw NSError(domain: "PlayBg", code: -15, userInfo: [NSLocalizedDescriptionKey: "Không khởi tạo được bộ xuất M4A"])
        }
        exporter.outputURL = outputURL
        exporter.outputFileType = .m4a
        await exporter.export()

        guard exporter.status == .completed else {
            throw exporter.error ?? NSError(domain: "PlayBg", code: -16, userInfo: [NSLocalizedDescriptionKey: "Xuất âm thanh M4A thất bại"])
        }
    }

    private func exportVideoToMP4(sourceURL: URL, outputURL: URL) async throws {
        let asset = AVURLAsset(url: sourceURL)
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try? FileManager.default.removeItem(at: outputURL)
        }
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw NSError(domain: "PlayBg", code: -17, userInfo: [NSLocalizedDescriptionKey: "Không khởi tạo được bộ đóng gói MP4"])
        }
        exporter.outputURL = outputURL
        exporter.outputFileType = .mp4
        exporter.shouldOptimizeForNetworkUse = true
        await exporter.export()
        guard exporter.status == .completed else {
            throw exporter.error ?? NSError(domain: "PlayBg", code: -18, userInfo: [NSLocalizedDescriptionKey: "Đóng gói MP4 thất bại"])
        }
    }

    // MARK: - Helpers

    private func buildWebViewHeaders(for mediaUrl: String, referer: String) async -> [String: String] {
        var headers: [String: String] = ["User-Agent": defaultMobileUA]
        if !referer.isEmpty { headers["Referer"] = referer }

        let allCookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        if let targetHost = URL(string: mediaUrl)?.host?.lowercased() {
            let matching = allCookies.filter { cookie in
                let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
                return targetHost == domain || targetHost.hasSuffix("." + domain)
            }
            if !matching.isEmpty {
                headers["Cookie"] = matching.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
            }
        }
        return headers
    }

    private func applyHeaders(_ headers: [String: String], to request: inout URLRequest) {
        if headers["User-Agent"] == nil {
            request.setValue(defaultMobileUA, forHTTPHeaderField: "User-Agent")
        }
        for (k, v) in headers where !v.isEmpty {
            request.setValue(v, forHTTPHeaderField: k)
        }
    }

    private func attachPoTokenIfNeeded(_ urlString: String) -> String {
        guard !capturedPoToken.isEmpty,
              urlString.lowercased().contains("googlevideo.com/videoplayback"),
              !urlString.contains("pot=") else {
            return urlString
        }
        let encoded = capturedPoToken.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? capturedPoToken
        let sep = urlString.contains("?") ? "&" : "?"
        return "\(urlString)\(sep)pot=\(encoded)"
    }

    private func extractClen(from urlString: String) -> Int64? {
        guard let url = URL(string: urlString),
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let val = comps.queryItems?.first(where: { $0.name == "clen" })?.value else {
            return nil
        }
        return Int64(val)
    }

    private func sanitizeFileName(_ raw: String) -> String {
        let invalid = CharacterSet(charactersIn: "\\/:*?\"<>|\n\r\t")
        let cleaned = raw.components(separatedBy: invalid).joined(separator: " ")
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = String(cleaned.prefix(64))
        return prefix.isEmpty ? "PlayBg_\(Int(Date().timeIntervalSince1970))" : prefix
    }

    private func uniqueOfflineDestination(fileName: String) -> URL {
        let dir = PlaybackCoordinator.shared.offlineDirectoryURL
        var candidate = dir.appendingPathComponent(fileName)
        if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        let base = candidate.deletingPathExtension().lastPathComponent
        let ext = candidate.pathExtension
        var index = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            let name = ext.isEmpty ? "\(base) (\(index))" : "\(base) (\(index)).\(ext)"
            candidate = dir.appendingPathComponent(name)
            index += 1
        }
        return candidate
    }

    private func updateTask(_ id: String, mutate: (inout DownloadTaskState) -> Void) {
        guard let idx = tasks.firstIndex(where: { $0.id == id }) else { return }
        mutate(&tasks[idx])
    }

    private func decryptAES128CBC(data: Data, key: Data, iv: Data) -> Data? {
        var outLength = 0
        let outCapacity = data.count + kCCBlockSizeAES128
        var outData = Data(count: outCapacity)
        let status = outData.withUnsafeMutableBytes { outPtr in
            data.withUnsafeBytes { dataPtr in
                key.withUnsafeBytes { keyPtr in
                    iv.withUnsafeBytes { ivPtr in
                        CCCrypt(
                            CCOperation(kCCDecrypt),
                            CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionPKCS7Padding),
                            keyPtr.baseAddress,
                            kCCKeySizeAES128,
                            ivPtr.baseAddress,
                            dataPtr.baseAddress,
                            data.count,
                            outPtr.baseAddress,
                            outCapacity,
                            &outLength
                        )
                    }
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        outData.count = outLength
        return outData
    }

    private func hexStringTo16Bytes(_ hex: String) -> Data {
        let padded = String(repeating: "0", count: max(0, 32 - hex.count)) + hex
        var data = Data(capacity: 16)
        var idx = padded.startIndex
        for _ in 0..<16 {
            let next = padded.index(idx, offsetBy: 2)
            let byte = UInt8(padded[idx..<next], radix: 16) ?? 0
            data.append(byte)
            idx = next
        }
        return data
    }

    private func sequenceTo16Bytes(_ seq: UInt64) -> Data {
        var bytes = [UInt8](repeating: 0, count: 16)
        var bigEndian = seq.bigEndian
        withUnsafeBytes(of: &bigEndian) { src in
            for i in 0..<8 { bytes[8 + i] = src[i] }
        }
        return Data(bytes)
    }
}
