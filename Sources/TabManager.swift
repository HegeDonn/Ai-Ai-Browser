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
        // In split view, closing leaves an empty frame in place so the other
        // frames don't jump around; a fully-empty pair then collapses.
        if chrome?.splitActive == true {
            emptyOut(at: index)
            normalizeSplitFrames()
            return
        }
        let tab = tabs.remove(at: index)
        disposeData(of: tab)
        if index < currentIndex {
            currentIndex -= 1
        } else if currentIndex >= tabs.count {
            currentIndex = max(0, tabs.count - 1)
        }
        sessionChanged()
    }

    /// Free a closed tab's site data (isolation harvest / shared-store wipe).
    private func disposeData(of tab: BrowserTab) {
        let host = tab.webView.url?.host
        tab.webView.stopLoading()
        tab.webView.removeFromSuperview()
        if AppSettings.shared.isolateTabs {
            CookieVault.harvest(from: tab.webView.configuration.websiteDataStore)
        } else if let host {
            let openHosts = tabs.compactMap { $0.webView.url?.host }
            RememberedSites.purgeData(forHost: host, keepingOpenHosts: openHosts)
        }
    }

    /// Replace a tab with a fresh empty frame at the same position.
    private func emptyOut(at index: Int) {
        guard tabs.indices.contains(index) else { return }
        disposeData(of: tabs[index])
        let empty = BrowserTab(configuration: Self.freshConfiguration(), manager: self)
        empty.loadStartPage()
        tabs[index] = empty
        sessionChanged()
    }

    /// Collapse any split pair whose both frames are empty. Only same-pair
    /// empties cancel — a lone (pairless) empty is fine and stays put.
    func normalizeSplitFrames() {
        let focused = currentTab
        var changed = true
        while changed {
            changed = false
            var k = 0
            while k + 1 < tabs.count {
                if tabs[k].isEmptyFrame && tabs[k + 1].isEmptyFrame {
                    tabs.remove(at: k + 1)
                    tabs.remove(at: k)
                    changed = true
                } else {
                    k += 2
                }
            }
        }
        if tabs.isEmpty { newTab(); return }
        if let focused, let i = tabs.firstIndex(where: { $0 === focused }) {
            currentIndex = i
        } else {
            currentIndex = min(currentIndex, tabs.count - 1)
        }
        sessionChanged()
    }

    /// Insert a freshly-loaded tab at a specific position (empty-slot fills).
    @discardableResult
    func insertTab(url: URL, at index: Int) -> BrowserTab {
        let tab = BrowserTab(configuration: Self.freshConfiguration(), manager: self)
        tab.hasContent = true   // it's about to load — not an empty frame
        let at = min(max(index, 0), tabs.count)
        tabs.insert(tab, at: at)
        currentIndex = at
        if AppSettings.shared.isolateTabs {
            CookieVault.seed(into: tab.webView.configuration.websiteDataStore) { tab.load(url) }
        } else {
            tab.load(url)
        }
        sessionChanged()
        return tab
    }

    /// A link/window.open target. In split view it lands in the *other* frame
    /// of the pair (pushing that frame's old page to the end), so the result
    /// appears beside what you were reading.
    func openLinkTab(configuration: WKWebViewConfiguration) -> BrowserTab {
        let tab = BrowserTab(configuration: configuration, manager: self)
        if chrome?.splitActive == true {
            let focused = currentIndex
            let other = focused % 2 == 0 ? focused + 1 : focused - 1
            if tabs.indices.contains(other) {
                let displaced = tabs[other]
                tabs[other] = tab
                if !displaced.isEmptyFrame { tabs.append(displaced) }
                currentIndex = other
            } else {
                let at = min(focused + 1, tabs.count)
                tabs.insert(tab, at: at)
                currentIndex = at
            }
        } else {
            tabs.append(tab)
            currentIndex = tabs.count - 1
        }
        sessionChanged()
        return tab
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
    /// it), never immune tabs (remembered / paused / start page). In split
    /// view a rotted tab empties in place (close handles that).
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

    /// Reorder: drop the dragged tab before or after the target tab. In split
    /// view this re-pairs which sites sit next to each other. The `after` flag
    /// (from which side of the target you dropped on) makes both directions
    /// work. Keeps the focused tab focused across the move.
    func moveTab(id: UUID, target targetID: UUID, after: Bool) {
        guard id != targetID,
              let from = tabs.firstIndex(where: { $0.id == id }) else { return }
        let focused = currentTab
        let moving = tabs.remove(at: from)
        var insertAt = tabs.firstIndex(where: { $0.id == targetID }) ?? tabs.count
        if after { insertAt += 1 }
        insertAt = min(max(insertAt, 0), tabs.count)
        tabs.insert(moving, at: insertAt)
        if let focused, let i = tabs.firstIndex(where: { $0 === focused }) {
            currentIndex = i
        }
        sessionChanged()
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
