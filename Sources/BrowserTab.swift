import AppKit
import WebKit
import Combine

/// One browser tab: owns a WKWebView and republishes its state for SwiftUI.
/// Also acts as navigation/UI/download delegate for its web view.
final class BrowserTab: NSObject, ObservableObject, Identifiable {
    let id = UUID()
    let webView: WKWebView

    @Published var title = ""
    @Published var urlString = ""
    @Published var isLoading = false
    @Published var progress: Double = 0
    @Published var canGoBack = false
    @Published var canGoForward = false
    /// Whether AI can help on this tab's page (same test the main-window pill
    /// uses), computed per tab on load so the tabs window can badge only the
    /// tabs where AI is actually available.
    @Published var aiUsable = false

    // Tab rot & preview (for the /tabs panel): unused tabs fade and close,
    // unless remembered or /paused. Snapshots feed the preview filmstrip.
    static let rotLifetime: TimeInterval = 20 * 60
    // A forgotten blank start page has no value, so it rots fast — a minute of
    // no use and it quietly goes away (the sweep keeps the last tab alive).
    static let startPageRotLifetime: TimeInterval = 60
    @Published var snapshot: NSImage?
    @Published var rotPaused = false
    private(set) var lastActiveAt = Date()
    private(set) var lastSnapshotAt = Date.distantPast

    weak var manager: TabManager?
    private var observations: [NSKeyValueObservation] = []
    private let activityRelay = ActivityRelay()
    private let destroyRelay = DestroyRelay()

    init(configuration: WKWebViewConfiguration, manager: TabManager) {
        self.webView = AiAiWebView(frame: .zero, configuration: configuration)
        self.manager = manager
        super.init()

        // Right-click "Search with…" on a selection: use our search engine and
        // open in a new Ai-Ai tab, not Google-in-Safari.
        (webView as? AiAiWebView)?.onSearchSelection = { [weak self] text in
            self?.manager?.searchInNewTab(text)
        }

        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        // Debug only — release builds must not expose remembered-site sessions
        // to anyone with local access to Safari's inspector.
        #if DEBUG
        webView.isInspectable = true
        #endif

        // Any real interaction on the page (move, click, scroll, key) resets
        // the rot timer — so "rotting" means genuinely idle, not just old.
        activityRelay.tab = self
        let ucc = webView.configuration.userContentController
        ucc.removeScriptMessageHandler(forName: "aiaiActivity")   // guard popups
        ucc.add(activityRelay, name: "aiaiActivity")
        destroyRelay.tab = self
        ucc.removeScriptMessageHandler(forName: "aiaiDestroy")
        ucc.add(destroyRelay, name: "aiaiDestroy")
        // Popup configurations arrive with the opener's user scripts already
        // installed; skip the add if ours is there so popup chains don't stack
        // copies. (Checking the source is safer than removeAllUserScripts,
        // which would silently drop any script a future feature installs.)
        if !ucc.userScripts.contains(where: { $0.source == Self.activityScript }) {
            ucc.addUserScript(WKUserScript(source: Self.activityScript,
                                           injectionTime: .atDocumentStart,
                                           forMainFrameOnly: false))
        }
        // "/destroy" mode: point at annoying elements and poof them. Main frame
        // only — we curate the real page, not ad iframes.
        if !Self.destroyScript.isEmpty,
           !ucc.userScripts.contains(where: { $0.source == Self.destroyScript }) {
            ucc.addUserScript(WKUserScript(source: Self.destroyScript,
                                           injectionTime: .atDocumentStart,
                                           forMainFrameOnly: true))
        }

        observations = [
            webView.observe(\.title) { [weak self] wv, _ in
                self?.title = wv.title ?? ""
            },
            webView.observe(\.url) { [weak self] wv, _ in
                guard let self else { return }
                self.urlString = wv.url?.absoluteString ?? ""
                self.manager?.sessionChanged()
                if self.manager?.currentTab === self {
                    self.manager?.chrome?.currentHost = wv.url?.host ?? ""
                    self.manager?.chrome?.playerVideoID = self.isAiAiPlayer ? self.playerVideoID : nil
                }
                // Ai-Ai Player experiment: YouTube swaps videos via pushState
                // (no full navigation), so also watch URL changes — unless this
                // tab is a deliberate full-YouTube tab.
                if !self.bypassPlayer {
                    AiAiPlayer.spaNavigated(to: wv.url, in: wv)
                }
            },
            webView.observe(\.estimatedProgress) { [weak self] wv, _ in
                self?.progress = wv.estimatedProgress
            },
            webView.observe(\.isLoading) { [weak self] wv, _ in
                self?.isLoading = wv.isLoading
            },
            webView.observe(\.canGoBack) { [weak self] wv, _ in
                self?.canGoBack = wv.canGoBack
            },
            webView.observe(\.canGoForward) { [weak self] wv, _ in
                self?.canGoForward = wv.canGoForward
            },
        ]
    }

