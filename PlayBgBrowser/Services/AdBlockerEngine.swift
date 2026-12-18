import Foundation
import WebKit

@MainActor
final class AdBlockerEngine {
    static let shared = AdBlockerEngine()

    private var cachedRuleList: WKContentRuleList?
    private let ruleIdentifier = "PlayBgAdBlockerV2"

    private init() {}

    func applyContentRules(to controller: WKUserContentController, enabled: Bool) {
        controller.removeAllContentRuleLists()
        guard enabled else { return }

        if let cached = cachedRuleList {
            controller.add(cached)
            return
        }

        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: ruleIdentifier,
            encodedContentRuleList: Self.contentRuleListJSON
        ) { [weak self, weak controller] ruleList, error in
            if let error {
                print("ContentRuleList compile error: \(error.localizedDescription)")
                return
            }
            guard let ruleList else { return }
            Task { @MainActor in
                self?.cachedRuleList = ruleList
                controller?.add(ruleList)
            }
        }
    }

    static let contentRuleListJSON: String = """
    [
      {
        "trigger": { "url-filter": ".*doubleclick\\\\.net.*" },
        "action": { "type": "block" }
      },
      {
        "trigger": { "url-filter": ".*googlesyndication\\\\.com.*" },
        "action": { "type": "block" }
      },
      {
        "trigger": { "url-filter": ".*googleadservices\\\\.com.*" },
        "action": { "type": "block" }
      },
      {
        "trigger": { "url-filter": ".*adservice\\\\.google\\\\..*" },
        "action": { "type": "block" }
      },
      {
        "trigger": { "url-filter": ".*youtube\\\\.com/pagead/.*" },
        "action": { "type": "block" }
      },
      {
        "trigger": { "url-filter": ".*youtube\\\\.com/api/stats/ads.*" },
        "action": { "type": "block" }
      },
      {
        "trigger": { "url-filter": ".*youtube\\\\.com/ptracking.*" },
        "action": { "type": "block" }
      },
      {
        "trigger": { "url-filter": ".*youtube\\\\.com/get_midroll_info.*" },
        "action": { "type": "block" }
      },
      {
        "trigger": { "url-filter": ".*youtube\\\\.com/youtubei/v1/log_event.*" },
        "action": { "type": "block" }
      },
      {
        "trigger": { "url-filter": ".*taboola\\\\.com.*" },
        "action": { "type": "block" }
      },
      {
        "trigger": { "url-filter": ".*outbrain\\\\.com.*" },
        "action": { "type": "block" }
      },
      {
        "trigger": { "url-filter": ".*popads\\\\.net.*" },
        "action": { "type": "block" }
      },
      {
        "trigger": { "url-filter": ".*criteo\\\\.(com|net).*" },
        "action": { "type": "block" }
      },
      {
        "trigger": { "url-filter": ".*adnxs\\\\.com.*" },
        "action": { "type": "block" }
      },
      {
        "trigger": {
          "url-filter": ".*",
          "if-domain": ["*youtube.com", "*youtu.be"]
        },
        "action": {
          "type": "css-display-none",
          "selector": "ytm-promoted-sparkles-web-renderer, ytm-promoted-video-renderer, ytd-ad-slot-renderer, ytd-promoted-sparkles-web-renderer, ytd-display-ad-renderer, ytm-companion-ad-renderer, ytm-ad-slot-renderer, .ytp-ad-overlay-container, .ytp-ad-text-overlay, .video-ads, #player-ads, ytm-statement-banner-renderer, ytm-mealbar-promo-renderer, .ad-unit-container"
        }
      }
    ]
    """

    /// Script chặn quảng cáo YouTube ngay từ dữ liệu JSON player (không gây tự dừng / phải bấm play 2 lần)
    /// + tự bỏ qua nếu còn lọt quảng cáo + hỗ trợ phóng to toàn màn hình native video.
    static let adSkipperAndFullscreenScript: String = """
    (function() {
      if (window.__playBgAdEngine) return;
      window.__playBgAdEngine = true;
      if (typeof window.__playBgAdBlockEnabled === 'undefined') {
        window.__playBgAdBlockEnabled = true;
      }

      function isYouTubeHost() {
        var h = (location.hostname || '').toLowerCase();
        return h.indexOf('youtube.com') !== -1 || h.indexOf('youtu.be') !== -1;
      }

      // ===== Tầng 1: Xóa sạch dữ liệu quảng cáo (adPlacements / playerAds / adSlots)
      // ngay trước khi trình phát YouTube đọc, giúp video chính chạy mượt ngay lập tức
      // mà không trải qua trạng thái lỗi/skip quảng cáo gây tự pause =====
      function stripAdsFromPlayerPayload(obj) {
        if (!obj || typeof obj !== 'object') return obj;
        try {
          if (Array.isArray(obj.adPlacements)) obj.adPlacements = [];
          if (Array.isArray(obj.playerAds)) obj.playerAds = [];
          if (Array.isArray(obj.adSlots)) obj.adSlots = [];
          if (obj.adBreakHeartbeatParams) delete obj.adBreakHeartbeatParams;
          if (obj.playerResponse && typeof obj.playerResponse === 'object') {
            stripAdsFromPlayerPayload(obj.playerResponse);
          }
        } catch (e) {}
        return obj;
      }

      if (isYouTubeHost()) {
        // 1a. Chặn ytInitialPlayerResponse ngay khi YouTube gán vào window
        try {
          var _ytInitialPlayerResp = window.ytInitialPlayerResponse;
          if (_ytInitialPlayerResp && window.__playBgAdBlockEnabled) {
            stripAdsFromPlayerPayload(_ytInitialPlayerResp);
          }
          Object.defineProperty(window, 'ytInitialPlayerResponse', {
            configurable: true,
            get: function() { return _ytInitialPlayerResp; },
            set: function(val) {
              _ytInitialPlayerResp = window.__playBgAdBlockEnabled
                ? stripAdsFromPlayerPayload(val)
                : val;
            }
          });
        } catch (e) {}

        // 1b. Lọc JSON.parse (siêu nhẹ: chỉ chạm chuỗi có từ khóa quảng cáo YouTube)
        try {
          var origJSONParse = JSON.parse;
          JSON.parse = function(text, reviver) {
            var parsed = origJSONParse.call(this, text, reviver);
            if (window.__playBgAdBlockEnabled && typeof text === 'string' && text.length > 64) {
              if (
                text.indexOf('"adPlacements"') !== -1 ||
                text.indexOf('"playerAds"') !== -1 ||
                text.indexOf('"adSlots"') !== -1
              ) {
                stripAdsFromPlayerPayload(parsed);
              }
            }
            return parsed;
          };
        } catch (e) {}

        // 1c. Lọc window.fetch cho endpoint /youtubei/v1/player
        try {
          var origFetch = window.fetch;
          if (typeof origFetch === 'function') {
            window.fetch = function(input, init) {
              var url = (typeof input === 'string') ? input : (input && input.url ? input.url : '');
              var promise = origFetch.apply(this, arguments);
              if (!window.__playBgAdBlockEnabled || !url || url.indexOf('/youtubei/v1/player') === -1) {
                return promise;
              }
              return promise.then(function(response) {
                try {
                  var cloned = response.clone();
                  return cloned.text().then(function(bodyText) {
                    try {
                      var data = origJSONParse(bodyText);
                      stripAdsFromPlayerPayload(data);
                      var headers = new Headers(response.headers);
                      headers.delete('content-length');
                      headers.delete('content-encoding');
                      return new Response(JSON.stringify(data), {
                        status: response.status,
                        statusText: response.statusText,
                        headers: headers
                      });
                    } catch (e) {
                      return response;
                    }
                  }).catch(function() { return response; });
                } catch (e) {
                  return response;
                }
              });
            };
          }
        } catch (e) {}
      }

      // ===== Tầng 2: Tiêm CSS dọn quảng cáo YouTube & banner web =====
      function injectAdStyle() {
        if (document.getElementById('__playbg_ad_css')) return;
        var style = document.createElement('style');
        style.id = '__playbg_ad_css';
        style.textContent = [
          'ytm-promoted-sparkles-web-renderer,',
          'ytm-promoted-video-renderer,',
          'ytm-ad-slot-renderer,',
          'ytd-ad-slot-renderer,',
          'ytd-display-ad-renderer,',
          'ytd-in-feed-ad-layout-renderer,',
          'ytm-companion-ad-renderer,',
          'ytm-statement-banner-renderer,',
          'ytm-mealbar-promo-renderer,',
          '.ytp-ad-overlay-container,',
          '.ytp-ad-text-overlay,',
          '#player-ads,',
          '.ad-showing .ytp-ad-player-overlay-layout {',
          '  display: none !important;',
          '  visibility: hidden !important;',
          '  height: 0 !important;',
          '  max-height: 0 !important;',
          '}'
        ].join('\\n');
        (document.head || document.documentElement).appendChild(style);
      }

      var wasAdActive = false;
      var savedVolume = 1.0;
      var savedMuted = false;
      var lastWatchVideoId = '';
      var watchEnteredAt = 0;
      var userManuallyPaused = false;
      var lastUserTapAt = 0;

      // Ghi nhận thao tác chạm của người dùng để không tự phát lại khi chính người dùng bấm Tạm dừng
      function markUserInteraction() {
        lastUserTapAt = Date.now();
      }
      document.addEventListener('touchstart', markUserInteraction, true);
      document.addEventListener('pointerdown', markUserInteraction, true);
      document.addEventListener('click', markUserInteraction, true);

      function extractVideoId() {
        try {
          var u = new URL(location.href);
          if (u.pathname === '/watch') return u.searchParams.get('v') || '';
          if (u.pathname.indexOf('/shorts/') === 0) return u.pathname;
        } catch (e) {}
        return '';
      }

      function attachPauseListener(video) {
        if (!video || video.__playBgPauseHooked) return;
        video.__playBgPauseHooked = true;
        video.addEventListener('pause', function() {
          // Chỉ coi là người dùng chủ động tạm dừng khi đã mở video > 1 giây,
          // không phải lúc chuyển quảng cáo, và vừa có thao tác chạm (< 650ms)
          var now = Date.now();
          if (!wasAdActive && (now - watchEnteredAt > 1000) && (now - lastUserTapAt < 650)) {
            userManuallyPaused = true;
          }
        });
        video.addEventListener('play', function() {
          if (Date.now() - lastUserTapAt < 700) {
            userManuallyPaused = false;
          }
        });
      }

      function clickSkipButtons() {
        var selectors = [
          '.ytp-ad-skip-button',
          '.ytp-ad-skip-button-modern',
          '.ytp-skip-ad-button',
          'button.ytp-ad-skip-button-modern',
          '.videoAdUiSkipButton',
          '.ytp-ad-overlay-close-button',
          'ytm-button-renderer[class*="skip"] button'
        ];
        for (var i = 0; i < selectors.length; i++) {
          var btn = document.querySelector(selectors[i]);
          if (btn) {
            try { btn.click(); } catch (e) {}
          }
        }
      }

      function resumeVideoIfNeeded(video) {
        if (!video || userManuallyPaused || video.ended) return;
        if (video.paused && video.readyState >= 2) {
          video.play().catch(function(){});
        }
      }

      function sweepYouTubeAds() {
        if (!window.__playBgAdBlockEnabled || !isYouTubeHost()) return;
        injectAdStyle();

        var vid = extractVideoId();
        if (vid && vid !== lastWatchVideoId) {
          lastWatchVideoId = vid;
          watchEnteredAt = Date.now();
          userManuallyPaused = false;
          wasAdActive = false;
        }

        var player = document.querySelector('#movie_player, .html5-video-player');
        var video = document.querySelector('video.html5-main-video, video');
        attachPauseListener(video);

        // Chỉ dựa vào class trạng thái quảng cáo thật trên #movie_player để tránh bắt nhầm video chính
        var adShowing = false;
        if (player) {
          adShowing = player.classList.contains('ad-showing') || player.classList.contains('ad-interrupting');
        }

        if (adShowing) {
          clickSkipButtons();
          if (video) {
            if (!wasAdActive) {
              savedMuted = video.muted;
              savedVolume = video.volume;
              wasAdActive = true;
            }
            video.muted = true;
            try {
              if (isFinite(video.duration) && video.duration > 0.2 && video.currentTime < video.duration - 0.1) {
                video.currentTime = video.duration - 0.05;
              } else {
                video.playbackRate = 16;
              }
            } catch (e) {}
            if (video.paused) {
              video.play().catch(function(){});
            }
          }
        } else if (wasAdActive) {
          wasAdActive = false;
          if (video) {
            video.muted = savedMuted;
            try { video.volume = savedVolume; } catch (e) {}
            if (video.playbackRate > 4) video.playbackRate = 1.0;
            // Quan trọng: tự chạy lại video chính ngay sau khi vừa bỏ qua quảng cáo
            resumeVideoIfNeeded(video);
            setTimeout(function() { resumeVideoIfNeeded(video); }, 280);
            setTimeout(function() { resumeVideoIfNeeded(video); }, 700);
          }
        } else if (vid && video && !userManuallyPaused) {
          // Khi mới mở video (trong 2.5s đầu) mà YouTube tự pause ở đầu video thì tự phát luôn 1 chạm
          var sinceOpen = Date.now() - watchEnteredAt;
          if (sinceOpen > 250 && sinceOpen < 2600 && video.paused && video.currentTime < 1.0 && video.readyState >= 2) {
            video.play().catch(function(){});
          }
        }

        // Xóa khung nhắc cài app / thông báo quảng cáo trên m.youtube.com
        var promoDialogs = document.querySelectorAll('ytm-mealbar-promo-renderer, tp-yt-paper-dialog ytd-enforcement-message-view-model');
        for (var j = 0; j < promoDialogs.length; j++) {
          promoDialogs[j].remove();
        }
      }

      // Hàm phóng to video toàn màn hình native của iOS
      window.__bgEnterVideoFullscreen = function() {
        var videos = document.querySelectorAll('video');
        var v = null;
        for (var i = 0; i < videos.length; i++) {
          if (!videos[i].paused) { v = videos[i]; break; }
        }
        if (!v && videos.length > 0) v = videos[0];
        if (!v) return false;
        try {
          if (typeof v.webkitEnterFullscreen === 'function') {
            v.webkitEnterFullscreen();
            return true;
          }
          if (typeof v.requestFullscreen === 'function') {
            v.requestFullscreen();
            return true;
          }
        } catch (e) {}
        return false;
      };

      setInterval(sweepYouTubeAds, 220);
      document.addEventListener('DOMContentLoaded', sweepYouTubeAds);
    })();
    """
}
