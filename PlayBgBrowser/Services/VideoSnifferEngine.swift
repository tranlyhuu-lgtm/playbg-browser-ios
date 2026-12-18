import Foundation

/// Bộ tự phát hiện video & phân tích chất lượng cho iOS WKWebView:
/// 1. Script JS bắt trực tiếp thẻ <video>/<audio> (trên iPhone, YouTube phát trực tiếp HLS .m3u8 hoặc MP4 có sẵn poToken ngay trong thẻ <video>!),
///    hook fetch/XHR cho .m3u8/.mp4/.mp3 và ytInitialPlayerResponse.
/// 2. Bộ phân tích HLS Master Playlist (#EXT-X-STREAM-INF + #EXT-X-MEDIA:TYPE=AUDIO) ra các mức 1080p/720p/480p/360p & Âm thanh M4A.
/// 3. Bộ phân tích YouTube Innertube & streamingData JSON.
enum VideoSnifferEngine {

    private static let videoExtensions = [".mp4", ".m4v", ".mov", ".webm", ".mkv"]
    private static let audioExtensions = [".mp3", ".m4a", ".aac", ".wav", ".ogg", ".opus"]
    private static let ignoredExtensions = [
        ".js", ".css", ".png", ".jpg", ".jpeg", ".gif", ".webp", ".svg", ".ico",
        ".woff", ".woff2", ".ttf", ".html", ".htm", ".json", ".xml", ".vtt", ".srt",
        ".ts", ".m4s", ".cmfv", ".cmfa"
    ]