    /// True once the tab is pointed at a real page (even before it finishes
    /// loading). An empty frame is one with no content.
    var hasContent = false

    /// The remembered site this tab is "sealed" to, if any. A tab opened for a
    /// remembered site lives in that site's persistent container; nil means a
    /// free-roaming ephemeral tab. Navigating to a host outside this container
    /// re-routes to a fresh tab (see TabManager.openRouted) so a logged-in
    /// site's cookies never follow you elsewhere.
    var containerHost: String?

    /// The last URL a standing (always-on) skill ran for — so it fires once per
    /// page, not on every minor navigation.
    var lastStandingURL: String?
    /// A background standing-skill result waiting to be peeked at, if any, or a
    /// flag that the background run was blocked (guardrail) and needs a look.
    var standingResult: String?
    var standingSkill: String?
    var standingBlocked = false

    /// Mute this tab's videos on load — set when the "YouTube ↗" button opens
    /// the full page beside the ad-free player, so audio doesn't double up.
    var muteOnLoad = false

    /// This tab is deliberately showing the full YouTube page (comments and
    /// all), so the Ai-Ai Player must never grab it — not on the first load and
    /// not on YouTube's own later pushState navigations.
    var bypassPlayer = false

    func load(_ url: URL) {
        hasContent = true
        aiUsable = false   // clears the tab's AI badge until the new page is judged
        markActive()
        webView.load(URLRequest(url: url))
    }

    // MARK: - Rot

    /// Reset the rot timer — called when the tab becomes current, navigates,
    /// or the user interacts with the page (via ActivityRelay).
    func markActive() {
        lastActiveAt = Date()
    }

    /// Throttled to once per 5s so it costs nothing on a busy page.
    private static let activityScript = """
    (function(){
      var last = 0;
      function ping(){
        var t = Date.now();
        if (t - last > 5000) {
          last = t;
          try { window.webkit.messageHandlers.aiaiActivity.postMessage(1); } catch(e) {}
        }
      }
      ['mousedown','keydown','scroll','wheel','touchstart','mousemove'].forEach(function(ev){
        window.addEventListener(ev, ping, {passive:true, capture:true});
      });
    })();
    """

    /// The "/destroy" element-picker script, loaded once from the bundle and
    /// installed on every page so `AiAiDestroy.arm()` is always available.
    static let destroyScript: String = {
        guard let path = Bundle.main.path(forResource: "destroy", ofType: "js"),
              let src = try? String(contentsOfFile: path, encoding: .utf8) else { return "" }
        return src
    }()

    private var host: String {
        siteHost(URL(string: urlString)?.host)
    }

    // MARK: - Destroyed elements

    /// A "/destroy"ed selector arrived from the page — persist it if this is a
    /// remembered site, and light the address-bar "let me destroy" pill.
    func recordDestroyed(_ selector: String) {
        guard RememberedSites.isRemembered(host) else { return }
        // addDestroyed posts .rememberedSitesChanged; the controller re-derives
        // the pill from that, so this never pokes chrome state directly.
        RememberedSites.addDestroyed(host, selector: selector)
    }

    /// Re-clear this remembered site's saved destructions on demand (the pill) —
    /// poofs each match. The page loads normally; this is the "clean it up" tap.
    func destroySaved() {
        let selectors = RememberedSites.destroyed(host)
        guard !selectors.isEmpty,
              let data = try? JSONEncoder().encode(selectors),
              let json = String(data: data, encoding: .utf8) else { return }
        webView.evaluateJavaScript("window.AiAiDestroy && AiAiDestroy.destroyAll(\(json))", completionHandler: nil)
    }

