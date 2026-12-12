import AppKit
import SwiftUI
import WebKit
import Combine

/// The Esc key's hardware code (AppKit has no named constant for it).
private let escKeyCode: UInt16 = 53
private let tabKeyCode: UInt16 = 48
private let leftArrowKeyCode: UInt16 = 123
private let rightArrowKeyCode: UInt16 = 124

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

/// Hosting view for the grabber knob: a plain click toggles the chrome, but a
/// real drag tracks the mouse to its drop point so the knob can be dropped on
/// the Ai-Ai Tabs window (detaching the chrome there). AppKit-level, because
/// SwiftUI gestures can't see past their own window.
final class DraggableKnobView<Content: View>: NSHostingView<Content> {
    var onClick: () -> Void = {}
    var onDrop: (NSPoint) -> Void = { _ in }   // screen coordinates
    private var dragged = false

    override func mouseDown(with event: NSEvent) {
        dragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        if !dragged, max(abs(event.deltaX), abs(event.deltaY)) > 2 {
            dragged = true
            NSCursor.closedHand.push()
        }
    }

    override func mouseUp(with event: NSEvent) {
        if dragged {
            NSCursor.pop()
            if let window {
                let screenPoint = window.convertPoint(toScreen: event.locationInWindow)
                onDrop(screenPoint)
            }
        } else {
            onClick()
        }
        dragged = false
    }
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
    private var skillsHost: NSHostingView<AnyView>!
    private var helpHost: NSHostingView<AnyView>!
    private var paletteHost: NSHostingView<AnyView>!
    private var agentChatHost: NSHostingView<AnyView>!
    private var mcpBannerHost: NSHostingView<AnyView>!
    private var knobHost: DraggableKnobView<AnyView>!
    private var tabsWindow: NSPanel?
    private var overlayContainer: PassThroughView!
    private var currentWebView: WKWebView?
    private var cancellables = Set<AnyCancellable>()
    private var started = false

    // Ai-Ai Player immersion: hide the chrome a few seconds into a video (no
    // reveal-on-move — that would collide with YouTube's own bottom controls;
    // the grabber or Cmd+B brings it back).
    private var playerHideWork: DispatchWorkItem?
    private var playerAutoHid = false

    // Ultrawide split view (stage 1): two panes side by side.
    private enum Side { case left, right }
    private var splitActive = false
    private var leftIndex = 0
    private var rightIndex = 1
    private var focusedSide: Side = .left
    private lazy var leftPane = Self.makePaneContainer()
    private lazy var rightPane = Self.makePaneContainer()
    /// A pane narrower than this (in points) gets zoomed out so sites still
    /// see a desktop-width layout.
    private let splitZoomTarget: CGFloat = 1100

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
        chrome.skills = Skills.load()
        chrome.aiAvailable = PageAI.isAvailable
        tabManager.onPageLoaded = { [weak self] tab in
            self?.runStandingIfNeeded(tab)
            MCPServer.shared.refreshHumanBannerForTab(tab)
            if tab === self?.tabManager.currentTab {
                self?.refreshAIState()
                self?.refreshDestroyPill()
            }
        }
        if !tabManager.restoreSession() {
            tabManager.newTab()
        }
        started = true

