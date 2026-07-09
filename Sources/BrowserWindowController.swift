import AppKit
import SwiftUI
import WebKit
import Combine

/// NSHostingView that lets you drag the window from the top gradient bar
/// (and double-click it to zoom), like a real titlebar.
final class DraggableHostingView<Content: View>: NSHostingView<Content> {
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            window?.zoom(nil)
        } else {
            window?.performDrag(with: event)
        }
    }
}

/// Container that never intercepts clicks — used for the progress line,
/// toasts, and the help overlay so they sit above the page harmlessly.
final class PassThroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Invisible, always-active drag handle along the top edge of the window,
/// so the window can be moved even while the chrome is hidden. Double-click
/// zooms, like a real titlebar.
final class DragStripView: NSView {
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            window?.zoom(nil)
        } else {
            window?.performDrag(with: event)
        }
    }
}

/// The main (and only) window. Web content fills it edge to edge; all chrome
/// floats above and slides away, mirroring the Python BrowserWindow.
final class BrowserWindowController: NSObject, NSWindowDelegate {
    let window: NSWindow
    let tabManager = TabManager()
    let chrome = ChromeModel()

    private let webContainer = NSView()
    private var topStrip: DraggableHostingView<AnyView>!
    private var dockStrip: NSHostingView<AnyView>!
    private var settingsHost: NSHostingView<AnyView>!
    private var bookmarksHost: NSHostingView<AnyView>!
    private var tabsWindow: NSPanel?
    private var overlayContainer: PassThroughView!
    private var currentWebView: WKWebView?
    private var cancellables = Set<AnyCancellable>()
    private var started = false

    private static let topStripHeight: CGFloat = 56
    private static let dockStripHeight: CGFloat = 96

    override init() {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        super.init()

        configureWindow()
        buildLayout()
        wireActions()
        bind()

        tabManager.chrome = chrome
        if !tabManager.restoreSession() {
            tabManager.newTab()
        }
        started = true

        // Reveal the chrome briefly on launch, like the Python version.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            self?.setChrome(visible: true)
        }

        // Esc closes the help/settings overlays even when the page has focus.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }

            // Cmd+B is reserved: web pages must never steal the browser's
            // core gesture (Instagram, rich-text editors bind it too). The
            // monitor consumes it before WebKit can offer it to the page.
            if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
               event.charactersIgnoringModifiers?.lowercased() == "b" {
                self.toggleChromeAction(nil)
                return nil
            }