    /// Immune tabs never rot: /paused tabs and remembered sites. The blank
    /// start page does rot now (fast), so it isn't listed here.
    var isImmuneToRot: Bool {
        rotPaused || RememberedSites.isRemembered(host)
    }

    /// How long this tab may sit idle before it rots. The blank start page has
    /// a much shorter fuse than a normal tab.
    var rotLifetime: TimeInterval {
        isStartPage ? Self.startPageRotLifetime : Self.rotLifetime
    }

    /// Whether this tab shows a pizza-clock at all. Remembered sites and the
    /// start page have no clock; /paused tabs keep theirs (frozen). The start
    /// page's minute-long fuse doesn't need a visible countdown.
    var showsRotClock: Bool {
        !isStartPage && !RememberedSites.isRemembered(host)
    }

    /// Fraction of life remaining (1 = fresh, 0 = about to rot), ignoring the
    /// pause state — the pie's fill.
    var rotFraction: Double {
        let remaining = rotLifetime - Date().timeIntervalSince(lastActiveAt)
        return min(1, max(0, remaining / rotLifetime))
    }

    /// Seconds until this tab rots, or nil if immune (used for closing).
    var rotRemaining: TimeInterval? {
        if isImmuneToRot { return nil }
        return max(0, rotLifetime - Date().timeIntervalSince(lastActiveAt))
    }

    // MARK: - Snapshot

    func refreshSnapshot() {
        // Offscreen tabs have no frame; give them one so the snapshot renders.
        if webView.frame.width < 1 {
            webView.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        }
        let config = WKSnapshotConfiguration()
        config.snapshotWidth = 480          // downscaled; plenty for a thumbnail
        lastSnapshotAt = Date()
        webView.takeSnapshot(with: config) { [weak self] image, _ in
            if let image { self?.snapshot = image }
        }
    }

    func loadStartPage() {
        hasContent = false
        webView.loadHTMLString(StartPage.html(), baseURL: nil)
        title = "Ai-Ai"
    }

    var isStartPage: Bool {
        webView.url == nil || webView.url?.absoluteString == aboutBlank
    }

    /// Whether to render this as an empty frame (mascot + address bar).
    var isEmptyFrame: Bool { !hasContent }

    /// This tab is currently showing a video in the Ai-Ai Player.
    var isAiAiPlayer: Bool { urlString.hasPrefix("https://player.aiai") }
    /// The video id the player is showing (for the "YouTube ↗" pill).
    var playerVideoID: String? { (webView as? AiAiWebView)?.playerVideoID }

    /// Short label for the tab pill.
    var pillLabel: String {
        if isStartPage { return "New Tab" }
        if !title.isEmpty { return title }
        let d = domainOnly(urlString)
        return d.isEmpty ? "New Tab" : d
    }
}

/// WKWebView subclass that rewrites the "Search with Web" context-menu item so
/// a selection search uses Ai-Ai's chosen engine and opens in a new Ai-Ai tab —
/// instead of the default "Search Google" that opens Safari.
final class AiAiWebView: WKWebView {
    var onSearchSelection: ((String) -> Void)?
    /// The YouTube video id currently showing in the Ai-Ai Player, if any —
    /// drives the "YouTube ↗" pill in the dock.
    var playerVideoID: String?

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        // "SearchWeb" is WebKit's private identifier; if Apple renames it this
        // simply matches nothing and the item keeps its default behavior.
        for item in menu.items where item.identifier?.rawValue.contains("SearchWeb") == true {
            item.title = "Search with \(AppSettings.shared.searchEngine.label)"
            item.target = self
            item.action = #selector(aiaiSearchSelection(_:))
        }
    }

    @objc private func aiaiSearchSelection(_ sender: Any?) {
        evaluateJavaScript("window.getSelection().toString()") { [weak self] result, _ in
            let text = (result as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty else { return }
            self?.onSearchSelection?(text)
        }
    }
}

/// Weakly relays page-activity messages back to the tab, so the message
/// handler doesn't retain the tab.
final class ActivityRelay: NSObject, WKScriptMessageHandler {
    weak var tab: BrowserTab?
    func userContentController(_ userContentController: WKUserContentController,
                              didReceive message: WKScriptMessage) {
        tab?.markActive()
    }
}

