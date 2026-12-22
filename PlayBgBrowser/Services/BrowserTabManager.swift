import Foundation
import WebKit

struct BrowserTabItem: Identifiable, Equatable {
    let id: UUID
    var title: String
    var urlString: String
    var progress: Double
    var canGoBack: Bool
    var canGoForward: Bool
    let isIncognito: Bool
    let createdAt: Date

    init(
        id: UUID = UUID(),
        title: String = "YouTube",
        urlString: String = "https://m.youtube.com",
        progress: Double = 1.0,
        canGoBack: Bool = false,
        canGoForward: Bool = false,
        isIncognito: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.urlString = urlString
        self.progress = progress
        self.canGoBack = canGoBack
        self.canGoForward = canGoForward
        self.isIncognito = isIncognito
        self.createdAt = createdAt
    }

    static func hostLabel(for urlString: String) -> String {
        if let host = URL(string: urlString)?.host?.lowercased() {
            return host.replacingOccurrences(of: "www.", with: "")
                .replacingOccurrences(of: "m.", with: "")
        }
        return urlString
    }
}

struct BrowserHistoryItem: Identifiable, Codable, Equatable {
    let id: UUID
    let title: String
    let url: String
    let visitedAt: Date

    init(id: UUID = UUID(), title: String, url: String, visitedAt: Date = Date()) {
        self.id = id
        self.title = title
        self.url = url
        self.visitedAt = visitedAt
    }
}

enum HistoryDateSection: String, CaseIterable {
    case today = "Hôm nay"
    case yesterday = "Hôm qua"
    case last7Days = "7 ngày qua"
    case older = "Cũ hơn"
}

@MainActor
final class BrowserTabManager: ObservableObject {
    static let shared = BrowserTabManager()

    @Published var tabs: [BrowserTabItem]
    @Published var activeTabID: UUID
    @Published var history: [BrowserHistoryItem] = []

    private var webViews: [UUID: WKWebView] = [:]
    private let maxTabs = 12
    private let maxHistory = 300

