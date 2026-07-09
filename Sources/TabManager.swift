import AppKit
import WebKit
import Combine

/// Owns the tab list and the current selection; persists the session.
final class TabManager: NSObject, ObservableObject {
    @Published private(set) var tabs: [BrowserTab] = []
    @Published var currentIndex = 0 {
        didSet { currentTab?.markActive() }
    }

    weak var chrome: ChromeModel?
    private var rotTimer: Timer?

    var currentTab: BrowserTab? {
        tabs.indices.contains(currentIndex) ? tabs[currentIndex] : nil
    }

    // MARK: - Tab lifecycle

    @discardableResult
    func newTab(url: URL? = nil,
                configuration: WKWebViewConfiguration? = nil,
                select: Bool = true) -> BrowserTab {
        // Popups (createWebViewWith) must use the configuration WebKit hands us.
        let config = configuration ?? Self.freshConfiguration()
        let tab = BrowserTab(configuration: config, manager: self)
        tabs.append(tab)
        if select { currentIndex = tabs.count - 1 }

        let startLoading = {
            if let url {
                tab.load(url)
            } else if configuration == nil {
                tab.loadStartPage()
            }
        }
        // Isolated tabs start empty — copy remembered-site cookies in first
        // so logins work. Popups inherit their opener's store; skip those.
        if configuration == nil && AppSettings.shared.isolateTabs {
            CookieVault.seed(into: config.websiteDataStore, completion: startLoading)
        } else {
            startLoading()
        }
        sessionChanged()
        return tab
    }

    func close(index: Int) {
        guard tabs.indices.contains(index) else { return }
        let tab = tabs.remove(at: index)
        let closedHost = tab.webView.url?.host
        tab.webView.stopLoading()
        tab.webView.removeFromSuperview()
        if index < currentIndex {
            currentIndex -= 1
        } else if currentIndex >= tabs.count {
            currentIndex = max(0, tabs.count - 1)
        }
        sessionChanged()

        if AppSettings.shared.isolateTabs {
            // The tab's whole data store dies with it — just save any
            // remembered-site logins back to the vault first.
            CookieVault.harvest(from: tab.webView.configuration.websiteDataStore)
        } else if let host = closedHost {
            // Shared-store mode: wipe the closed site's data unless it's
            // remembered or still open in another tab.
            let openHosts = tabs.compactMap { $0.webView.url?.host }
            RememberedSites.purgeData(forHost: host, keepingOpenHosts: openHosts)
        }
    }

    func close(tab: BrowserTab) {
        if let index = tabs.firstIndex(where: { $0 === tab }) {
            close(index: index)
        }
    }

    // MARK: - Rot & snapshots

    func startRotTimer() {
        rotTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            self?.closeRottedTabs()
        }
    }

    /// Close tabs that have rotted — never the current tab (you're looking at
    /// it), never immune tabs (remembered / paused / start page).
    private func closeRottedTabs() {
        let victims = tabs.enumerated().filter { index, tab in
            index != currentIndex && (tab.rotRemaining ?? 1) <= 0
        }.map { $0.element }
        for tab in victims {
            close(tab: tab)
        }
    }

    /// Refresh preview snapshots while the /tabs panel is open. Remembered
    /// sites refresh often (watch a chat go live); others occasionally.
    func refreshPanelSnapshots() {
        for tab in tabs {
            let interval: TimeInterval = tab === currentTab ? 2
                : (RememberedSites.isRemembered(URL(string: tab.urlString)?.host ?? "") ? 5 : 15)
            if Date().timeIntervalSince(tab.lastSnapshotAt) >= interval {
                tab.refreshSnapshot()
            }
        }
    }

    func nextTab() {
        guard tabs.count > 1 else { return }
        currentIndex = (currentIndex + 1) % tabs.count
    }

    func previousTab() {
        guard tabs.count > 1 else { return }
        currentIndex = (currentIndex - 1 + tabs.count) % tabs.count
    }

    // MARK: - Session persistence

    private static let sessionURLsKey = "sessionURLs"
    private static let sessionIndexKey = "sessionIndex"

    func sessionChanged() {
        saveSession()
    }

    func saveSession() {
        // Start pages are stored as "" and restored as start pages.
        let urls = tabs.map { tab -> String in
            guard let url = tab.webView.url, url.absoluteString != "about:blank" else { return "" }
            return url.absoluteString
        }
        UserDefaults.standard.set(urls, forKey: Self.sessionURLsKey)
        UserDefaults.standard.set(currentIndex, forKey: Self.sessionIndexKey)
    }

    /// Returns true if any tabs were restored.
    func restoreSession() -> Bool {
        guard let urls = UserDefaults.standard.stringArray(forKey: Self.sessionURLsKey),
              !urls.isEmpty else { return false }
        for entry in urls {
            if let url = URL(string: entry), !entry.isEmpty {
                newTab(url: url)
            } else {
                newTab()
            }
        }
        let saved = UserDefaults.standard.integer(forKey: Self.sessionIndexKey)
        currentIndex = min(max(saved, 0), tabs.count - 1)
        return true
    }

    // MARK: - Configuration

    static func freshConfiguration() -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        // Look like Safari so sites serve their normal Mac experience.
        config.applicationNameForUserAgent = "Version/26.0 Safari/605.1.15"
        // Let <video> go fullscreen — essential for YLE / YouTube.
        config.preferences.isElementFullscreenEnabled = true
        // Allow media autoplay (the Ai-Ai Player embed relies on it).
        config.mediaTypesRequiringUserActionForPlayback = []
        // Isolation: each tab gets a private, ephemeral data store.
        config.websiteDataStore = AppSettings.shared.isolateTabs ? .nonPersistent() : .default()
        config.preferences.isFraudulentWebsiteWarningEnabled = AppSettings.shared.warnFraudulentSites
        return config
    }

    /// Pushes live-changeable preferences to all open tabs.
    func applyPreferences() {
        for tab in tabs {
            tab.webView.configuration.preferences.isFraudulentWebsiteWarningEnabled =
                AppSettings.shared.warnFraudulentSites
        }
    }
}
