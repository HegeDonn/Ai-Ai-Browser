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

    weak var manager: TabManager?
    private var observations: [NSKeyValueObservation] = []

    init(configuration: WKWebViewConfiguration, manager: TabManager) {
        self.webView = WKWebView(frame: .zero, configuration: configuration)
        self.manager = manager
        super.init()

        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        webView.isInspectable = true

        observations = [
            webView.observe(\.title) { [weak self] wv, _ in
                self?.title = wv.title ?? ""
            },
            webView.observe(\.url) { [weak self] wv, _ in
                self?.urlString = wv.url?.absoluteString ?? ""
                self?.manager?.sessionChanged()
                // Ai-Ai Player experiment: YouTube swaps videos via pushState
                // (no full navigation), so also watch URL changes.
                AiAiPlayer.spaNavigated(to: wv.url, in: wv)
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

    func load(_ url: URL) {
        webView.load(URLRequest(url: url))
    }

    func loadStartPage() {
        webView.loadHTMLString(StartPage.html(), baseURL: nil)
        title = "Ai-Ai"
    }

    var isStartPage: Bool {
        webView.url == nil || webView.url?.absoluteString == "about:blank"
    }

    /// Short label for the tab pill.
    var pillLabel: String {
        if isStartPage { return "New Tab" }
        if !title.isEmpty { return title }
        let d = domainOnly(urlString)
        return d.isEmpty ? "New Tab" : d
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
        if navigationAction.targetFrame?.isMainFrame == true,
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
            let domain = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            webView.configuration.preferences.javaScriptCanOpenWindowsAutomatically =
                !AppSettings.shared.blockPopups || RememberedSites.allowsPopups(domain)
        }
        // Hand non-web schemes (mailto:, facetime:, spotify:, …) to the system.
        if let url = navigationAction.request.url,
           let scheme = url.scheme?.lowercased(),
           !["http", "https", "about", "blob", "data", "file", "javascript"].contains(scheme) {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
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

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // Save fresh remembered-site cookies (e.g. after a login) back to
        // the vault so other tabs and future launches get them.
        guard AppSettings.shared.isolateTabs, let host = webView.url?.host else { return }
        let domain = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        if RememberedSites.isRemembered(domain) {
            CookieVault.harvest(from: webView.configuration.websiteDataStore)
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
        let tab = manager.newTab(url: nil, configuration: configuration, select: true)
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
        var dest = dir.appendingPathComponent(suggestedFilename)
        let base = (suggestedFilename as NSString).deletingPathExtension
        let ext = (suggestedFilename as NSString).pathExtension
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