    private var historyFileURL: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return dir.appendingPathComponent("playbg_browser_history.json")
    }

    private init() {
        let first = BrowserTabItem()
        self.tabs = [first]
        self.activeTabID = first.id
        loadHistory()
    }

    var activeTab: BrowserTabItem {
        tabs.first(where: { $0.id == activeTabID }) ?? tabs[0]
    }

    func webView(for tabID: UUID) -> WKWebView? {
        webViews[tabID]
    }

    func register(webView: WKWebView, for tabID: UUID) {
        webViews[tabID] = webView
    }

    @discardableResult
    func openNewTab(urlString: String = "https://www.google.com", title: String? = nil, isIncognito: Bool = false) -> BrowserTabItem {
        if tabs.count >= maxTabs {
            PlaybackCoordinator.shared.showToast("Đang mở tối đa \(maxTabs) tab — hãy đóng bớt tab cũ")
            return activeTab
        }
        let clean = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedURL = clean.isEmpty ? "https://www.google.com" : clean
        let resolvedTitle = (title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? title!
            : BrowserTabItem.hostLabel(for: resolvedURL)
        let tab = BrowserTabItem(
            title: resolvedTitle,
            urlString: resolvedURL,
            progress: 0.15,
            isIncognito: isIncognito
        )
        tabs.append(tab)
        activeTabID = tab.id
        if isIncognito {
            PlaybackCoordinator.shared.showToast("Đã mở Tab ẩn danh (không lưu lịch sử)")
        }
        return tab
    }

    func switchTab(to tabID: UUID) {
        guard tabs.contains(where: { $0.id == tabID }) else { return }
        activeTabID = tabID
        if let wv = webViews[tabID] {
            PlaybackCoordinator.shared.webView = wv
        }
    }

    func closeTab(_ tabID: UUID) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        let closing = tabs[idx]
        if let wv = webViews.removeValue(forKey: tabID) {
            wv.stopLoading()
            wv.loadHTMLString("", baseURL: nil)
            if closing.isIncognito {
                wv.configuration.websiteDataStore.removeData(
                    ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                    modifiedSince: .distantPast
                ) {}
            }
        }
        tabs.remove(at: idx)
        if tabs.isEmpty {
            let fresh = BrowserTabItem()
            tabs = [fresh]
            activeTabID = fresh.id
        } else if activeTabID == tabID {
            let nextIdx = max(0, min(idx - 1, tabs.count - 1))
            activeTabID = tabs[nextIdx].id
            if let wv = webViews[activeTabID] {
                PlaybackCoordinator.shared.webView = wv
            }
        }
    }

    func closeAllTabs() {
        for (_, wv) in webViews {
            wv.stopLoading()
            wv.loadHTMLString("", baseURL: nil)
        }
        webViews.removeAll()
        let fresh = BrowserTabItem()
        tabs = [fresh]
        activeTabID = fresh.id
        PlaybackCoordinator.shared.showToast("Đã đóng tất cả các tab")
    }

    func updateTab(
        _ tabID: UUID,
        urlString: String? = nil,
        title: String? = nil,
        progress: Double? = nil,
        canGoBack: Bool? = nil,
        canGoForward: Bool? = nil
    ) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        var tab = tabs[idx]
        if let u = urlString, !u.isEmpty { tab.urlString = u }
        if let t = title, !t.isEmpty { tab.title = t }
        if let p = progress { tab.progress = p }
        if let b = canGoBack { tab.canGoBack = b }
        if let f = canGoForward { tab.canGoForward = f }
        tabs[idx] = tab
    }

    func recordVisit(tabID: UUID, title: String?, urlString: String?) {
        guard let tab = tabs.first(where: { $0.id == tabID }), !tab.isIncognito else { return }
        let cleanURL = (urlString ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanURL.isEmpty,
              !cleanURL.lowercased().hasPrefix("about:"),
              !cleanURL.lowercased().hasPrefix("javascript:"),
              !cleanURL.lowercased().hasPrefix("data:") else { return }

        let now = Date()
        let cleanTitle = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle = cleanTitle.isEmpty ? BrowserTabItem.hostLabel(for: cleanURL) : cleanTitle

        let filtered = history.filter { item in
            !(item.url.caseInsensitiveCompare(cleanURL) == .orderedSame &&
              abs(now.timeIntervalSince(item.visitedAt)) <= 300)
        }
        let entry = BrowserHistoryItem(title: displayTitle, url: cleanURL, visitedAt: now)
        history = Array(([entry] + filtered).prefix(maxHistory))
        saveHistory()
    }

    func removeHistoryItem(id: UUID) {
        history.removeAll { $0.id == id }
        saveHistory()
    }

    func clearHistory() {
        history.removeAll()
        try? FileManager.default.removeItem(at: historyFileURL)
        PlaybackCoordinator.shared.showToast("Đã xóa toàn bộ lịch sử duyệt web")
    }

    func groupedHistory(query: String) -> [(HistoryDateSection, [BrowserHistoryItem])] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = q.isEmpty
            ? history
            : history.filter { $0.title.lowercased().contains(q) || $0.url.lowercased().contains(q) }

        let cal = Calendar.current
        let startToday = cal.startOfDay(for: Date())
        let startYesterday = cal.date(byAdding: .day, value: -1, to: startToday) ?? startToday
        let start7Days = cal.date(byAdding: .day, value: -7, to: startToday) ?? startToday

        var buckets: [HistoryDateSection: [BrowserHistoryItem]] = [:]
        for item in filtered {
            let section: HistoryDateSection
            if item.visitedAt >= startToday {
                section = .today
            } else if item.visitedAt >= startYesterday {
                section = .yesterday
            } else if item.visitedAt >= start7Days {
                section = .last7Days
            } else {
                section = .older
            }
            buckets[section, default: []].append(item)
        }
        return HistoryDateSection.allCases.compactMap { sec in
            guard let items = buckets[sec], !items.isEmpty else { return nil }
            return (sec, items)
        }
    }

    private func loadHistory() {
        guard let data = try? Data(contentsOf: historyFileURL),
              let decoded = try? JSONDecoder().decode([BrowserHistoryItem].self, from: data) else {
            return
        }
        history = Array(decoded.prefix(maxHistory))
    }

    private func saveHistory() {
        if let data = try? JSONEncoder().encode(history) {
            try? data.write(to: historyFileURL, options: .atomic)
        }
    }
}