            guard event.keyCode == 53 else { return event }
            if self.chrome.helpVisible {
                self.chrome.helpVisible = false
                return nil
            }
            if self.chrome.settingsVisible {
                self.chrome.settingsVisible = false
                return nil
            }
            if self.chrome.bookmarksVisible {
                self.chrome.bookmarksVisible = false
                return nil
            }
            if self.chrome.tabsPanelVisible {
                self.chrome.tabsPanelVisible = false
                return nil
            }
            return event
        }
    }

    func showWindow() {
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: - Window setup

    private func configureWindow() {
        window.title = "Ai-Ai Browser"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.minSize = NSSize(width: 600, height: 400)
        window.backgroundColor = .white
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("AiAiMainWindow")
        setTrafficLights(hidden: true)
    }

    private func setTrafficLights(hidden: Bool) {
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(button)?.isHidden = hidden
        }
        if !hidden { repositionTrafficLights() }
    }

    /// AppKit places the traffic lights for a standard titlebar; ours is a
    /// floating capsule (18pt side margin, 8pt top margin, 40pt tall), so
    /// centre the lights on it. AppKit resets their position on resize —
    /// windowDidResize reapplies.
    private func repositionTrafficLights() {
        guard let close = window.standardWindowButton(.closeButton),
              let frameView = close.superview else { return }
        let capsuleCenterFromTop: CGFloat = 8 + 20
        let leftInset: CGFloat = 18 + 14
        let closeX = close.frame.origin.x
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            guard let button = window.standardWindowButton(type) else { continue }
            let dx = button.frame.origin.x - closeX
            let y = frameView.bounds.height - capsuleCenterFromTop - button.frame.height / 2
            button.setFrameOrigin(NSPoint(x: leftInset + dx, y: y))
        }
    }

    func windowDidResize(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        repositionTrafficLights()
    }

    // The tabs panel's own close button should sync the toggle state.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === tabsWindow {
            chrome.tabsPanelVisible = false
            return false   // hide via orderOut, don't destroy
        }
        return true
    }

    private func buildLayout() {
        guard let content = window.contentView else { return }
        let bounds = content.bounds

        webContainer.frame = bounds
        webContainer.autoresizingMask = [.width, .height]
        content.addSubview(webContainer)

        // Always-available drag zone at the very top edge (16 px), so the
        // window can be moved even when all chrome is hidden.
        let dragStrip = DragStripView(frame: NSRect(x: 0, y: bounds.height - 16,
                                                    width: bounds.width, height: 16))
        dragStrip.autoresizingMask = [.width, .minYMargin]
        content.addSubview(dragStrip)

        // Always-on overlay (progress, toast, help) — never eats clicks.
        overlayContainer = PassThroughView(frame: bounds)
        overlayContainer.autoresizingMask = [.width, .height]
        let overlayHost = NSHostingView(rootView: AnyView(OverlayView(tabs: tabManager, chrome: chrome)))
        overlayHost.frame = overlayContainer.bounds
        overlayHost.autoresizingMask = [.width, .height]
        overlayContainer.addSubview(overlayHost)
        content.addSubview(overlayContainer)

        // Top gradient bar — draggable, hidden with the chrome.
        topStrip = DraggableHostingView(rootView: AnyView(TopBarView(tabs: tabManager, chrome: chrome)))
        topStrip.frame = NSRect(x: 0, y: bounds.height - Self.topStripHeight,
                                width: bounds.width, height: Self.topStripHeight)
        topStrip.autoresizingMask = [.width, .minYMargin]
        topStrip.isHidden = true
        content.addSubview(topStrip)

        // Bottom dock strip.
        dockStrip = NSHostingView(rootView: AnyView(DockView(tabs: tabManager, chrome: chrome)))
        dockStrip.frame = NSRect(x: 0, y: 0, width: bounds.width, height: Self.dockStripHeight)
        dockStrip.autoresizingMask = [.width, .maxYMargin]
        dockStrip.isHidden = true
        content.addSubview(dockStrip)

        // Interactive settings panel (unlike the passthrough overlays, this
        // one takes clicks — it's modal while visible).
        settingsHost = NSHostingView(rootView: AnyView(
            SettingsRootView(chrome: chrome, settings: AppSettings.shared)
        ))
        settingsHost.frame = bounds
        settingsHost.autoresizingMask = [.width, .height]
        settingsHost.isHidden = true
        content.addSubview(settingsHost)

        // Bookmarks panel — interactive, same modal pattern.
        bookmarksHost = NSHostingView(rootView: AnyView(
            BookmarksRootView(chrome: chrome, tabs: tabManager)
        ))
        bookmarksHost.frame = bounds
        bookmarksHost.autoresizingMask = [.width, .height]
        bookmarksHost.isHidden = true
        content.addSubview(bookmarksHost)

    }

    private func wireActions() {
        chrome.actions = ChromeModel.Actions(
            navigate: { [weak self] text in self?.navigate(text) },
            findLive: { [weak self] text in self?.findInPage(text) },
            findNext: { [weak self] text in self?.findInPage(text) },
            exitFind: { [weak self] in self?.exitFindMode() },
            blurURLBar: { [weak self] in self?.focusWebView() },
            goBack: { [weak self] in self?.tabManager.currentTab?.webView.goBack() },
            goForward: { [weak self] in self?.tabManager.currentTab?.webView.goForward() },
            reload: { [weak self] in self?.tabManager.currentTab?.webView.reload() },
            newTab: { [weak self] in self?.newTabAndFocus() },
            closeTab: { [weak self] index in self?.tabManager.close(index: index) },
            selectTab: { [weak self] index in self?.tabManager.currentIndex = index },
            enterAI: { [weak self] in self?.enterAIMode() },
            exitAI: { [weak self] in self?.exitAIMode() },
            askAI: { [weak self] question in self?.askAI(question) }
        )
    }

    private func bind() {
        tabManager.$tabs
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.showCurrentTab() }
            .store(in: &cancellables)
        tabManager.$currentIndex
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.showCurrentTab() }
            .store(in: &cancellables)
        chrome.$settingsVisible
            .receive(on: DispatchQueue.main)
            .sink { [weak self] visible in self?.settingsHost.isHidden = !visible }
            .store(in: &cancellables)
        chrome.$bookmarksVisible
            .receive(on: DispatchQueue.main)
            .sink { [weak self] visible in self?.bookmarksHost.isHidden = !visible }
            .store(in: &cancellables)
        chrome.$tabsPanelVisible
            .receive(on: DispatchQueue.main)
            .sink { [weak self] visible in self?.setTabsWindow(visible: visible) }
            .store(in: &cancellables)
        AppSettings.shared.onChange = { [weak self] in
            self?.tabManager.applyPreferences()
        }
        tabManager.startRotTimer()
    }

    private func showCurrentTab() {
        guard let tab = tabManager.currentTab else {
            if started { window.close() }
            return
        }
        guard currentWebView !== tab.webView else { return }

        // Snapshot the tab we're leaving while it's still rendered, so its
        // preview card is up to date.
        if let leaving = tabManager.tabs.first(where: { $0.webView === currentWebView }) {
            leaving.refreshSnapshot()
        }
        currentWebView?.removeFromSuperview()
        let webView = tab.webView
        webView.frame = webContainer.bounds
        webView.autoresizingMask = [.width, .height]
        webContainer.addSubview(webView)
        currentWebView = webView

        // Keep keyboard focus sensible: don't steal it from the URL bar.
        if !(window.firstResponder is NSTextView) {
            window.makeFirstResponder(webView)
        }
    }

    // MARK: - Chrome show/hide

    func setChrome(visible: Bool) {
        guard chrome.chromeVisible != visible else { return }
        if visible {
            topStrip.isHidden = false
            dockStrip.isHidden = false
            setTrafficLights(hidden: false)
            // One runloop turn so SwiftUI animates from the hidden offset.
            DispatchQueue.main.async { [weak self] in
                self?.chrome.chromeVisible = true
            }
        } else {
            chrome.chromeVisible = false
            setTrafficLights(hidden: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) { [weak self] in
                guard let self, !self.chrome.chromeVisible else { return }
                self.topStrip.isHidden = true
                self.dockStrip.isHidden = true
            }
        }
    }

    func toggleChrome() {
        setChrome(visible: !chrome.chromeVisible)
    }

    // MARK: - Tabs window (/tabs) — a separate narrow vertical panel

    private func setTabsWindow(visible: Bool) {
        if visible {
            let panel = tabsWindow ?? makeTabsWindow()
            tabsWindow = panel
            positionTabsWindow(panel)
            tabManager.refreshPanelSnapshots()
            panel.orderFront(nil)
        } else {
            tabsWindow?.orderOut(nil)
        }
    }

    private func makeTabsWindow() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 260, height: 640),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.level = .floating
        // Follow across Spaces / desktops, and float over fullscreen windows,
        // so the slit is always where the browser is.
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.minSize = NSSize(width: 200, height: 300)
        // The window's own controls do nothing useful here — the red close
        // dot in the SwiftUI content replaces them.
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(button)?.isHidden = true
        }
        let host = NSHostingView(rootView: AnyView(TabsWindowView(chrome: chrome, tabs: tabManager)))
        host.frame = panel.contentView!.bounds
        host.autoresizingMask = [.width, .height]
        panel.contentView?.addSubview(host)
        return panel
    }

    /// Park it just right of the main window (or left if that's offscreen).
    private func positionTabsWindow(_ panel: NSPanel) {
        let main = window.frame
        let width: CGFloat = 260
        let height = min(main.height - 40, 720)
        var x = main.maxX + 12
        if let screen = window.screen, x + width > screen.visibleFrame.maxX {
            x = main.minX - width - 12
        }
        let y = main.maxY - height
        panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
    }

    // MARK: - Navigation

    func navigate(_ text: String) {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, let tab = tabManager.currentTab else { return }

        // Address-bar commands. The browser is private by default; /remember
        // is the only way a site's cookies survive a restart.
        if input == "/remember" || input == "/forget" {
            handleRememberCommand(input, tab: tab)
            focusWebView()
            return
        }
        if input == "/help" {
            chrome.settingsVisible = false
            chrome.helpVisible = true
            focusWebView()
            return
        }
        if input == "/settings" {
            chrome.helpVisible = false
            chrome.bookmarksVisible = false
            chrome.settingsVisible = true
            focusWebView()
            return
        }
        if input == "/bookmark" || input == "/bookmarks" {
            chrome.helpVisible = false
            chrome.settingsVisible = false
            chrome.bookmarksVisible = true
            focusWebView()
            return
        }
        if input == "/tabs" {
            chrome.tabsPanelVisible.toggle()
            focusWebView()
            return
        }
        if input == "/pause" {
            tab.rotPaused = true
            chrome.showToast("This tab won't rot — it'll stay until you close it")
            focusWebView()
            return
        }
        if input == "/resume" {
            tab.rotPaused = false
            tab.markActive()
            chrome.showToast("This tab will rot again if left unused")
            focusWebView()
            return
        }

        let url: URL?
        if input.hasPrefix("about:") {
            url = URL(string: input)
        } else if input.contains(".") && !input.contains(" ") {
            let candidate = (input.hasPrefix("http://") || input.hasPrefix("https://"))
                ? input : "https://" + input
            url = URL(string: candidate)
        } else {
            let query = input.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? input
            url = URL(string: AppSettings.shared.searchEngine.queryURL(for: query))
        }
        guard let url else { return }

        tab.load(url)
        focusWebView()

        // Auto-hide the chrome shortly after navigating, like the original.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, !self.chrome.findMode else { return }
            self.setChrome(visible: false)
        }
    }

    private func handleRememberCommand(_ command: String, tab: BrowserTab) {
        guard let host = tab.webView.url?.host, !host.isEmpty else {
            chrome.showToast("Nothing to remember on this page")
            return
        }
        let domain = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        if command == "/remember" {
            RememberedSites.add(domain)
            // Save this tab's cookies immediately so the login sticks.
            if AppSettings.shared.isolateTabs {
                CookieVault.harvest(from: tab.webView.configuration.websiteDataStore)
            }
            chrome.showToast("Remembered — \(domain) can now keep you signed in")
        } else {
            if RememberedSites.remove(domain) {
                chrome.showToast("Forgotten — \(domain) will be wiped like everything else")
            } else {
                chrome.showToast("\(domain) wasn't remembered anyway")
            }
        }
    }

    private func focusWebView() {
        if let webView = currentWebView {
            window.makeFirstResponder(webView)
        } else {
            window.makeFirstResponder(nil)
        }
    }

    private func newTabAndFocus() {
        tabManager.newTab()
        focusURLBar()
    }

    private func focusURLBar() {
        setChrome(visible: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            self?.chrome.urlBarFocusToken += 1
        }
    }

    // MARK: - Find in page

    private func enterFindMode() {
        chrome.findMode = true
        focusURLBar()
    }

    private func findInPage(_ text: String) {
        guard let webView = tabManager.currentTab?.webView else { return }
        guard !text.isEmpty else {
            clearFindHighlight()
            return
        }
        let config = WKFindConfiguration()
        config.wraps = true
        config.caseSensitive = false
        webView.find(text, configuration: config) { _ in }
    }

    private func exitFindMode() {
        chrome.findMode = false
        clearFindHighlight()
    }

    private func clearFindHighlight() {
        tabManager.currentTab?.webView
            .evaluateJavaScript("window.getSelection().removeAllRanges()", completionHandler: nil)
    }

    // MARK: - "/ai" mode (on-device page Q&A)

    private func enterAIMode() {
        chrome.findMode = false
        chrome.aiMode = true
        chrome.aiAnswer = nil
    }

    private func exitAIMode() {
        chrome.aiMode = false
        chrome.aiBusy = false
        chrome.aiAnswer = nil
    }

    private func askAI(_ question: String) {
        guard let tab = tabManager.currentTab else { return }
        chrome.aiBusy = true
        chrome.aiAnswer = ""
        tab.webView.evaluateJavaScript("document.body.innerText") { [weak self] result, _ in
            guard let self else { return }
            let pageText = (result as? String) ?? ""
            PageAI.ask(
                question: question,
                pageTitle: tab.title,
                pageText: pageText,
                onUpdate: { [weak self] partial in
                    self?.chrome.aiAnswer = partial
                },
                onDone: { [weak self] in
                    self?.chrome.aiBusy = false
                }
            )
        }
    }

    // MARK: - Menu actions

    @objc func newTabAction(_ sender: Any?) { newTabAndFocus() }

    @objc func closeTabAction(_ sender: Any?) {
        tabManager.close(index: tabManager.currentIndex)
    }

    @objc func reloadAction(_ sender: Any?) {
        tabManager.currentTab?.webView.reload()
    }

    @objc func findAction(_ sender: Any?) { enterFindMode() }

    // Cmd+B: one shortcut for the toolbar. Showing it puts the cursor in the
    // address bar ready to type; pressing again hides it and returns focus
    // to the page.
    @objc func toggleChromeAction(_ sender: Any?) {
        if chrome.chromeVisible {
            if chrome.findMode { exitFindMode() }
            setChrome(visible: false)
            focusWebView()
        } else {
            chrome.findMode = false
            focusURLBar()
        }
    }

    @objc func toggleHelpAction(_ sender: Any?) {
        chrome.settingsVisible = false
        chrome.helpVisible.toggle()
    }

    @objc func backAction(_ sender: Any?) {
        tabManager.currentTab?.webView.goBack()
    }

    @objc func forwardAction(_ sender: Any?) {
        tabManager.currentTab?.webView.goForward()
    }

    @objc func nextTabAction(_ sender: Any?) { tabManager.nextTab() }

    @objc func previousTabAction(_ sender: Any?) { tabManager.previousTab() }

    @objc func zoomInAction(_ sender: Any?) { adjustZoom(by: 0.1) }

    @objc func zoomOutAction(_ sender: Any?) { adjustZoom(by: -0.1) }

    @objc func actualSizeAction(_ sender: Any?) {
        tabManager.currentTab?.webView.pageZoom = 1.0
    }

    @objc func toggleFullScreenAction(_ sender: Any?) {
        window.toggleFullScreen(nil)
    }

    private func adjustZoom(by delta: CGFloat) {
        guard let webView = tabManager.currentTab?.webView else { return }
        webView.pageZoom = min(max(webView.pageZoom + delta, 0.5), 3.0)
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        tabManager.saveSession()
    }
}