/// Weakly relays "/destroy"ed selectors back to the tab, so persistence doesn't
/// retain the tab.
final class DestroyRelay: NSObject, WKScriptMessageHandler {
    weak var tab: BrowserTab?
    func userContentController(_ userContentController: WKUserContentController,
                              didReceive message: WKScriptMessage) {
        if let selector = message.body as? String, !selector.isEmpty {
            tab?.recordDestroyed(selector)
        }
    }
}

// MARK: - Navigation

extension BrowserTab: WKNavigationDelegate {

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.shouldPerformDownload {
            decisionHandler(.download)
            return
        }
        // Ai-Ai Player experiment (see AiAiPlayer.swift — easily removable).
        // Back/forward is exempt so the back button can't get trapped in a
        // watch-page → player loop.
        if !bypassPlayer,
           navigationAction.targetFrame?.isMainFrame == true,
           navigationAction.navigationType != .backForward,
           let url = navigationAction.request.url,
           AiAiPlayer.shouldIntercept(url) {
            decisionHandler(.cancel)
            AiAiPlayer.handle(url, in: webView)
            return
        }
        // Pop-up policy: blocked globally unless this site was explicitly
        // granted pop-ups in its per-site settings.
        if navigationAction.targetFrame?.isMainFrame == true,
           let host = navigationAction.request.url?.host {
            let domain = siteHost(host)
            webView.configuration.preferences.javaScriptCanOpenWindowsAutomatically =
                !AppSettings.shared.blockPopups || RememberedSites.allowsPopups(domain)
        }
        // Non-web schemes (mailto:, facetime:, spotify:, …) launch other apps
        // with page-chosen parameters, and any frame can trigger them without
        // a user gesture — so ask first, never open silently.
        if let url = navigationAction.request.url,
           let scheme = url.scheme?.lowercased(),
           !["http", "https", "about", "blob", "data", "file", "javascript"].contains(scheme) {
            decisionHandler(.cancel)
            confirmExternalOpen(url, scheme: scheme)
            return
        }
        // Remembered site = sealed room: a link you *click* to a different
        // site's container opens fresh instead of loading inside this one, so a
        // logged-in site's cookies can't ride along to wherever you go next.
        // (Only user-clicked links — programmatic redirects stay in place so
        // logins and OAuth hops don't break.)
        if AppSettings.shared.isolateTabs,
           navigationAction.navigationType == .linkActivated,
           navigationAction.targetFrame?.isMainFrame == true,
           let url = navigationAction.request.url,
           let manager,
           SiteStores.canonicalRememberedHost(for: url.host) != containerHost {
            decisionHandler(.cancel)
            DispatchQueue.main.async { manager.openRouted(url: url, from: self) }
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(navigationResponse.canShowMIMEType ? .allow : .download)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    // Remembered-site data now lives in a persistent per-site container
    // (SiteStores), so there's nothing to harvest on didFinish. It's just where
    // a remembered site's standing (always-on) skill gets a chance to run.
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // The page loads normally (old content returns); the "let me destroy" pill
        // is derived by the controller via onPageLoaded, and re-clears on tap.
        manager?.onPageLoaded?(self)
        // Judge whether AI can help on this page (same test as the main pill),
        // per tab — drives the purple aye-aye badge in the tabs window.
        webView.evaluateJavaScript("document.body.innerText.slice(0, 1500)") { [weak self] value, _ in
            let text = (value as? String) ?? ""
            self?.aiUsable = PageAI.isAvailable && text.count > 200 && PageAI.languageSupported(text)
        }
        if muteOnLoad {
            // This tab is for the comments, not for watching — so pause AND mute
            // the video, which also stops the ad from autoplaying. The video/ad
            // elements appear after didFinish, so keep at it for a few seconds.
            // (If she wants to watch here, she can just press play afterward.)
            webView.evaluateJavaScript("""
            (function(){var n=0;var i=setInterval(function(){
              document.querySelectorAll('video').forEach(function(v){v.muted=true;v.pause();});
              if(++n>32){clearInterval(i);}
            },250);})()
            """, completionHandler: nil)
        }
    }