    static let snifferScript: String = """
    (function() {
      if (window.__playBgIOSSnifferV2) return;
      window.__playBgIOSSnifferV2 = true;

      var hostLow = (location.hostname || '').toLowerCase();
      var isYT = hostLow.indexOf('youtube.com') !== -1 || hostLow.indexOf('youtu.be') !== -1;

      // QUAN TRỌNG CHO iOS 17/18+:
      // Trên YouTube mobile, tắt ManagedMediaSource/MediaSource để trình phát YouTube
      // tự chuyển sang luồng gốc Apple HLS (.m3u8) hoặc MP4 trực tiếp có sẵn BotGuard poToken
      // ngay trên thẻ <video src="https://..."> -> tải trọn vẹn 100% không bị lỗi 403 sau 60s!
      if (isYT) {
        try {
          Object.defineProperty(window, 'ManagedMediaSource', {
            get: function() { return undefined; },
            set: function() {},
            configurable: true
          });
        } catch (e) {}
        try {
          Object.defineProperty(window, 'MediaSource', {
            get: function() { return undefined; },
            set: function() {},
            configurable: true
          });
        } catch (e) {}
        try {
          Object.defineProperty(window, 'WebKitMediaSource', {
            get: function() { return undefined; },
            set: function() {},
            configurable: true
          });
        } catch (e) {}
      }

      var reportedDirect = {};
      var reportedUrls = {};
      var lastYtKey = '';

      function post(payload) {
        try {
          if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.playBgSniffer) {
            window.webkit.messageHandlers.playBgSniffer.postMessage(payload);
          }
        } catch (e) {}
      }

      function cleanTitle() {
        return (document.title || '').replace(/\\s*-\\s*YouTube\\s*$/i, '').trim();
      }

      function reportDirect(url, isAudio, width, height) {
        if (!url || typeof url !== 'string') return;
        if (url.indexOf('http://') !== 0 && url.indexOf('https://') !== 0) return;
        if (url.indexOf('blob:') === 0) return;
        var key = url + '|' + (height || 0);
        if (reportedDirect[key]) return;
        reportedDirect[key] = true;
        post({
          type: 'directElement',
          url: url,
          isAudio: !!isAudio,
          title: cleanTitle(),
          pageUrl: location.href,
          width: width || 0,
          height: height || 0
        });
      }

      function reportMediaUrl(url) {
        if (!url || typeof url !== 'string') return;
        if (url.indexOf('http://') !== 0 && url.indexOf('https://') !== 0) return;
        if (url.indexOf('blob:') === 0) return;
        if (reportedUrls[url]) return;
        reportedUrls[url] = true;
        post({
          type: 'mediaUrl',
          url: url,
          title: cleanTitle(),
          pageUrl: location.href
        });
      }

      function reportTokens(pot, vd) {
        if (!pot && !vd) return;
        post({ type: 'ytTokens', poToken: pot || '', visitorData: vd || '' });
      }

      // Hook thuộc tính video.src / setAttribute('src', ...) để bắt ngay khoảnh khắc YouTube gán URL thật
      try {
        var srcDesc = Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, 'src');
        if (srcDesc && typeof srcDesc.set === 'function') {
          Object.defineProperty(HTMLMediaElement.prototype, 'src', {
            configurable: true,
            get: function() { return srcDesc.get.call(this); },
            set: function(val) {
              if (typeof val === 'string' && val.indexOf('http') === 0) {
                var isAud = (this.tagName || '').toLowerCase() === 'audio';
                reportDirect(val, isAud, this.videoWidth || 0, this.videoHeight || 0);
              }
              return srcDesc.set.call(this, val);
            }
          });
        }
      } catch (e) {}

      // Hàm tải dữ liệu trực tiếp bên trong phiên WKWebView (giữ nguyên 100% TLS/Cookie/Origin/poToken)
      // dùng làm dự phòng tự động khi URLSession gặp HTTP 403!
      window.__playBgFetchBase64 = async function(url, rangeHeader) {
        var opts = { credentials: 'include' };
        if (rangeHeader) {
          opts.headers = { 'Range': rangeHeader };
        }
        var resp = await fetch(url, opts);
        if (!resp.ok) {
          return { status: resp.status, b64: '', total: 0 };
        }
        var buf = await resp.arrayBuffer();
        var bytes = new Uint8Array(buf);
        var chunks = [];
        var step = 8192;
        for (var i = 0; i < bytes.length; i += step) {
          chunks.push(String.fromCharCode.apply(null, bytes.subarray(i, i + step)));
        }
        var cr = resp.headers.get('content-range') || '';
        var total = 0;
        var m = cr.match(/\\/(\\d+)/);
        if (m && m[1]) {
          total = parseInt(m[1], 10) || 0;
        } else {
          var cl = resp.headers.get('content-length');
          if (cl) total = parseInt(cl, 10) || 0;
        }
        return { status: resp.status, b64: btoa(chunks.join('')), total: total };
      };

      function reportYouTubePlayer(obj) {
        if (!obj || typeof obj !== 'object' || !obj.streamingData) return;
        try {
          var vid = (obj.videoDetails && obj.videoDetails.videoId) || location.href;
          var fLen = (obj.streamingData.formats && obj.streamingData.formats.length) || 0;
          var aLen = (obj.streamingData.adaptiveFormats && obj.streamingData.adaptiveFormats.length) || 0;
          var hls = obj.streamingData.hlsManifestUrl ? 1 : 0;
          var key = vid + '_' + fLen + '_' + aLen + '_' + hls;
          if (key === lastYtKey) return;
          lastYtKey = key;
          var slim = {
            videoDetails: obj.videoDetails || {},
            streamingData: obj.streamingData
          };
          post({
            type: 'ytPlayerJson',
            json: JSON.stringify(slim),
            title: cleanTitle(),
            pageUrl: location.href
          });
        } catch (e) {}
      }

      function scanDom() {
        try {
          var videos = document.querySelectorAll('video');
          for (var i = 0; i < videos.length; i++) {
            var v = videos[i];
            var src = v.currentSrc || v.src || v.getAttribute('src');
            if (src) reportDirect(src, false, v.videoWidth || 0, v.videoHeight || 0);
            var sources = v.querySelectorAll('source');
            for (var j = 0; j < sources.length; j++) {
              var s = sources[j].src || sources[j].getAttribute('src');
              if (s) reportDirect(s, false, v.videoWidth || 0, v.videoHeight || 0);
            }
          }
          var audios = document.querySelectorAll('audio');
          for (var k = 0; k < audios.length; k++) {
            var a = audios[k];
            var asrc = a.currentSrc || a.src || a.getAttribute('src');
            if (asrc) reportDirect(asrc, true, 0, 0);
            var asources = a.querySelectorAll('source');
            for (var m = 0; m < asources.length; m++) {
              var asu = asources[m].src || asources[m].getAttribute('src');
              if (asu) reportDirect(asu, true, 0, 0);
            }
          }
          if (window.ytInitialPlayerResponse) {
            reportYouTubePlayer(window.ytInitialPlayerResponse);
          }
          if (window.ytcfg) {
            var vd = (typeof window.ytcfg.get === 'function')
              ? (window.ytcfg.get('VISITOR_DATA') || '')
              : ((window.ytcfg.data_ && window.ytcfg.data_.VISITOR_DATA) || '');
            if (vd) reportTokens('', vd);
          }
        } catch (e) {}
      }

      // Hook fetch
      try {
        var origFetch = window.fetch;
        if (typeof origFetch === 'function') {
          window.fetch = function(input, init) {
            var reqUrl = (typeof input === 'string') ? input : (input && input.url ? input.url : '');
            if (reqUrl) {
              var low = reqUrl.toLowerCase();
              if (low.indexOf('googlevideo.com/videoplayback') !== -1) {
                var pm = reqUrl.match(/[?&]pot=([^&]+)/);
                if (pm && pm[1]) reportTokens(decodeURIComponent(pm[1]), '');
              }
              if (low.indexOf('.m3u8') !== -1 || low.indexOf('manifest.googlevideo.com') !== -1 || low.indexOf('.mp4') !== -1 || low.indexOf('.mp3') !== -1) {
                reportMediaUrl(reqUrl);
              }
              if (low.indexOf('/youtubei/v1/player') !== -1 && init && typeof init.body === 'string') {
                try {
                  var b = JSON.parse(init.body);
                  var pot = (b.serviceIntegrityDimensions && b.serviceIntegrityDimensions.poToken) || '';
                  var vd = (b.context && b.context.client && b.context.client.visitorData) || '';
                  reportTokens(pot, vd);
                } catch (e) {}
              }
            }
            var promise = origFetch.apply(this, arguments);
            if (reqUrl && reqUrl.indexOf('/youtubei/v1/player') !== -1) {
              promise.then(function(resp) {
                try {
                  resp.clone().text().then(function(txt) {
                    try { reportYouTubePlayer(JSON.parse(txt)); } catch (e) {}
                  }).catch(function(){});
                } catch (e) {}
              }).catch(function(){});
            }
            return promise;
          };
        }
      } catch (e) {}

      // Hook XHR
      try {
        var origOpen = XMLHttpRequest.prototype.open;
        XMLHttpRequest.prototype.open = function(method, url) {
          if (typeof url === 'string') {
            var full = url;
            try { full = new URL(url, location.href).href; } catch (e) {}
            var low = full.toLowerCase();
            if (low.indexOf('.m3u8') !== -1 || low.indexOf('manifest.googlevideo.com') !== -1 || low.indexOf('.mp4') !== -1 || low.indexOf('.mp3') !== -1) {
              reportMediaUrl(full);
            }
          }
          return origOpen.apply(this, arguments);
        };
      } catch (e) {}

      window.__playBgScanMediaNow = function() {
        reportedDirect = {};
        reportedUrls = {};
        lastYtKey = '';
        scanDom();
      };

      document.addEventListener('play', scanDom, true);
      document.addEventListener('playing', scanDom, true);
      document.addEventListener('loadedmetadata', scanDom, true);
      document.addEventListener('loadeddata', scanDom, true);
      window.addEventListener('yt-navigate-finish', function() {
        setTimeout(window.__playBgScanMediaNow, 450);
      });

      setInterval(scanDom, 1500);
      document.addEventListener('DOMContentLoaded', scanDom);
      scanDom();
    })();
    """

