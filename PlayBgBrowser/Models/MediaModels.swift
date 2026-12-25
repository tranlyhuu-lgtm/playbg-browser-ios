import Foundation

enum PlaybackSource: Equatable {
    case none
    case browser
    case avPlayer
}

struct OfflineMediaItem: Identifiable, Hashable {
    let id: String
    let title: String
    let fileURL: URL
    let durationSeconds: Double
    let fileSizeBytes: Int64
    let isAudioOnly: Bool
}

struct BookmarkItem: Identifiable, Codable, Equatable {
    var id: String { url }
    let title: String
    let url: String

    static let defaults: [BookmarkItem] = [
        BookmarkItem(title: "YouTube", url: "https://m.youtube.com"),
        BookmarkItem(title: "SoundCloud", url: "https://m.soundcloud.com"),
        BookmarkItem(title: "Vimeo", url: "https://vimeo.com"),
        BookmarkItem(title: "Dailymotion", url: "https://www.dailymotion.com"),
        BookmarkItem(title: "Bilibili", url: "https://www.bilibili.tv"),
        BookmarkItem(title: "Google", url: "https://www.google.com")
    ]
}

enum BrowserURLHelper {
    static func normalizeURL(_ rawInput: String) -> URL {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return URL(string: "https://m.youtube.com")!
        }
        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://"),
           let direct = URL(string: trimmed) {
            return direct
        }
        if !trimmed.contains(" "), trimmed.contains(".") {
            let scheme = (trimmed.hasPrefix("localhost") || trimmed.hasPrefix("192.168.") || trimmed.hasPrefix("10."))
                ? "http://"
                : "https://"
            if let domainURL = URL(string: scheme + trimmed) {
                return domainURL
            }
        }
        let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? trimmed
        return URL(string: "https://www.google.com/search?q=\(encoded)")!
    }

    static func formatDuration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "00:00" }
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    static func formatFileSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    static let backgroundKeepAliveScript: String = """
    (function() {
      if (window.__playBgIOS) return;
      window.__playBgIOS = true;
      try {
        Object.defineProperty(document, 'hidden', { get: function() { return false; }, configurable: true });
        Object.defineProperty(document, 'webkitHidden', { get: function() { return false; }, configurable: true });
        Object.defineProperty(document, 'visibilityState', { get: function() { return 'visible'; }, configurable: true });
      } catch (e) {}

      var blockVis = function(e) { e.stopImmediatePropagation(); };
      document.addEventListener('visibilitychange', blockVis, true);
      document.addEventListener('webkitvisibilitychange', blockVis, true);
      window.addEventListener('pagehide', blockVis, true);

      window.__bgWasPlaying = false;
      window.__bgEnteringBgUntil = 0;
      window.__bgUserRequestedPause = false;
      var __bgLastUserTap = 0;

      var markTap = function() { __bgLastUserTap = Date.now(); };
      document.addEventListener('touchstart', markTap, true);
      document.addEventListener('pointerdown', markTap, true);
      document.addEventListener('click', markTap, true);

      // Chặn lệnh video.pause() tự động từ trang web trong cửa sổ khóa màn hình (3 giây)
      try {
        var origPause = HTMLMediaElement.prototype.pause;
        HTMLMediaElement.prototype.pause = function() {
          var inBgGuard = Date.now() < (window.__bgEnteringBgUntil || 0);
          var recentUserTap = (Date.now() - __bgLastUserTap) < 550;
          if (inBgGuard && window.__bgWasPlaying && !window.__bgUserRequestedPause && !recentUserTap) {
            return;
          }
          return origPause.apply(this, arguments);
        };
      } catch (e) {}

      document.addEventListener('play', function(e) {
        if (e && e.target && (e.target.tagName === 'VIDEO' || e.target.tagName === 'AUDIO')) {
          window.__bgWasPlaying = true;
          window.__bgUserRequestedPause = false;
        }
      }, true);

      document.addEventListener('playing', function(e) {
        if (e && e.target && (e.target.tagName === 'VIDEO' || e.target.tagName === 'AUDIO')) {
          window.__bgWasPlaying = true;
          window.__bgUserRequestedPause = false;
        }
      }, true);

      // Nếu iOS WKWebView ép tạm dừng khi tắt màn hình -> khôi phục tức thì 0ms
      document.addEventListener('pause', function(e) {
        var t = e && e.target;
        if (!t || (t.tagName !== 'VIDEO' && t.tagName !== 'AUDIO')) return;
        if (t.ended) return;
        var inBgGuard = Date.now() < (window.__bgEnteringBgUntil || 0);
        var recentUserTap = (Date.now() - __bgLastUserTap) < 550;
        if (window.__bgWasPlaying && !window.__bgUserRequestedPause && inBgGuard && !recentUserTap) {
          Promise.resolve().then(function() { if (t.paused && !t.ended && window.__bgWasPlaying) t.play().catch(function(){}); });
          setTimeout(function() { if (t.paused && !t.ended && window.__bgWasPlaying) t.play().catch(function(){}); }, 25);
        } else if (recentUserTap) {
          window.__bgWasPlaying = false;
        }
      }, true);

      window.__bgMarkEnteringBg = function() {
        window.__bgEnteringBgUntil = Date.now() + 3000;
        if (window.__bgIsPlaying && window.__bgIsPlaying()) {
          window.__bgWasPlaying = true;
        }
        if (window.__bgResumeIfWasPlaying) window.__bgResumeIfWasPlaying();
        return true;
      };

      function mediaNodes() {
        return Array.prototype.slice.call(document.querySelectorAll('video, audio'));
      }

      function activeMedia() {
        var nodes = mediaNodes();
        for (var i = 0; i < nodes.length; i++) {
          if (!nodes[i].paused && !nodes[i].ended) return nodes[i];
        }
        return nodes.length > 0 ? nodes[0] : null;
      }

      window.__bgIsPlaying = function() {
        var nodes = mediaNodes();
        for (var i = 0; i < nodes.length; i++) {
          if (!nodes[i].paused && !nodes[i].ended && nodes[i].readyState >= 2) {
            window.__bgWasPlaying = true;
            return true;
          }
        }
        return false;
      };

      window.__bgPlay = function() {
        var m = activeMedia();
        if (m) {
          m.play().catch(function(){});
          window.__bgWasPlaying = true;
          return true;
        }
        return false;
      };

      window.__bgPause = function() {
        window.__bgWasPlaying = false;
        window.__bgUserRequestedPause = true;
        var nodes = mediaNodes();
        for (var i = 0; i < nodes.length; i++) {
          if (!nodes[i].paused) nodes[i].pause();
        }
        setTimeout(function() { window.__bgUserRequestedPause = false; }, 300);
        return true;
      };

      window.__bgToggle = function() {
        var m = activeMedia();
        if (!m) return 'none';
        if (m.paused) {
          m.play().catch(function(){});
          window.__bgWasPlaying = true;
          return 'playing';
        } else {
          window.__bgUserRequestedPause = true;
          m.pause();
          window.__bgWasPlaying = false;
          setTimeout(function() { window.__bgUserRequestedPause = false; }, 300);
          return 'paused';
        }
      };

      window.__bgSeek = function(deltaSec) {
        var m = activeMedia();
        if (m && isFinite(m.currentTime)) {
          m.currentTime = Math.max(0, m.currentTime + deltaSec);
          return true;
        }
        return false;
      };

      window.__bgResumeIfWasPlaying = function() {
        if (!window.__bgWasPlaying) return false;
        var m = activeMedia();
        if (m && m.paused && !m.ended) {
          m.play().catch(function(){});
          return true;
        }
        return false;
      };
    })();
    """
}