        // Reveal the chrome briefly on launch, like the Python version.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            self?.setChrome(visible: true)
            self?.restoreDetachedChromeIfNeeded()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.evaluateSplit()
        }

        // Keep the tabs panel on the browser's Space as Spaces change.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.syncTabsWindowToActiveSpace()
        }

        // Remembered-site data changed (e.g. destroyed elements restored from
        // Settings, or a site forgotten) — re-derive the "let me destroy" pill so
        // it never lingers after its data is gone.
        NotificationCenter.default.addObserver(
            forName: .rememberedSitesChanged, object: nil, queue: .main
        ) { [weak self] _ in
            self?.refreshDestroyPill()
        }

        // In split view, clicking a pane focuses it (global chrome follows).
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self else { return event }
            // Only clicks on the actual page switch panes — not clicks on the
            // chrome (address bar, dock, top bar), which would otherwise flip
            // focus to whichever half the bar happens to sit under.
            let onChrome = self.window.contentView?.hitTest(event.locationInWindow).map(self.isInChrome) ?? false
            if self.splitActive, event.window === self.window, !onChrome {
                let point = self.webContainer.convert(event.locationInWindow, from: nil)
                let side: Side = point.x < self.webContainer.bounds.midX ? .left : .right
                if side != self.focusedSide {
                    self.focusedSide = side
                    let index = side == .left ? self.leftIndex : self.rightIndex
                    self.updateFocusGlow()
                    self.tabManager.currentIndex = index
                }
            }
            return event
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

            // Cmd+D arms "/destroy" — point at annoying elements to poof them.
            if event.window === self.window,
               event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
               event.charactersIgnoringModifiers?.lowercased() == "d" {
                if let tab = self.tabManager.currentTab { self.armDestroy(tab) }
                return nil
            }

            // Ctrl+Tab / Ctrl+Shift+Tab cycle tabs. Handled here because a
            // Tab-key menu equivalent is unreliable — the system eats Tab for
            // focus traversal before the menu ever sees it.
            if event.keyCode == tabKeyCode, event.window === self.window {
                let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                if mods == .control { self.tabManager.nextTab(); return nil }
                if mods == [.control, .shift] { self.tabManager.previousTab(); return nil }
            }

            // Cmd+←/→ = back/forward — but NOT while editing a text field, where
            // those mean line start/end. (Tabs use Cmd+Option+arrow, so no clash;
            // Cmd+[ / Cmd+] also work, via the History menu.)
            if event.window === self.window,
               event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
               !(self.window.firstResponder is NSTextView) {
                if event.keyCode == leftArrowKeyCode {
                    self.tabManager.currentTab?.webView.goBack(); return nil
                }
                if event.keyCode == rightArrowKeyCode {
                    self.tabManager.currentTab?.webView.goForward(); return nil
                }
            }

            guard event.keyCode == escKeyCode else { return event }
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
            if self.chrome.skillsVisible {
                self.chrome.skillsVisible = false
                return nil
            }
            if self.chrome.standingActive {
                self.closeAIDisplay()
                return nil
            }
            if self.chrome.agentChatVisible {
                self.chrome.agentChatVisible = false
                self.focusWebView()
                return nil
            }
            if self.chrome.tabsPanelVisible {
                self.chrome.tabsPanelVisible = false
                return nil
            }
            if self.chrome.mcpPrompt?.kind.isDecision == true {
                MCPServer.shared.userChoseDeny()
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
        evaluateSplit()
    }

    /// Keep the tabs panel on whatever Space the browser is on. When the
    /// active Space changes: show it if the browser is here, hide it if not
    /// (it'll reappear when you return to the browser's Space).
    private func syncTabsWindowToActiveSpace() {
        guard chrome.tabsPanelVisible, let panel = tabsWindow else { return }
        if window.isOnActiveSpace {
            panel.orderFront(nil)   // moveToActiveSpace brings it to this Space
        } else {
            panel.orderOut(nil)
        }
    }

    // MARK: - Ultrawide split view (stage 1)

    private static func makePaneContainer() -> NSView {
        let view = NSView()
        view.wantsLayer = true
        view.layer?.borderWidth = 0
        view.layer?.borderColor = NSColor(Palette.accent).withAlphaComponent(0.9).cgColor
        return view
    }

    /// Decide whether to be split based on the window aspect ratio, then
    /// (re)lay out. Called on resize, tab changes, settings changes, launch.
    func evaluateSplit() {
        let f = window.frame
        let aspect = f.width / max(1, f.height)
        let want = AppSettings.shared.ultrawideSplit
            && aspect >= AppSettings.shared.splitAspectRatio
            && tabManager.tabs.count >= 2
        if want && !splitActive {
            enterSplit()
        } else if !want && splitActive {
            exitSplit()
        } else if splitActive {
            layoutPanes()
        }
    }

    private func enterSplit() {
        guard tabManager.tabs.count >= 2 else { return }
        splitActive = true
        chrome.splitActive = true
        currentWebView?.removeFromSuperview()
        currentWebView = nil
        layoutPanes()
    }

    private func exitSplit() {
        splitActive = false
        chrome.splitActive = false
        for pane in [leftPane, rightPane] {
            pane.subviews.forEach { $0.removeFromSuperview() }
            pane.removeFromSuperview()
        }
        // Restore full zoom on every tab (any could have been zoomed).
        for tab in tabManager.tabs { tab.webView.pageZoom = 1.0 }
        showCurrentTab()
    }

    /// The pair of tabs to show: consecutive by order. currentIndex's pair
    /// starts at the even index; the partner is the next one (if it exists).
    private func splitPair() -> (left: Int, right: Int?) {
        let start = (tabManager.currentIndex / 2) * 2
        let partner = start + 1
        return (start, tabManager.tabs.indices.contains(partner) ? partner : nil)
    }

    private func layoutPanes() {
        guard splitActive else { return }
        let (left, right) = splitPair()
        guard tabManager.tabs.indices.contains(left) else { return }
        leftIndex = left
        rightIndex = right ?? left
        focusedSide = tabManager.currentIndex % 2 == 0 ? .left : .right

        // Always two panes side by side.
        let b = webContainer.bounds
        let gap: CGFloat = 2
        let halfW = (b.width - gap) / 2
        leftPane.frame = NSRect(x: 0, y: 0, width: halfW, height: b.height)
        rightPane.frame = NSRect(x: halfW + gap, y: 0, width: halfW, height: b.height)
        if leftPane.superview == nil { webContainer.addSubview(leftPane) }
        if rightPane.superview == nil { webContainer.addSubview(rightPane) }

        fill(leftPane, slot: left)
        if let right {
            fill(rightPane, slot: right)
        } else {
            // Odd: the missing partner is an empty frame that creates a real
            // tab when you type into it.
            installEmpty(in: rightPane) { [weak self] text in
                self?.fillVirtualSlot(after: left, text: text)
            }
        }
        updateFocusGlow()
    }

    /// Put a tab's web view (or an empty-frame view) into a pane.
    private func fill(_ pane: NSView, slot index: Int) {
        guard tabManager.tabs.indices.contains(index) else { return }
        let tab = tabManager.tabs[index]
        if tab.isEmptyFrame {
            // Capture the tab's stable id, not the numeric slot: tabs can be
            // reordered or closed while the empty pane sits waiting, and the
            // index would then point at whatever tab moved into its place.
            let id = tab.id
            installEmpty(in: pane) { [weak self] text in
                self?.fillSlot(id: id, in: pane, text: text)
            }
        } else {
            install(tab.webView, in: pane)
            tab.webView.pageZoom = min(1.0, pane.bounds.width / splitZoomTarget)
        }
    }

    private func install(_ webView: WKWebView, in pane: NSView) {
        // Clear anything else in the pane (old web view or empty-frame host),
        // or it stays on top and the pane looks unchanged.
        for sub in pane.subviews where sub !== webView {
            sub.removeFromSuperview()
        }
        if webView.superview !== pane {
            webView.removeFromSuperview()
            webView.frame = pane.bounds
            webView.autoresizingMask = [.width, .height]
            pane.addSubview(webView)
        } else {
            webView.frame = pane.bounds
        }
    }

    private func installEmpty(in pane: NSView, onSubmit: @escaping (String) -> Void) {
        pane.subviews.forEach { $0.removeFromSuperview() }
        let host = NSHostingView(rootView: AnyView(EmptyPaneView(onSubmit: onSubmit)))
        host.frame = pane.bounds
        host.autoresizingMask = [.width, .height]
        pane.addSubview(host)
    }

    private func fillSlot(id: UUID, in pane: NSView, text: String) {
        guard let tab = tabManager.tabs.first(where: { $0.id == id }),
              let url = resolveURL(text) else { return }
        tab.load(url)
        // Swap the empty-frame view for the web view right away.
        install(tab.webView, in: pane)
        tab.webView.pageZoom = min(1.0, pane.bounds.width / splitZoomTarget)
    }

    private func fillVirtualSlot(after left: Int, text: String) {
        guard let url = resolveURL(text) else { return }
        tabManager.insertTab(url: url, at: left + 1)
    }

    private func updateFocusGlow() {
        leftPane.layer?.borderWidth = focusedSide == .left ? 2 : 0
        rightPane.layer?.borderWidth = focusedSide == .right ? 2 : 0
    }

    /// currentIndex changed (pane click, slit pick, new tab, reorder): the
    /// pair is derived from it, so just relayout.
    private func syncSplitToCurrent() {
        guard splitActive else { return }
        if tabManager.tabs.count < 2 { exitSplit(); return }
        layoutPanes()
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

        // Always-visible grabber handle beneath the address bar: click to slide
        // the chrome down out of the way, click again to bring it back. Drag it
        // onto the Ai-Ai Tabs window to detach the whole chrome there.
        knobHost = DraggableKnobView(rootView: AnyView(GrabberHandle()))
        knobHost.onClick = { [weak self] in self?.toggleChrome() }
        knobHost.onDrop = { [weak self] screenPoint in self?.handleKnobDrop(at: screenPoint) }
        let knobW: CGFloat = 84, knobH: CGFloat = 22
        knobHost.frame = NSRect(x: (bounds.width - knobW) / 2, y: 0, width: knobW, height: knobH)
        knobHost.autoresizingMask = [.minXMargin, .maxXMargin, .maxYMargin]
        content.addSubview(knobHost)

        // Skills palette — interactive (the overlay layer swallows clicks, so
        // the palette needs its own host). Hidden until AI mode with no skill
        // picked yet; toggled from bind().
        paletteHost = NSHostingView(rootView: AnyView(SkillPaletteHost(chrome: chrome)))
        // Cover everything *above* the dock so the address bar + skill token
        // stay clickable while the palette is up.
        let dockZone: CGFloat = 92
        paletteHost.frame = NSRect(x: 0, y: dockZone, width: bounds.width, height: bounds.height - dockZone)
        paletteHost.autoresizingMask = [.width, .height]
        paletteHost.isHidden = true
        content.addSubview(paletteHost)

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

        // Skills manager (/skills) — view, edit, add, delete.
        skillsHost = NSHostingView(rootView: AnyView(SkillsSettingsView(chrome: chrome)))
        skillsHost.frame = bounds
        skillsHost.autoresizingMask = [.width, .height]
        skillsHost.isHidden = true
        content.addSubview(skillsHost)

        // Help (/help) — interactive now (it has an ask field), so its own host.
        helpHost = NSHostingView(rootView: AnyView(HelpView(chrome: chrome)))
        helpHost.frame = bounds
        helpHost.autoresizingMask = [.width, .height]
        helpHost.isHidden = true
        content.addSubview(helpHost)

        // Companion chat drawer (/antigravity, /claude) — sits above the dock
        // so the address bar and its chat toggle pill stay clickable.
        let chatDockZone: CGFloat = 92
        agentChatHost = NSHostingView(rootView: AnyView(AgentChatHost(chrome: chrome)))
        agentChatHost.frame = NSRect(x: 0, y: chatDockZone, width: bounds.width, height: bounds.height - chatDockZone)
        agentChatHost.autoresizingMask = [.width, .height]
        agentChatHost.isHidden = true
        content.addSubview(agentChatHost)

        // Top-anchored MCP banner (site permission or human sign-in handoff).
        // Sized tightly to the banner area so the page underneath remains
        // completely interactive while the user signs in.
        mcpBannerHost = NSHostingView(rootView: AnyView(MCPBannerView(chrome: chrome)))
        let bannerW: CGFloat = 580, bannerH: CGFloat = 176
        mcpBannerHost.frame = NSRect(x: (bounds.width - bannerW) / 2,
                                     y: bounds.height - bannerH,
                                     width: bannerW,
                                     height: bannerH)
        mcpBannerHost.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin]
        mcpBannerHost.isHidden = true
        content.addSubview(mcpBannerHost)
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
            openInNewTab: { [weak self] raw in
                guard let self, let url = self.resolveURL(raw) else { return }
                self.tabManager.newTab(url: url, select: true)
            },
            closeTab: { [weak self] index in self?.tabManager.close(index: index) },
            selectTab: { [weak self] index in self?.tabManager.currentIndex = index },
            enterAI: { [weak self] in self?.enterAIMode() },
            exitAI: { [weak self] in self?.exitAIMode() },
            askAI: { [weak self] question in self?.askAI(question) },
            raiseWindow: { [weak self] in
                NSApp.activate(ignoringOtherApps: true)
                self?.window.makeKeyAndOrderFront(nil)
            },
            reloadSkills: { [weak self] in self?.chrome.skills = Skills.load() },
            openSkills: { [weak self] in
                self?.exitAIMode()
                self?.chrome.skillsVisible = true
            },
            closeAI: { [weak self] in self?.closeAIDisplay() },
            retryAI: { [weak self] in self?.retryAISanitized() },
            openStanding: { [weak self] in self?.openStandingResult() },
            openPaused: { [weak self] in self?.openStandingBlock() },
            reattachChrome: { [weak self] in self?.setChromeDetached(false) },
            askHelp: { [weak self] question in self?.askHelp(question) },
            openYouTube: { [weak self] in
                guard let self, let id = self.chrome.playerVideoID else { return }
                self.tabManager.openYouTubePage(id: id)
            },
            destroy: { [weak self] in
                guard let self else { return }
                self.tabManager.currentTab?.destroySaved()
                // Nothing left to clear on this view — pill returns on reload.
                self.chrome.destroyAvailable = false
            },
            mcpAllowSession: { MCPServer.shared.userChoseAllowSession() },
            mcpAllowAlways: { MCPServer.shared.userChoseAllowAlways() },
            mcpDeny: { MCPServer.shared.userChoseDeny() },
            mcpHumanContinue: { remember in MCPServer.shared.userChoseHumanContinue(remember: remember) },
            mcpHumanCancel: { MCPServer.shared.userChoseHumanCancel() },
            toggleAgentChat: { [weak self] in self?.toggleAgentChat() },
            toggleAgentPause: { MCPServer.shared.toggleAgentPause() },
            hideAgentChat: { [weak self] in
                self?.chrome.agentChatVisible = false
                self?.focusWebView()
            },
            sendAgentChat: { [weak self] text in
                guard let self else { return }
                let target = self.chrome.agentChatTarget ?? .antigravity
                MCPServer.shared.enqueueUserChatMessage(target: target, text: text)
            },
            clearAgentChat: { MCPServer.shared.clearChatHistory() },
            openCompanionApp: { [weak self] in self?.openCompanionDesktopApp() }
        )
    }

    private func bind() {
        tabManager.$tabs
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                // Closing a tab can make a different tab current without the
                // index number changing, so refresh here too — otherwise the
                // YouTube pill / AI chip get stuck on the closed tab's state.
                self.refreshCurrentTabChrome()
                if self.splitActive { self.evaluateSplit() } else { self.showCurrentTab() }
            }
            .store(in: &cancellables)
        tabManager.$currentIndex
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.refreshCurrentTabChrome()
                if self.splitActive { self.syncSplitToCurrent() } else { self.showCurrentTab() }
            }
            .store(in: &cancellables)
        chrome.$settingsVisible
            .receive(on: DispatchQueue.main)
            .sink { [weak self] visible in self?.settingsHost.isHidden = !visible }
            .store(in: &cancellables)
        chrome.$bookmarksVisible
            .receive(on: DispatchQueue.main)
            .sink { [weak self] visible in self?.bookmarksHost.isHidden = !visible }
            .store(in: &cancellables)
        chrome.$skillsVisible
            .receive(on: DispatchQueue.main)
            .sink { [weak self] visible in self?.skillsHost.isHidden = !visible }
            .store(in: &cancellables)
        chrome.$helpVisible
            .receive(on: DispatchQueue.main)
            .sink { [weak self] visible in
                self?.helpHost.isHidden = !visible
                if !visible {
                    self?.chrome.helpMessages = []
                    self?.chrome.helpBusy = false
                    HelpAI.reset()   // fresh conversation next open
                }
            }
            .store(in: &cancellables)
        chrome.$tabsPanelVisible
            .receive(on: DispatchQueue.main)
            .sink { [weak self] visible in self?.setTabsWindow(visible: visible) }
            .store(in: &cancellables)
        // The palette host now holds every AI surface (palette, answer card,
        // standing peek, guardrail retry), so it's shown whenever any of them
        // is active — and it catches clicks the whole time. When the chrome is
        // detached, all AI surfaces render in the tabs-window cockpit instead,
        // so the page stays untouched.
        Publishers.CombineLatest4(chrome.$aiMode, chrome.$standingActive,
                                  chrome.$aiGuardrail, chrome.$chromeDetached)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] mode, standing, guardrail, detached in
                self?.paletteHost?.isHidden = detached || !(mode || standing || guardrail)
            }
            .store(in: &cancellables)
        // Enter/leave the Ai-Ai Player → schedule or cancel the immersion hide.
        chrome.$playerVideoID
            .receive(on: DispatchQueue.main)
            .sink { [weak self] id in self?.schedulePlayerHide(isPlayer: id != nil) }
            .store(in: &cancellables)
        chrome.$mcpPrompt
            .receive(on: DispatchQueue.main)
            .sink { [weak self] prompt in self?.mcpBannerHost.isHidden = (prompt == nil) }
            .store(in: &cancellables)
        Publishers.CombineLatest(chrome.$agentChatVisible, chrome.$agentChatTarget)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] visible, target in
                self?.agentChatHost.isHidden = !(visible && target != nil)
            }
            .store(in: &cancellables)
        AppSettings.shared.onChange = { [weak self] in
            self?.tabManager.applyPreferences()
            self?.evaluateSplit()
            self?.applyTopBarSetting()
            MCPServer.shared.syncWithSettings()
        }
        tabManager.startRotTimer()
    }

    private func showCurrentTab() {
        if splitActive { return }   // panes are managed by layoutPanes()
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
            // The top capsule (and the traffic lights that sit on it) can be
            // switched off entirely in settings; the dock stays in the main
            // window unless the chrome is detached to the tabs window.
            if AppSettings.shared.showTopBar && !chrome.chromeDetached {
                topStrip.isHidden = false
                setTrafficLights(hidden: false)
            }
            if !chrome.chromeDetached { dockStrip.isHidden = false }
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

    /// Re-apply the top-bar setting to the current chrome state (settings
    /// toggles fire while the chrome may be visible).
    private func applyTopBarSetting() {
        guard chrome.chromeVisible else { return }
        let show = AppSettings.shared.showTopBar && !chrome.chromeDetached
        topStrip.isHidden = !show
        setTrafficLights(hidden: !show)
    }

    func toggleChrome() {
        setChrome(visible: !chrome.chromeVisible)
    }

    /// Walks up from a hit view to tell whether a click landed on the chrome
    /// (dock / top bar) rather than the page — used by the split-focus monitor.
    private func isInChrome(_ view: NSView) -> Bool {
        var v: NSView? = view
        while let current = v {
            if current === dockStrip || current === topStrip
                || current === mcpBannerHost || current === agentChatHost {
                return true
            }
            v = current.superview
        }
        return false
    }

    // MARK: - Tabs window (/tabs) — a separate narrow vertical panel

    private func setTabsWindow(visible: Bool) {
        if visible {
            let panel = tabsWindow ?? makeTabsWindow()
            tabsWindow = panel
            positionTabsWindow(panel)
            tabManager.refreshPanelSnapshots()
            panel.orderFront(nil)   // moveToActiveSpace → opens on the browser's Space
            // The address bar always travels with the tabs: however the window
            // was opened (grabber drag, pill fling, or /tabs), the chrome
            // detaches into the cockpit so there's one consistent end state.
            setChromeDetached(true)
        } else {
            // Never leave the browser with no address bar anywhere: closing
            // the tabs window sends a detached chrome home first.
            if chrome.chromeDetached { setChromeDetached(false) }
            tabsWindow?.orderOut(nil)
        }
    }

    // MARK: - Detachable chrome (experiment): the dock moves to the tabs window

    private static let detachedKey = "chromeDetached"

    /// The grabber was dragged and released. Dropped on the open tabs window:
    /// the chrome moves there. No tabs window open: pulling the hinge out
    /// means "give me the cockpit" — the tabs window opens with the bar in it.
    private func handleKnobDrop(at screenPoint: NSPoint) {
        // Any drop that leaves the browser window means "give me the cockpit":
        // onto the tabs window, or just flung off the bottom edge by muscle
        // memory. The tabs window opens if it wasn't already. Released back
        // inside the browser window → a change of mind, no-op.
        guard !window.frame.contains(screenPoint) else { return }
        if tabsWindow?.isVisible != true {
            chrome.tabsPanelVisible = true   // opens the panel via the sink
        }
        setChromeDetached(true)
    }

    func setChromeDetached(_ detached: Bool) {
        guard chrome.chromeDetached != detached else { return }
        chrome.chromeDetached = detached
        UserDefaults.standard.set(detached, forKey: Self.detachedKey)
        if detached {
            // All the magic lives in the tabs window now — the browser window
            // shows nothing but the page (top bar and lights included).
            dockStrip.isHidden = true
            knobHost.isHidden = true
            topStrip.isHidden = true
            setTrafficLights(hidden: true)
            chrome.showToast("The bar lives in the Ai-Ai Tabs window now")
        } else {
            knobHost.isHidden = false
            if chrome.chromeVisible {
                dockStrip.isHidden = false
                if AppSettings.shared.showTopBar {
                    topStrip.isHidden = false
                    setTrafficLights(hidden: false)
                }
            }
            chrome.showToast("The bar is back in the browser window")
        }
    }

    /// On launch, restore the detached layout if that's how the user left it.
    private func restoreDetachedChromeIfNeeded() {
        guard UserDefaults.standard.bool(forKey: Self.detachedKey) else { return }
        chrome.tabsPanelVisible = true   // opens the panel via the sink
        setChromeDetached(true)
    }

    private func makeTabsWindow() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 560),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        // NOT movable-by-background: that would hijack card drags (reorder).
        // The window still moves by dragging its titlebar strip at the top.
        panel.isMovableByWindowBackground = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.level = .floating
        // Hops to the active Space when ordered front; float over fullscreen.
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        // Don't let it shrink smaller than the two frames + close dot fit.
        panel.minSize = NSSize(width: 240, height: 240)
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
        let width: CGFloat = 240
        let height = min(main.height - 40, 720)
        var x = main.maxX + 12
        if let screen = window.screen, x + width > screen.visibleFrame.maxX {
            x = main.minX - width - 12
        }
        let y = main.maxY - height
        panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
    }

    // MARK: - Navigation

    /// Arm "/destroy" mode on a tab: point at annoying elements to poof them.
    private func armDestroy(_ tab: BrowserTab) {
        tab.webView.evaluateJavaScript("window.AiAiDestroy && AiAiDestroy.arm()", completionHandler: nil)
        chrome.showToast("Destroy mode — click annoying things to poof them · Esc to stop")
        focusWebView()
    }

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
        if input == "/skills" || input == "/skill" {
            chrome.helpVisible = false
            chrome.settingsVisible = false
            chrome.bookmarksVisible = false
            chrome.skillsVisible = true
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
        if input == "/destroy" {
            armDestroy(tab)
            return
        }
        if input == "/mcp" || input.hasPrefix("/mcp ") {
            handleMCPCommand(input)
            focusWebView()
            return
        }
        if let (chatTarget, prompt) = Self.parseCompanionCommand(input) {
            // Release URL bar focus first so the chat card's input field can take focus cleanly.
            window.makeFirstResponder(nil)
            MCPServer.shared.summonChat(target: chatTarget, initialPrompt: prompt)
            return
        }

        guard let url = resolveURL(input) else { return }

        // Route to the store this destination belongs to (a remembered site's
        // own container, or a fresh ephemeral tab) rather than loading it into
        // whatever tab you happened to be on.
        if tabManager.routeIfNeeded(url: url, from: tab) {
            focusWebView()
            return
        }
        tab.load(url)
        // The tab may have been an empty frame whose pane still shows the
        // start view on top — re-lay the panes now that it has content.
        // (The routed path above re-renders via the $tabs publisher; this
        // in-place path fires no publisher, so refresh explicitly.)
        if splitActive { layoutPanes() }
        focusWebView()
    }

    /// Turn address-bar text into a URL: explicit address, or a search.
    func resolveURL(_ text: String) -> URL? {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return nil }
        if input.hasPrefix("about:") {
            return URL(string: input)
        } else if input.contains(".") && !input.contains(" ") {
            let candidate = (input.hasPrefix("http://") || input.hasPrefix("https://"))
                ? input : "https://" + input
            return URL(string: candidate)
        } else {
            // queryURL encodes the raw query itself — pre-encoding here would
            // double-encode it.
            return URL(string: AppSettings.shared.searchEngine.queryURL(for: input))
        }
    }

    private func handleRememberCommand(_ command: String, tab: BrowserTab) {
        guard let host = tab.webView.url?.host, !host.isEmpty else {
            chrome.showToast("Nothing to remember on this page")
            return
        }
        let domain = siteHost(host)
        if command == "/remember" {
            RememberedSites.add(domain)
            // Move this tab into the site's new persistent container: copy the
            // current login cookies across, then reload the same page there so
            // everything from now on (cookies, IndexedDB, localStorage) sticks.
            if AppSettings.shared.isolateTabs, let url = tab.webView.url {
                SiteStores.adoptCookies(forHost: domain,
                                        from: tab.webView.configuration.websiteDataStore) {
                    [weak self] in self?.tabManager.openRouted(url: url, from: tab)
                }
            }
            chrome.showToast("Remembered — \(domain) keeps its login and data from now on")
        } else {
            // Resolve the container owner *before* removing the record — after
            // removal the lookup returns nil, and forgetting from a subdomain
            // (remembered yle.fi, /forget on areena.yle.fi) would miss the
            // container's map key and leak it forever.
            let owner = SiteStores.canonicalRememberedHost(for: domain) ?? domain
            if RememberedSites.remove(domain) {
                SiteStores.forget(host: owner)   // delete its container from disk
                RememberedSites.purgeData(forHost: domain, keepingOpenHosts: [])   // isolation-off mode: default store
                chrome.showToast("Forgotten — \(domain) will be wiped like everything else")
            } else {
                chrome.showToast("\(domain) wasn't remembered anyway")
            }
        }
    }

    private func handleMCPCommand(_ input: String) {
        let arg = input.dropFirst(4).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch arg {
        case "allow-all", "all":
            AppSettings.shared.mcpAccessMode = .allowAll
            chrome.showToast("MCP: Allow all — agents can control any tab")
        case "ask":
            AppSettings.shared.mcpAccessMode = .askRemembered
            chrome.showToast("MCP: Ask per site — signed-in sites ask first")
        case "public", "public-only":
            AppSettings.shared.mcpAccessMode = .publicOnly
            chrome.showToast("MCP: Public only — signed-in sites stay off-limits")
        case "off":
            AppSettings.shared.mcpAccessMode = .off
            chrome.showToast("MCP: Off — external agents disconnected")
        default:
            chrome.helpVisible = false
            chrome.bookmarksVisible = false
            chrome.skillsVisible = false
            chrome.settingsScrollTarget = "mcp"
            chrome.settingsVisible = true
        }
    }

    /// Parses `/antigravity`, `/ag`, or `/claude` followed optionally by a comma
    /// or space and an initial prompt (e.g. `/claude, help me with this`).
    private static func parseCompanionCommand(_ input: String) -> (AgentChatTarget, String?)? {
        let lower = input.lowercased()
        let prefixes: [(String, AgentChatTarget)] = [
            ("/antigravity", .antigravity),
            ("/ag", .antigravity),
            ("/claude", .claude)
        ]
        for (prefix, target) in prefixes {
            guard lower.hasPrefix(prefix) else { continue }
            let rest = String(input.dropFirst(prefix.count))
            if rest.isEmpty {
                return (target, nil)
            }
            // Must be followed by whitespace, comma, or colon — not another word ("/agent…").
            guard let first = rest.first, first == " " || first == "," || first == ":" else {
                continue
            }
            var cleaned = rest
            while let c = cleaned.first, c == " " || c == "," || c == ":" {
                cleaned.removeFirst()
            }
            let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
            return (target, trimmed.isEmpty ? nil : trimmed)
        }
        return nil
    }

    private func toggleAgentChat() {
        if chrome.agentChatVisible {
            chrome.agentChatVisible = false
            focusWebView()
        } else {
            chrome.agentChatUnread = false
            chrome.agentChatVisible = true
        }
    }

    private func openCompanionDesktopApp() {
        let target = chrome.agentChatTarget ?? .antigravity
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("Link to Ai-Ai Browser chat", forType: .string)

        let appPath = target == .antigravity
            ? "/Applications/Antigravity.app"
            : "/Applications/Claude.app"
        let url = URL(fileURLWithPath: appPath)
        if FileManager.default.fileExists(atPath: appPath) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
            chrome.showToast("Copied 'Link to Ai-Ai Browser chat' — paste in \(target.displayName)")
        } else {
            chrome.showToast("Copied 'Link to Ai-Ai Browser chat' to clipboard")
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
        chrome.selectedSkill = nil
        chrome.urlBarFocusToken += 1   // ready to type (or pick a skill)
    }

    private func exitAIMode() {
        chrome.aiMode = false
        chrome.aiBusy = false
        chrome.aiAnswer = nil
        chrome.aiGuardrail = false
        chrome.selectedSkill = nil
    }

    /// The last request, kept so a guardrail block can be retried with the
    /// page text cleaned up.
    private struct AIRequest {
        let title: String
        let question: String
        let skill: String?
        var pageText: String
        let standing: Bool
        /// The tab the page text came from, so a retry never runs another
        /// page's text into the visible card. Weak: a remembered request must
        /// not keep a closed tab alive.
        weak var tab: BrowserTab?
    }
    private var lastAIRequest: AIRequest?

    private func askAI(_ question: String) {
        guard let tab = tabManager.currentTab else { return }
        let skillBody = chrome.selectedSkill?.body
        let title = tab.title
        tab.webView.evaluateJavaScript("document.body.innerText") { [weak self] result, _ in
            let pageText = (result as? String) ?? ""
            self?.runAI(AIRequest(title: title, question: question,
                                  skill: skillBody, pageText: pageText, standing: false,
                                  tab: tab))
        }
    }

    /// Run (or re-run) a request and stream it into the answer card.
    private func runAI(_ request: AIRequest) {
        lastAIRequest = request
        chrome.aiGuardrail = false
        chrome.aiBusy = true
        chrome.aiAnswer = ""
        if request.standing { chrome.standingActive = true } else { chrome.aiMode = true }
        PageAI.ask(
            question: request.question,
            pageTitle: request.title,
            pageText: request.pageText,
            skill: request.skill,
            onUpdate: { [weak self] partial in self?.chrome.aiAnswer = partial },
            onDone: { [weak self] result in
                guard let self else { return }
                self.chrome.aiBusy = false
                if result == .guardrail {
                    self.chrome.aiAnswer = nil
                    self.chrome.aiGuardrail = true
                }
            }
        )
    }

    /// The experiment: mask the words Apple's guardrail likely tripped on and
    /// try the same request again.
    private func retryAISanitized() {
        guard var request = lastAIRequest else { return }
        // The retry re-runs saved page text; if the tab it came from is gone
        // or no longer current, it would paint another page's answer onto the
        // visible card — refuse instead.
        guard let owner = request.tab, owner === tabManager.currentTab else {
            chrome.showToast("That request came from another tab")
            return
        }
        let (cleaned, removed) = SafeText.mask(request.pageText)
        request.pageText = cleaned
        if removed.isEmpty {
            chrome.showToast("Found no obvious trigger words to remove")
        } else {
            chrome.showToast("Retrying without: " + removed.prefix(6).joined(separator: ", ")
                             + (removed.count > 6 ? "…" : ""))
        }
        runAI(request)
    }

    private func askHelp(_ question: String) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !chrome.helpBusy else { return }
        chrome.helpMessages.append(HelpMessage(isUser: true, text: q))
        let assistantIndex = chrome.helpMessages.count
        chrome.helpMessages.append(HelpMessage(isUser: false, text: ""))
        chrome.helpBusy = true
        // Memory lives in HelpAI's persistent session, not passed in here.
        HelpAI.ask(question: q,
                   onUpdate: { [weak self] partial in
                       guard let self,
                             self.chrome.helpMessages.indices.contains(assistantIndex) else { return }
                       self.chrome.helpMessages[assistantIndex].text = partial
                   },
                   onDone: { [weak self] in self?.chrome.helpBusy = false })
    }

    /// Dismiss whichever AI result is showing (typed /ai or a standing task).
    private func closeAIDisplay() {
        chrome.aiMode = false
        chrome.standingActive = false
        chrome.aiBusy = false
        chrome.aiAnswer = nil
        chrome.aiGuardrail = false
        chrome.selectedSkill = nil
    }

    // MARK: - Standing (always-on) skills

    /// After a remembered page loads, quietly run its first standing skill in
    /// the background and stash the result. The address-bar chip then lights up
    /// as "<skill> ready" — no card pops on its own (the "quiet peek").
    private func runStandingIfNeeded(_ tab: BrowserTab) {
        // A new page starts clean, so the chip never carries a previous page's
        // "ready"/"paused" across a same-tab navigation. Done for every load,
        // before the remembered-site check — that early-return was the bug that
        // left "AI paused" showing on unrelated pages.
        let urlString = tab.webView.url?.absoluteString ?? ""
        guard tab.lastStandingURL != urlString else { return }   // already handled
        tab.lastStandingURL = urlString
        tab.standingResult = nil
        tab.standingSkill = nil
        tab.standingBlocked = false

        guard let host = tab.webView.url?.host,
              RememberedSites.isRemembered(host),
              let name = RememberedSites.autoSkills(host).first,
              let skill = chrome.skills.first(where: { $0.name == name }) else { return }

        let title = tab.title
        tab.webView.evaluateJavaScript("document.body.innerText") { [weak self] result, _ in
            guard let self else { return }
            let pageText = (result as? String) ?? ""
            var accumulated = ""
            PageAI.ask(
                question: "", pageTitle: title, pageText: pageText, skill: skill.body,
                onUpdate: { partial in accumulated = partial },
                onDone: { [weak self] outcome in
                    guard let self else { return }
                    let current = self.tabManager.currentTab === tab
                    switch outcome {
                    case .finished where !accumulated.isEmpty:
                        tab.standingResult = accumulated
                        tab.standingSkill = skill.name
                        if current {
                            self.chrome.standingReady = true
                            self.chrome.standingSkillName = skill.name
                        }
                    case .guardrail:
                        // Blocked in the background — surface it as "AI paused",
                        // and keep the request so a retry can be offered.
                        tab.standingBlocked = true
                        tab.standingSkill = skill.name
                        // Don't clobber a guardrail retry the user already has
                        // showing (chrome.aiGuardrail) — that retry belongs to
                        // their /ai request, not this background run.
                        if !self.chrome.aiGuardrail {
                            self.lastAIRequest = AIRequest(title: title, question: "",
                                                           skill: skill.body, pageText: pageText,
                                                           standing: true, tab: tab)
                        }
                        if current {
                            self.chrome.standingPaused = true
                            self.chrome.standingSkillName = skill.name
                        }
                    default:
                        break
                    }
                }
            )
        }
    }

    /// The chip's "AI paused" was clicked — show the guardrail explanation and
    /// retry for the blocked background run.
    private func openStandingBlock() {
        guard let tab = tabManager.currentTab, tab.standingBlocked else { return }
        tab.standingBlocked = false
        chrome.standingPaused = false
        chrome.standingSkillName = tab.standingSkill ?? ""
        chrome.selectedSkill = nil
        chrome.standingActive = true
        chrome.aiBusy = false
        chrome.aiAnswer = nil
        chrome.aiGuardrail = true   // shows the retry panel
    }

    /// Open the background standing result the chip is advertising.
    private func openStandingResult() {
        guard let tab = tabManager.currentTab, let result = tab.standingResult else { return }
        chrome.selectedSkill = nil
        chrome.standingSkillName = tab.standingSkill ?? ""
        chrome.aiGuardrail = false
        chrome.aiBusy = false
        chrome.aiAnswer = result
        chrome.standingActive = true
        chrome.standingReady = false
    }

    /// Recompute what the address-bar AI chip should say for the current tab.
    /// Re-derive every chrome bit that depends on which tab is current — the
    /// host, the YouTube pill, and the AI chip.
    private func refreshCurrentTabChrome() {
        let tab = tabManager.currentTab
        chrome.currentHost = tab?.webView.url?.host ?? ""
        chrome.playerVideoID = (tab?.isAiAiPlayer == true) ? tab?.playerVideoID : nil
        refreshDestroyPill()
        refreshAIState()
    }

    /// The "let me destroy" pill is purely a reflection of the current site's
    /// saved destructions — derive it in one place so it can't drift.
    private func refreshDestroyPill() {
        chrome.destroyAvailable = RememberedSites.hasDestroyed(tabManager.currentTab?.webView.url?.host)
    }

    private func refreshAIState() {
        let tab = tabManager.currentTab
        chrome.aiAvailable = PageAI.isAvailable
        chrome.standingReady = tab?.standingResult != nil
        chrome.standingPaused = tab?.standingBlocked ?? false
        chrome.standingSkillName = tab?.standingSkill ?? ""
        guard let tab else { chrome.pageAIUsable = false; return }
        // Cheap gate, no inference: hide the chip on empty pages, and on pages
        // in a language the model can't handle (Finnish → the Yle "not
        // supported" case). Both checks are free.
        tab.webView.evaluateJavaScript("document.body.innerText.slice(0, 1500)") { [weak self] value, _ in
            guard let self, self.tabManager.currentTab === tab else { return }
            let text = (value as? String) ?? ""
            self.chrome.pageAIUsable = text.count > 200 && PageAI.languageSupported(text)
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

    /// A video is (or isn't) playing in the Ai-Ai Player: hide the chrome after
    /// a few seconds for the full experience, or restore it on leaving.
    private func schedulePlayerHide(isPlayer: Bool) {
        playerHideWork?.cancel()
        guard isPlayer else {
            if playerAutoHid { setChrome(visible: true); playerAutoHid = false }
            return
        }
        guard !chrome.chromeDetached else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.chrome.playerVideoID != nil,
                  self.chrome.chromeVisible, !self.chrome.chromeDetached else { return }
            self.setChrome(visible: false)
            self.playerAutoHid = true
        }
        playerHideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 7, execute: work)
    }

    // Cmd+B: one shortcut for the toolbar. Showing it puts the cursor in the
    // address bar ready to type; pressing again hides it and returns focus
    // to the page.
    @objc func toggleChromeAction(_ sender: Any?) {
        // A manual toggle takes over from the player's auto-hide.
        playerHideWork?.cancel()
        playerAutoHid = false
        // Detached: the bar lives in the tabs window — Cmd+B raises it and
        // puts the cursor in its address field instead of toggling anything.
        if chrome.chromeDetached {
            if let panel = tabsWindow {
                panel.makeKeyAndOrderFront(nil)
                chrome.urlBarFocusToken += 1
            }
            return
        }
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