    /// Confirmation sheet before a non-web URL leaves the browser. Names the
    /// app that would open when the system knows it, so the user judges the
    /// real target ("Spotify"), not just an opaque scheme.
    private func confirmExternalOpen(_ url: URL, scheme: String) {
        let appName = NSWorkspace.shared.urlForApplication(toOpen: url)
            .map { FileManager.default.displayName(atPath: $0.path) }
        let alert = NSAlert()
        alert.messageText = "Open \(appName ?? "another app")?"
        alert.informativeText = "This page wants to open a \"\(scheme):\" link"
            + (appName.map { " in \($0)" } ?? "") + "."
        alert.addButton(withTitle: "Allow")
        alert.addButton(withTitle: "Cancel")
        let decide: (NSApplication.ModalResponse) -> Void = { response in
            if response == .alertFirstButtonReturn {
                NSWorkspace.shared.open(url)
            }
        }
        if let window = webView.window {
            alert.beginSheetModal(for: window, completionHandler: decide)
        } else {
            decide(alert.runModal())
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let e = error as NSError
        // Ignore cancels and "frame load interrupted" (fires when a download starts).
        if e.code == NSURLErrorCancelled { return }
        if e.domain == "WebKitErrorDomain" && e.code == 102 { return }
        let failedURL = (e.userInfo[NSURLErrorFailingURLStringErrorKey] as? String) ?? ""
        webView.loadHTMLString(StartPage.errorHTML(message: e.localizedDescription, url: failedURL), baseURL: nil)
    }
}

// MARK: - UI delegate (popups, JS dialogs)

extension BrowserTab: WKUIDelegate {

    // target=_blank / window.open → open as a new tab, like the Python createWindow override.
    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let manager else { return nil }
        // In split view this lands in the other pane; otherwise a normal new tab.
        let tab = manager.openLinkTab(configuration: configuration)
        return tab.webView
    }

    func webViewDidClose(_ webView: WKWebView) {
        manager?.close(tab: self)
    }

    // <input type="file"> — WKWebView doesn't show a file dialog on its own;
    // the app must present one.
    func webView(_ webView: WKWebView,
                 runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        if let window = webView.window {
            panel.beginSheetModal(for: window) { response in
                completionHandler(response == .OK ? panel.urls : nil)
            }
        } else {
            completionHandler(panel.runModal() == .OK ? panel.urls : nil)
        }
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = webView.url?.host ?? "This page says"
        alert.informativeText = message
        if let window = webView.window {
            alert.beginSheetModal(for: window) { _ in completionHandler() }
        } else {
            alert.runModal()
            completionHandler()
        }
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = webView.url?.host ?? "This page says"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        if let window = webView.window {
            alert.beginSheetModal(for: window) { response in
                completionHandler(response == .alertFirstButtonReturn)
            }
        } else {
            completionHandler(alert.runModal() == .alertFirstButtonReturn)
        }
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        let alert = NSAlert()
        alert.messageText = webView.url?.host ?? "This page asks"
        alert.informativeText = prompt
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = defaultText ?? ""
        alert.accessoryView = field
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            completionHandler(response == .alertFirstButtonReturn ? field.stringValue : nil)
        }
        if let window = webView.window {
            alert.beginSheetModal(for: window, completionHandler: finish)
        } else {
            finish(alert.runModal())
        }
    }
}

// MARK: - Downloads

extension BrowserTab: WKDownloadDelegate {

    func download(_ download: WKDownload,
                  decideDestinationUsing response: URLResponse,
                  suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first!
        // Leaf name only — a server-crafted filename with "../" must not be
        // able to write outside Downloads.
        let filename = (suggestedFilename as NSString).lastPathComponent
        var dest = dir.appendingPathComponent(filename)
        let base = (filename as NSString).deletingPathExtension
        let ext = (filename as NSString).pathExtension
        var n = 2
        while FileManager.default.fileExists(atPath: dest.path) {
            let name = ext.isEmpty ? "\(base)-\(n)" : "\(base)-\(n).\(ext)"
            dest = dir.appendingPathComponent(name)
            n += 1
        }
        manager?.chrome?.showToast("Downloading \(dest.lastPathComponent)…")
        completionHandler(dest)
    }

    func downloadDidFinish(_ download: WKDownload) {
        manager?.chrome?.showToast("Download finished — saved to Downloads")
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        manager?.chrome?.showToast("Download failed: \(error.localizedDescription)")
    }
}
