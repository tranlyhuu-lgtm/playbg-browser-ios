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

    /// Script chặn & bỏ qua quảng cáo YouTube tự động + hỗ trợ phóng to toàn màn hình native video.
    static let adSkipperAndFullscreenScript: String = """
    (function() {
      if (window.__playBgAdEngine) return;
      window.__playBgAdEngine = true;
      window.__playBgAdBlockEnabled = true;

      // Tiêm CSS dọn quảng cáo YouTube & banner web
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

      function isYouTubeHost() {
        var h = (location.hostname || '').toLowerCase();
        return h.indexOf('youtube.com') !== -1 || h.indexOf('youtu.be') !== -1;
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

      function sweepYouTubeAds() {
        if (!window.__playBgAdBlockEnabled || !isYouTubeHost()) return;
        injectAdStyle();

        var player = document.querySelector('#movie_player, .html5-video-player');
        var video = document.querySelector('video.html5-main-video, video');
        var adShowing = false;
        if (player) {
          adShowing = player.classList.contains('ad-showing') || player.classList.contains('ad-interrupting');
        }
        if (!adShowing) {
          adShowing = !!document.querySelector('.ytp-ad-player-overlay, .ytp-ad-player-overlay-layout, .ytp-ad-preview-container');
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