    static func extractYouTubeVideoId(from urlString: String) -> String? {
        guard let url = URL(string: urlString),
              let host = url.host?.lowercased(),
              host.contains("youtube.com") || host.contains("youtu.be") else {
            return nil
        }

        if host.contains("youtu.be") {
            let candidate = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).components(separatedBy: "/").first ?? ""
            return isValidVideoId(candidate) ? candidate : nil
        }

        let path = url.path
        if path == "/watch" || path.hasPrefix("/watch"),
           let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let v = comps.queryItems?.first(where: { $0.name == "v" })?.value,
           isValidVideoId(v) {
            return v
        }

        for prefix in ["/shorts/", "/embed/"] where path.hasPrefix(prefix) {
            let rest = String(path.dropFirst(prefix.count))
            let id = rest.components(separatedBy: "/").first ?? ""
            if isValidVideoId(id) { return id }
        }
        return nil
    }

    private static func isValidVideoId(_ id: String) -> Bool {
        guard id.count == 11 else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
        return id.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    static func formatHeightBadge(_ height: Int) -> String {
        switch height {
        case 2160...: return "4K (\(height)p)"
        case 1440...: return "2K (\(height)p)"
        case 1080...: return "1080p Full HD"
        case 720...: return "720p HD"
        default: return "\(height)p"
        }
    }

    static func normalizeStandardHeight(_ raw: Int) -> Int {
        switch raw {
        case 2000...: return 2160
        case 1300...: return 1440
        case 980...: return 1080
        case 680...: return 720
        case 440...: return 480
        case 320...: return 360
        case 210...: return 240
        default: return raw
        }
    }

    static func inferHeight(from lowerUrl: String) -> Int {
        for h in [2160, 1440, 1080, 720, 480, 360, 240] {
            if lowerUrl.contains("\(h)p") { return h }
        }
        return 0
    }

    static func isAdURL(_ lowerUrl: String) -> Bool {
        let adTokens = ["doubleclick.net", "googlesyndication.com", "googleadservices.com", "youtube.com/pagead/", "taboola.com", "outbrain.com", "popads.net"]
        return adTokens.contains { lowerUrl.contains($0) }
    }

    static func buildDirectElementOptions(
        mediaUrl: String,
        isAudio: Bool,
        title: String,
        pageUrl: String,
        videoHeight: Int,
        headers: [String: String]
    ) -> [DetectedMediaOption] {
        let lower = mediaUrl.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://"), !isAdURL(lower) else {
            return []
        }

        // Nếu là HLS (gồm cả manifest.googlevideo.com HLS trực tiếp trên iPhone Safari!)
        if lower.contains(".m3u8") || lower.contains("manifest.googlevideo.com/api/manifest/hls") {
            return buildHlsSeedOptions(url: mediaUrl, title: title, pageUrl: pageUrl, headers: headers, isLive: true)
        }

        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Video tải xuống" : title
        let hash = abs(mediaUrl.hashValue)

        if isAudio {
            let ext = audioExtensions.first { lower.contains($0) }?.replacingOccurrences(of: ".", with: "") ?? "m4a"
            return [
                DetectedMediaOption(
                    id: "dom_aud_\(hash)",
                    title: cleanTitle,
                    sourcePageUrl: pageUrl,
                    mediaUrl: mediaUrl,
                    mediaType: .audio,
                    streamKind: .directAudio,
                    qualityLabel: "Âm thanh trực tiếp • \(ext.uppercased())",
                    bitrateKbps: 192,
                    fileExtension: ext,
                    headers: headers,
                    isLiveCaptured: true,
                    sourceTag: "Trình duyệt"
                )
            ]
        }

        let h = videoHeight >= 140 ? normalizeStandardHeight(videoHeight) : inferHeight(from: lower)
        let ext = videoExtensions.first { lower.contains($0) }?.replacingOccurrences(of: ".", with: "") ?? "mp4"
        let badge = h > 0 ? "\(formatHeightBadge(h)) • \(ext.uppercased())" : "Chất lượng gốc • \(ext.uppercased())"

        return [
            DetectedMediaOption(
                id: "dom_vid_\(hash)",
                title: cleanTitle,
                sourcePageUrl: pageUrl,
                mediaUrl: mediaUrl,
                mediaType: .video,
                streamKind: .directVideo,
                qualityLabel: badge,
                height: h > 0 ? h : 720,
                fileExtension: ext,
                headers: headers,
                isLiveCaptured: true,
                sourceTag: "Trình duyệt"
            ),
            DetectedMediaOption(
                id: "dom_ext_aud_\(hash)",
                title: cleanTitle,
                sourcePageUrl: pageUrl,
                mediaUrl: mediaUrl,
                mediaType: .audio,
                streamKind: .directVideo,
                qualityLabel: "Nhạc thuần • Tách từ Video (M4A)",
                bitrateKbps: 192,
                fileExtension: "m4a",
                headers: headers,
                extractAudioAfterDownload: true,
                isLiveCaptured: true,
                sourceTag: "Tách âm thanh"
            )
        ]
    }

    static func detectMediaFromUrl(
        urlString: String,
        title: String,
        pageUrl: String,
        headers: [String: String]
    ) -> [DetectedMediaOption] {
        let lower = urlString.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://"), !isAdURL(lower) else {
            return []
        }

        let path = URL(string: lower)?.path ?? lower.components(separatedBy: "?").first ?? lower
        if ignoredExtensions.contains(where: { path.hasSuffix($0) }) { return [] }

        if path.hasSuffix(".m3u8") || lower.contains(".m3u8?") || lower.contains("manifest.googlevideo.com/api/manifest/hls") {
            return buildHlsSeedOptions(url: urlString, title: title, pageUrl: pageUrl, headers: headers, isLive: true)
        }

        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Video tải xuống" : title
        let hash = abs(urlString.hashValue)

        if let vidExt = videoExtensions.first(where: { path.hasSuffix($0) || lower.contains("\($0)?") }) {
            let ext = String(vidExt.dropFirst())
            let h = inferHeight(from: lower)
            let label = h > 0 ? "\(formatHeightBadge(h)) • \(ext.uppercased())" : "Chất lượng gốc • \(ext.uppercased())"
            return [
                DetectedMediaOption(
                    id: "url_vid_\(hash)",
                    title: cleanTitle,
                    sourcePageUrl: pageUrl,
                    mediaUrl: urlString,
                    mediaType: .video,
                    streamKind: .directVideo,
                    qualityLabel: label,
                    height: h > 0 ? h : 720,
                    fileExtension: ext,
                    headers: headers,
                    isLiveCaptured: true,
                    sourceTag: "Trực tiếp"
                ),
                DetectedMediaOption(
                    id: "url_vid_aud_\(hash)",
                    title: cleanTitle,
                    sourcePageUrl: pageUrl,
                    mediaUrl: urlString,
                    mediaType: .audio,
                    streamKind: .directVideo,
                    qualityLabel: "Nhạc thuần • Tách từ Video (M4A)",
                    bitrateKbps: 192,
                    fileExtension: "m4a",
                    headers: headers,
                    extractAudioAfterDownload: true,
                    isLiveCaptured: true,
                    sourceTag: "Tách âm thanh"
                )
            ]
        }

        if let audExt = audioExtensions.first(where: { path.hasSuffix($0) || lower.contains("\($0)?") }) {
            let ext = String(audExt.dropFirst())
            return [
                DetectedMediaOption(
                    id: "url_aud_\(hash)",
                    title: cleanTitle,
                    sourcePageUrl: pageUrl,
                    mediaUrl: urlString,
                    mediaType: .audio,
                    streamKind: .directAudio,
                    qualityLabel: "Âm thanh gốc • \(ext.uppercased())",
                    bitrateKbps: 192,
                    fileExtension: ext,
                    headers: headers,
                    isLiveCaptured: true,
                    sourceTag: "Trực tiếp"
                )
            ]
        }

        return []
    }

    private static func buildHlsSeedOptions(
        url: String,
        title: String,
        pageUrl: String,
        headers: [String: String],
        isLive: Bool
    ) -> [DetectedMediaOption] {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Video HLS" : title
        let hash = abs(url.hashValue)
        return [
            DetectedMediaOption(
                id: "hls_master_v_\(hash)",
                title: cleanTitle,
                sourcePageUrl: pageUrl,
                mediaUrl: url,
                mediaType: .video,
                streamKind: .hlsMaster,
                qualityLabel: "Video HLS • MP4",
                height: 720,
                fileExtension: "mp4",
                headers: headers,
                isLiveCaptured: isLive,
                sourceTag: isLive ? "Trình duyệt HLS" : "HLS"
            ),
            DetectedMediaOption(
                id: "hls_master_a_\(hash)",
                title: cleanTitle,
                sourcePageUrl: pageUrl,
                mediaUrl: url,
                mediaType: .audio,
                streamKind: .hlsMaster,
                qualityLabel: "Nhạc thuần • M4A (HLS)",
                bitrateKbps: 128,
                fileExtension: "m4a",
                headers: headers,
                extractAudioAfterDownload: true,
                isLiveCaptured: isLive,
                sourceTag: isLive ? "Trình duyệt HLS" : "HLS"
            )
        ]
    }

    /// Phân tích HLS Master Playlist (#EXT-X-STREAM-INF + #EXT-X-MEDIA:TYPE=AUDIO)
    /// thành danh sách chất lượng 1080p/720p/480p/360p + luồng âm thanh M4A riêng (như trên YouTube iOS!).
    static func parseHlsMasterPlaylist(
        playlistText: String,
        parent: DetectedMediaOption
    ) -> [DetectedMediaOption] {
        guard playlistText.contains("#EXT-X-STREAM-INF") else { return [] }
        let lines = playlistText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        // 1. Thu thập các luồng âm thanh rời (#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="...",URI="...")
        var audioGroups: [String: String] = [:]
        var firstAudioUri: String?
        for line in lines where line.hasPrefix("#EXT-X-MEDIA:") && line.contains("TYPE=AUDIO") {
            let groupId = extractQuotedAttr("GROUP-ID", from: line) ?? "default"
            if let uri = extractQuotedAttr("URI", from: line) {
                let resolved = resolveURL(base: parent.mediaUrl, relative: uri)
                audioGroups[groupId] = resolved
                if firstAudioUri == nil { firstAudioUri = resolved }
            }
        }

        // 2. Thu thập các biến thể độ phân giải video
        var variants: [DetectedMediaOption] = []
        var seenHeights: Set<Int> = []

        for idx in 0..<lines.count {
            let line = lines[idx]
            guard line.hasPrefix("#EXT-X-STREAM-INF:") else { continue }
            guard let nextUrlLine = lines.dropFirst(idx + 1).first(where: { !$0.hasPrefix("#") }) else { continue }

            let bandwidth = extractIntAttr("BANDWIDTH", from: line) ?? 0
            let height = extractResolutionHeight(from: line) ?? 0
            let audioGroupId = extractQuotedAttr("AUDIO", from: line)
            let pairedAudioUrl = audioGroupId.flatMap { audioGroups[$0] } ?? firstAudioUri

            let key = height > 0 ? height : bandwidth
            guard seenHeights.insert(key).inserted else { continue }

            let resolvedUrl = resolveURL(base: parent.mediaUrl, relative: nextUrlLine)
            let kbps = max(0, bandwidth / 1000)
            let label: String
            if height > 0 {
                label = "\(formatHeightBadge(height)) • MP4"
            } else if kbps > 0 {
                label = "\(kbps) kbps • MP4"
            } else {
                label = "Video HLS • MP4"
            }

            variants.append(
                DetectedMediaOption(
                    id: "hls_var_\(abs(resolvedUrl.hashValue))",
                    title: parent.title,
                    sourcePageUrl: parent.sourcePageUrl,
                    mediaUrl: resolvedUrl,
                    mediaType: .video,
                    streamKind: .hlsMedia,
                    qualityLabel: label,
                    height: height,
                    bitrateKbps: kbps,
                    fileExtension: "mp4",
                    audioPairUrl: pairedAudioUrl,
                    audioPairIsHls: pairedAudioUrl != nil,
                    headers: parent.headers,
                    extractAudioAfterDownload: false,
                    isLiveCaptured: parent.isLiveCaptured,
                    sourceTag: parent.isLiveCaptured ? "Trình duyệt HLS" : "HLS"
                )
            )
        }

        guard !variants.isEmpty else { return [] }

        // 3. Thêm tùy chọn Nhạc thuần (M4A): nếu có audio HLS riêng -> tải trực tiếp siêu nhanh!
        if let audioUrl = firstAudioUri {
            variants.append(
                DetectedMediaOption(
                    id: "hls_aud_direct_\(abs(audioUrl.hashValue))",
                    title: parent.title,
                    sourcePageUrl: parent.sourcePageUrl,
                    mediaUrl: audioUrl,
                    mediaType: .audio,
                    streamKind: .hlsMedia,
                    qualityLabel: "Âm thanh cao • M4A",
                    bitrateKbps: 128,
                    fileExtension: "m4a",
                    headers: parent.headers,
                    extractAudioAfterDownload: true,
                    isLiveCaptured: parent.isLiveCaptured,
                    sourceTag: parent.isLiveCaptured ? "Trình duyệt HLS" : "HLS"
                )
            )
        } else if let lightest = variants.min(by: { ($0.bitrateKbps == 0 ? Int.max : $0.bitrateKbps) < ($1.bitrateKbps == 0 ? Int.max : $1.bitrateKbps) }) {
            variants.append(
                DetectedMediaOption(
                    id: "hls_aud_ext_\(abs(lightest.mediaUrl.hashValue))",
                    title: parent.title,
                    sourcePageUrl: parent.sourcePageUrl,
                    mediaUrl: lightest.mediaUrl,
                    mediaType: .audio,
                    streamKind: .hlsMedia,
                    qualityLabel: "Nhạc thuần • Tách từ Video (M4A)",
                    bitrateKbps: 128,
                    fileExtension: "m4a",
                    headers: parent.headers,
                    extractAudioAfterDownload: true,
                    isLiveCaptured: parent.isLiveCaptured,
                    sourceTag: "Tách âm thanh"
                )
            )
        }

        return variants.sorted { $0.sortScore > $1.sortScore }
    }

    static func resolveURL(base: String, relative: String) -> String {
        if relative.lowercased().hasPrefix("http://") || relative.lowercased().hasPrefix("https://") {
            return relative
        }
        guard let baseURL = URL(string: base),
              let resolved = URL(string: relative, relativeTo: baseURL)?.absoluteURL else {
            return relative
        }
        return resolved.absoluteString
    }

    /// Phân tích JSON YouTube (`ytInitialPlayerResponse` hoặc `/youtubei/v1/player`)
    static func parseYouTubePlayerJSON(
        _ jsonString: String,
        pageUrl: String,
        fallbackTitle: String,
        headers: [String: String],
        isLive: Bool
    ) -> [DetectedMediaOption] {
        guard let data = jsonString.data(using: .utf8),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let streamingData = root["streamingData"] as? [String: Any] else {
            return []
        }

        let details = root["videoDetails"] as? [String: Any]
        let rawTitle = (details?["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = rawTitle.isEmpty ? (fallbackTitle.isEmpty ? "YouTube Video" : fallbackTitle) : rawTitle
        let durationSec = Double((details?["lengthSeconds"] as? String) ?? "") ?? 0

        var results: [DetectedMediaOption] = []

        // Ưu tiên 1: HLS Manifest URL (trên iPhone/iOS YouTube HLS tương thích 100% AVFoundation!)
        if let hlsUrl = streamingData["hlsManifestUrl"] as? String, hlsUrl.hasPrefix("http") {
            results.append(contentsOf: buildHlsSeedOptions(
                url: hlsUrl,
                title: title,
                pageUrl: pageUrl,
                headers: headers,
                isLive: isLive
            ))
        }

        let muxed = (streamingData["formats"] as? [[String: Any]] ?? []).compactMap(parseYtFormat)
        let adaptive = (streamingData["adaptiveFormats"] as? [[String: Any]] ?? []).compactMap(parseYtFormat)

        let mp4Audios = adaptive
            .filter { $0.mimeType.lowercased().hasPrefix("audio/mp4") }
            .sorted { $0.bitrate > $1.bitrate }
        let bestMp4Audio = mp4Audios.first

        // Audio options (M4A)
        var addedAudioBuckets: Set<Int> = []
        for aud in mp4Audios {
            let kbps = max(32, aud.bitrate / 1000)
            let bucket = kbps >= 120 ? 128 : (kbps >= 80 ? 96 : 48)
            guard addedAudioBuckets.insert(bucket).inserted else { continue }
            let est = aud.contentLength > 0 ? aud.contentLength : Int64(Double(aud.bitrate) * durationSec / 8.0)
            let label = kbps >= 120 ? "Âm thanh cao • M4A" : (kbps >= 80 ? "Âm thanh chuẩn • M4A" : "Âm thanh nhẹ • M4A")
            results.append(
                DetectedMediaOption(
                    id: "yt_aud_\(aud.itag)_\(kbps)",
                    title: title,
                    sourcePageUrl: pageUrl,
                    mediaUrl: aud.url,
                    mediaType: .audio,
                    streamKind: .directAudio,
                    qualityLabel: label,
                    bitrateKbps: kbps,
                    fileExtension: "m4a",
                    estimatedSizeBytes: est,
                    headers: headers,
                    isLiveCaptured: isLive,
                    itag: aud.itag,
                    sourceTag: isLive ? "Trình duyệt" : "YouTube"
                )
            )
        }

        // Muxed MP4
        var seenHeights: Set<Int> = []
        for fmt in muxed.sorted(by: { $0.height > $1.height }) where fmt.height > 0 {
            seenHeights.insert(fmt.height)
            let est = fmt.contentLength > 0 ? fmt.contentLength : Int64(Double(fmt.bitrate) * durationSec / 8.0)
            results.append(
                DetectedMediaOption(
                    id: "yt_mux_\(fmt.itag)_\(fmt.height)p",
                    title: title,
                    sourcePageUrl: pageUrl,
                    mediaUrl: fmt.url,
                    mediaType: .video,
                    streamKind: .directVideo,
                    qualityLabel: "\(formatHeightBadge(fmt.height)) • MP4",
                    height: fmt.height,
                    bitrateKbps: fmt.bitrate / 1000,
                    fileExtension: "mp4",
                    estimatedSizeBytes: est,
                    headers: headers,
                    isLiveCaptured: isLive,
                    itag: fmt.itag,
                    sourceTag: "Sẵn tiếng"
                )
            )
        }

        // Adaptive H.264 MP4 + M4A audio pair
        if let bestAud = bestMp4Audio {
            let mp4Videos = adaptive
                .filter {
                    let m = $0.mimeType.lowercased()
                    return m.hasPrefix("video/mp4") && !m.contains("av01")
                }
                .sorted { $0.height != $1.height ? $0.height > $1.height : $0.bitrate > $1.bitrate }

            for vid in mp4Videos where vid.height >= 240 && vid.height <= 2160 {
                guard seenHeights.insert(vid.height).inserted else { continue }
                let vEst = vid.contentLength > 0 ? vid.contentLength : Int64(Double(vid.bitrate) * durationSec / 8.0)
                let aEst = bestAud.contentLength > 0 ? bestAud.contentLength : Int64(Double(bestAud.bitrate) * durationSec / 8.0)
                results.append(
                    DetectedMediaOption(
                        id: "yt_adap_\(vid.itag)_\(vid.height)p",
                        title: title,
                        sourcePageUrl: pageUrl,
                        mediaUrl: vid.url,
                        mediaType: .video,
                        streamKind: .adaptiveVideoAudioPair,
                        qualityLabel: "\(formatHeightBadge(vid.height)) • MP4",
                        height: vid.height,
                        bitrateKbps: vid.bitrate / 1000,
                        fileExtension: "mp4",
                        estimatedSizeBytes: vEst + aEst,
                        audioPairUrl: bestAud.url,
                        audioPairIsHls: false,
                        headers: headers,
                        isLiveCaptured: isLive,
                        itag: vid.itag,
                        sourceTag: "HD ghép tiếng"
                    )
                )
            }
        }

        return results.sorted { $0.sortScore > $1.sortScore }
    }

    private struct ParsedYtFormat {
        let itag: Int
        let url: String
        let mimeType: String
        let height: Int
        let bitrate: Int
        let contentLength: Int64
    }

    private static func parseYtFormat(_ dict: [String: Any]) -> ParsedYtFormat? {
        guard let url = dict["url"] as? String, !url.isEmpty else { return nil }
        let itag = dict["itag"] as? Int ?? 0
        let mime = dict["mimeType"] as? String ?? ""
        var height = dict["height"] as? Int ?? 0
        if height == 0, let qLabel = dict["qualityLabel"] as? String {
            height = inferHeight(from: qLabel.lowercased())
        }
        let bitrate = (dict["bitrate"] as? Int) ?? (dict["averageBitrate"] as? Int) ?? 0
        let clen = Int64((dict["contentLength"] as? String) ?? "") ?? 0
        return ParsedYtFormat(itag: itag, url: url, mimeType: mime, height: height, bitrate: bitrate, contentLength: clen)
    }

    static func extractQuotedAttr(_ key: String, from line: String) -> String? {
        let pattern = "\(key)=\"([^\"]+)\""
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range(at: 1), in: line) else {
            return nil
        }
        return String(line[range])
    }

    static func extractIntAttr(_ key: String, from line: String) -> Int? {
        let pattern = "\(key)=(\\d+)"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range(at: 1), in: line) else {
            return nil
        }
        return Int(line[range])
    }

    static func extractResolutionHeight(from line: String) -> Int? {
        let pattern = "RESOLUTION=(\\d+)x(\\d+)"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range(at: 2), in: line) else {
            return nil
        }
        return Int(line[range])
    }
}
