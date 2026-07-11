import SwiftUI
import AppKit

// MARK: - Colors

private enum Palette {
    // Same translucent black as the F1 help overlay.
    static let dock = Color.black.opacity(0.78)
    static let inset = Color.white.opacity(0.08)
    static let control = Color.white.opacity(0.14)
    static let pill = Color.white.opacity(0.10)
    static let pillActive = Color.white.opacity(0.28)
    static let accent = Color(red: 0.55, green: 0.42, blue: 1.0)
}

extension View {
    /// The house surface: macOS Liquid Glass, tinted dark so the white
    /// chrome text stays readable over any page.
    func aiaiGlass<S: Shape>(_ shape: S, tint: Double = 0.5) -> some View {
        glassEffect(.regular.tint(Color.black.opacity(tint)), in: shape)
    }
}

// MARK: - Empty frame (a slot with a centered address bar, fills on submit)

struct EmptyPaneView: View {
    let onSubmit: (String) -> Void
    @State private var text = ""

    var body: some View {
        VStack(spacing: 16) {
            if let mascot = mascotNSImage {
                Image(nsImage: mascot).resizable().scaledToFit()
                    .frame(width: 110, height: 110)
                    .opacity(0.9)
            }
            Text("Ai-Ai")
                .font(.system(size: 34, weight: .bold))
                .foregroundColor(Color(white: 0.12))
            TextField("", text: $text,
                      prompt: Text("Search or enter address")
                        .foregroundColor(.white.opacity(0.45)))
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .foregroundColor(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .frame(maxWidth: 320)
                .background(Capsule().fill(Color(white: 0.16)))
                .onSubmit {
                    let t = text
                    text = ""
                    onSubmit(t)
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white)
    }
}

// MARK: - Floating dock (bottom pill bar)

/// The aye-aye mascot PNG, shared by the dock badge and the AI panel.
let mascotNSImage: NSImage? = Bundle.main
    .path(forResource: "aiai-icon", ofType: "png")
    .flatMap { NSImage(contentsOfFile: $0) }

struct DockView: View {
    @ObservedObject var tabs: TabManager
    @ObservedObject var chrome: ChromeModel
    @State private var glowPulse = false

    var body: some View {
        VStack {
            Spacer(minLength: 0)
            if let tab = tabs.currentTab {
                dockBar(for: tab)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Width of the address text at the field's font, plus caret room.
    private func textWidth(_ text: String) -> CGFloat {
        let size = (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)])
        return size.width + 14
    }

    private func dockBar(for tab: BrowserTab) -> some View {
        HStack(spacing: 8) {
            if chrome.aiMode {
                MascotBadge(pulsing: chrome.aiBusy)
            } else {
                NavButtons(tab: tab, chrome: chrome)
            }

            HStack(spacing: 6) {
                // ONE field whose width changes — putting it inside the
                // if/else would give it two SwiftUI identities, and the
                // field would be torn down (losing focus and clearing the
                // pills) the moment the pills appear.
                URLBarField(tab: tab, chrome: chrome)
                    .frame(width: chrome.pathSuggestions.isEmpty
                                ? nil
                                : textWidth(chrome.suggestionRoot ?? ""),
                           height: 20)
                if !chrome.pathSuggestions.isEmpty, let root = chrome.suggestionRoot {
                    ForEach(Array(chrome.pathSuggestions.enumerated()), id: \.element.path) { index, suggestion in
                        SuggestionPill(label: suggestion.name,
                                       color: pillColors[index % pillColors.count],
                                       selected: chrome.suggestionSelection == index) {
                            chrome.suggestionRoot = nil
                            chrome.pathSuggestions = []
                            chrome.suggestionSelection = nil
                            chrome.actions.navigate(root + suggestion.path)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Capsule().fill(Palette.inset))
            .layoutPriority(1)

            // Pills and the /tabs slit show the same thing — never both.
            if !chrome.tabsPanelVisible {
                TabPillRow(tabs: tabs, chrome: chrome)
            }

            RoundButton(symbol: "plus") { chrome.actions.newTab() }
        }
        .padding(.horizontal, 12)
        .frame(height: 52)
        .aiaiGlass(Capsule(), tint: 0.45)
        .shadow(color: Palette.accent.opacity(chrome.aiMode ? (glowPulse ? 0.9 : 0.35) : 0),
                radius: glowPulse ? 18 : 9)
        .overlay(
            Capsule().stroke(Palette.accent.opacity(chrome.aiMode ? (glowPulse ? 0.9 : 0.5) : 0),
                             lineWidth: 1.5)
        )
        .padding(.horizontal, 18)
        .padding(.bottom, 14)
        .offset(y: chrome.chromeVisible ? 0 : 120)
        .animation(.easeOut(duration: 0.28), value: chrome.chromeVisible)
        .onChange(of: chrome.aiMode) { _, on in
            if on {
                withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
                    glowPulse = true
                }
            } else {
                withAnimation(.easeOut(duration: 0.3)) { glowPulse = false }
            }
        }
    }
}

/// Small aye-aye that replaces the nav buttons while in /ai mode.
struct MascotBadge: View {
    let pulsing: Bool
    @State private var bounce = false

    var body: some View {
        Group {
            if let image = mascotNSImage {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: "sparkles").foregroundColor(Palette.accent)
            }
        }
        .frame(width: 32, height: 32)
        .scaleEffect(bounce ? 1.12 : 1.0)
        .onChange(of: pulsing) { _, busy in
            if busy {
                withAnimation(.easeInOut(duration: 0.5).repeatForever(autoreverses: true)) {
                    bounce = true
                }
            } else {
                withAnimation(.easeOut(duration: 0.2)) { bounce = false }
            }
        }
    }
}

struct NavButtons: View {
    @ObservedObject var tab: BrowserTab
    @ObservedObject var chrome: ChromeModel

    var body: some View {
        HStack(spacing: 6) {
            RoundButton(symbol: "chevron.left", enabled: tab.canGoBack) {
                chrome.actions.goBack()
            }
            RoundButton(symbol: "chevron.right", enabled: tab.canGoForward) {
                chrome.actions.goForward()
            }
        }
    }
}

/// Dr. Mario colourway for the path pills — red, yellow, blue, green.
let pillColors: [Color] = [
    Color(red: 1.00, green: 0.45, blue: 0.42),
    Color(red: 1.00, green: 0.84, blue: 0.30),
    Color(red: 0.38, green: 0.62, blue: 1.00),
    Color(red: 0.45, green: 0.82, blue: 0.50),
]

/// A bookmarked destination shown right after the address text, labelled
/// with the bookmark's name ("Sää") rather than its raw path.
struct SuggestionPill: View {
    let label: String
    let color: Color
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Text(label.count > 20 ? String(label.prefix(19)) + "…" : label)
            .font(.system(size: 11, weight: .medium))
            .lineLimit(1)
            .foregroundColor(selected ? .black.opacity(0.8) : color)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(Capsule().fill(selected ? color : color.opacity(0.16)))
            .contentShape(Capsule())
            .onTapGesture(perform: action)
    }
}

struct RoundButton: View {
    let symbol: String
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white.opacity(enabled ? 0.9 : 0.3))
                .frame(width: 30, height: 30)
                .background(Circle().fill(Palette.control))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

// MARK: - Tab pills

struct TabPillRow: View {
    @ObservedObject var tabs: TabManager
    @ObservedObject var chrome: ChromeModel
    @State private var frames: [UUID: CGRect] = [:]
    @State private var draggingID: UUID?
    @State private var dragOffset: CGSize = .zero

    var body: some View {
        // ScrollView restores two-finger scrolling and clips overflow to the
        // dock. Click-drag (reorder) and trackpad scroll don't conflict.
        ScrollView(.horizontal, showsIndicators: false) {
            // Bigger gap between pairs, tiny gap within a pair, so paired
            // sites read as "magnetised" together in split view.
            HStack(spacing: chrome.splitActive ? 12 : 6) {
                if chrome.splitActive {
                    ForEach(Array(stride(from: 0, to: tabs.tabs.count, by: 2)), id: \.self) { start in
                        HStack(spacing: 3) {
                            pill(tabs.tabs[start], index: start)
                            if start + 1 < tabs.tabs.count {
                                pill(tabs.tabs[start + 1], index: start + 1)
                            }
                        }
                        .padding(3)
                        .background(Capsule().fill(.white.opacity(0.05)))
                    }
                } else {
                    ForEach(Array(tabs.tabs.enumerated()), id: \.element.id) { index, tab in
                        pill(tab, index: index)
                    }
                }
            }
            .padding(.vertical, 2)
        }
        .frame(maxWidth: 380)
        .fixedSize(horizontal: true, vertical: false)   // size to content, else collapses to 0
        .coordinateSpace(name: "pills")
        .onPreferenceChange(CardFrameKey.self) { frames = $0 }
    }

    @ViewBuilder
    private func pill(_ tab: BrowserTab, index: Int) -> some View {
        TabPill(tab: tab,
                isActive: index == tabs.currentIndex,
                pairsRight: chrome.splitActive && index % 2 == 1,
                splitMode: chrome.splitActive,
                select: { chrome.actions.selectTab(index) },
                close: { chrome.actions.closeTab(index) })
            .background(GeometryReader { geo in
                Color.clear.preference(key: CardFrameKey.self,
                    value: [tab.id: geo.frame(in: .named("pills"))])
            })
            .offset(draggingID == tab.id ? dragOffset : .zero)
            .zIndex(draggingID == tab.id ? 1 : 0)
            .gesture(pillGesture(tab))
    }

    /// Drag sideways to reorder (re-pair); fling away from the dock to open
    /// the slit. Either way you never need a command.
    private func pillGesture(_ tab: BrowserTab) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .named("pills"))
            .onChanged { value in
                draggingID = tab.id
                dragOffset = value.translation
            }
            .onEnded { value in
                let loc = value.location
                if abs(value.translation.height) > 40 {
                    chrome.tabsPanelVisible = true             // pulled out → slit
                } else if abs(value.translation.width) > 20,
                          let target = frames
                            .filter({ $0.key != tab.id })
                            .min(by: { dist($0.value, loc) < dist($1.value, loc) }) {
                    let after = loc.x > target.value.midX
                    withAnimation(.spring(response: 0.3)) {
                        tabs.moveTab(id: tab.id, target: target.key, after: after)
                    }
                }
                withAnimation(.spring(response: 0.3)) { dragOffset = .zero }
                draggingID = nil
            }
    }
}

struct TabPill: View {
    @ObservedObject var tab: BrowserTab
    let isActive: Bool
    var pairsRight: Bool = false
    var splitMode: Bool = false
    let select: () -> Void
    let close: () -> Void

    private var tint: Color {
        guard splitMode else { return .white }
        return pairsRight ? Color(red: 0.55, green: 0.80, blue: 1.0)   // blue
                          : Color(red: 0.78, green: 0.67, blue: 1.0)   // purple
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(tab.pillLabel)
                .font(.system(size: 12))
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundColor(tint.opacity(isActive ? 1 : 0.55))
                .frame(maxWidth: 100)
                .fixedSize(horizontal: true, vertical: false)

            Image(systemName: "xmark")
                .font(.system(size: 8, weight: .bold))
                .foregroundColor(.white.opacity(0.5))
                .contentShape(Rectangle())
                .onTapGesture(perform: close)
        }
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(Capsule().fill(isActive ? Palette.pillActive : Palette.pill))
        .contentShape(Capsule())
        .onTapGesture(perform: select)
    }
}

// MARK: - Top gradient bar

struct TopBarView: View {
    @ObservedObject var tabs: TabManager
    @ObservedObject var chrome: ChromeModel

    var body: some View {
        VStack(spacing: 0) {
            // Floating Liquid Glass capsule, styled to match the dock —
            // the whole strip is draggable (DraggableHostingView beneath).
            ZStack {
                Color.clear
                if let tab = tabs.currentTab {
                    TitleLabel(tab: tab)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .aiaiGlass(Capsule(), tint: 0.45)
            .padding(.horizontal, 18)
            .padding(.top, 8)
            Spacer(minLength: 0)
        }
        // The hidden titlebar still reports a top safe-area inset, which
        // would push the bar ~28px down — reach the true top edge instead.
        .ignoresSafeArea(edges: .top)
        .offset(y: chrome.chromeVisible ? 0 : -70)
        .animation(.easeOut(duration: 0.25), value: chrome.chromeVisible)
        .allowsHitTesting(false) // dragging is handled by DraggableHostingView
    }
}

struct TitleLabel: View {
    @ObservedObject var tab: BrowserTab

    var body: some View {
        let text = tab.title.isEmpty ? domainOnly(tab.urlString) : tab.title
        if !text.isEmpty {
            Text(text)
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.9))
                .lineLimit(1)
                .padding(.horizontal, 80) // keep clear of the traffic lights
        }
    }
}

// MARK: - Always-on overlay: progress line, toast, help

struct OverlayView: View {
    @ObservedObject var tabs: TabManager
    @ObservedObject var chrome: ChromeModel

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                if let tab = tabs.currentTab {
                    ProgressLine(tab: tab)
                }
                Spacer()
                if let toast = chrome.toast {
                    Text(toast)
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.9))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .aiaiGlass(Capsule(), tint: 0.55)
                        .padding(.bottom, 90)
                        .transition(.opacity)
                }
            }
            if chrome.aiMode && (chrome.aiBusy || !(chrome.aiAnswer ?? "").isEmpty) {
                VStack {
                    Spacer()
                    AIPanel(chrome: chrome)
                        .padding(.bottom, 96)
                }
            }
            if chrome.helpVisible {
                HelpOverlayView()
            }
            if chrome.showLeaveHint {
                VStack {
                    Spacer()
                    HStack(spacing: 10) {
                        if let mascot = mascotNSImage {
                            Image(nsImage: mascot).resizable().scaledToFit()
                                .frame(width: 34, height: 34)
                        }
                        Text("Hey, don't worry! You can get the bars back with ⌘B")
                            .font(.system(size: 13))
                            .foregroundColor(.white.opacity(0.95))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .aiaiGlass(Capsule(), tint: 0.6)
                    .padding(.bottom, 26)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Bookmarks (/bookmark) — flat list, add-and-rename inline

struct BookmarksRootView: View {
    @ObservedObject var chrome: ChromeModel
    @ObservedObject var tabs: TabManager

    var body: some View {
        ZStack {
            if chrome.bookmarksVisible {
                Color.black.opacity(0.35)
                    .contentShape(Rectangle())
                    .onTapGesture { chrome.bookmarksVisible = false }
                BookmarksPanelView(chrome: chrome, tabs: tabs)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct BookmarksPanelView: View {
    @ObservedObject var chrome: ChromeModel
    @ObservedObject var tabs: TabManager
    @State private var items: [Bookmark] = []
    @State private var editingURL: String?
    @State private var draft = ""
    @State private var hoveredURL: String?
    @FocusState private var renameFocused: Bool

    private let purple = Color(red: 0.78, green: 0.67, blue: 1.0)

    var body: some View {
        VStack(spacing: 0) {
            Text("Bookmarks")
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(.white)
                .padding(.top, 20)
                .padding(.bottom, 14)

            if items.isEmpty && editingURL == nil {
                Text("Nothing saved yet.")
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.5))
                    .padding(.bottom, 8)
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 2) {
                        ForEach(items) { item in
                            if editingURL == item.url {
                                renameRow(item)
                            } else {
                                bookmarkRow(item)
                            }
                        }
                    }
                    .padding(.horizontal, 22)
                }
                .frame(maxHeight: 320)
            }

            addButton
                .padding(.top, 12)

            Text("esc to close")
                .font(.system(size: 10, design: .monospaced))
                .foregroundColor(.white.opacity(0.3))
                .padding(.vertical, 12)
        }
        .frame(width: 480)
        .aiaiGlass(RoundedRectangle(cornerRadius: 20), tint: 0.65)
        .onAppear { items = Bookmarks.all }
    }

    private func bookmarkRow(_ item: Bookmark) -> some View {
        HStack(spacing: 8) {
            Text(item.name)
                .font(.system(size: 13))
                .foregroundColor(.white.opacity(0.92))
                .lineLimit(1)
            Spacer(minLength: 12)
            Text(domainOnly(item.url))
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(purple.opacity(0.7))
                .lineLimit(1)
            if hoveredURL == item.url {
                Button("remove") {
                    Bookmarks.remove(url: item.url)
                    items = Bookmarks.all
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.5))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8)
            .fill(Color.white.opacity(hoveredURL == item.url ? 0.08 : 0)))
        .contentShape(Rectangle())
        .onHover { hovering in hoveredURL = hovering ? item.url : (hoveredURL == item.url ? nil : hoveredURL) }
        .onTapGesture {
            chrome.bookmarksVisible = false
            chrome.actions.navigate(item.url)
        }
    }

    private func renameRow(_ item: Bookmark) -> some View {
        TextField("Name this bookmark", text: $draft)
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .foregroundColor(.white)
            .focused($renameFocused)
            .onSubmit {
                Bookmarks.rename(url: item.url, to: draft)
                editingURL = nil
                items = Bookmarks.all
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.12)))
    }

    private var addButton: some View {
        let currentURL = tabs.currentTab?.webView.url?.absoluteString
        let canAdd = currentURL != nil && currentURL != "about:blank"
        return Button {
            addCurrentPage()
        } label: {
            Text("+ add this page")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white.opacity(canAdd ? 0.9 : 0.3))
                .padding(.horizontal, 16)
                .padding(.vertical, 7)
                .background(Capsule().fill(Color.white.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .disabled(!canAdd)
    }

    private func addCurrentPage() {
        guard let tab = tabs.currentTab,
              let url = tab.webView.url?.absoluteString, url != "about:blank" else { return }
        let name = tab.title.isEmpty ? domainOnly(url) : tab.title
        if !Bookmarks.contains(url) {
            Bookmarks.add(name: name, url: url)
            items = Bookmarks.all
        }
        // Drop straight into rename with the title selected.
        draft = name
        editingURL = url
        renameFocused = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            (NSApp.keyWindow?.firstResponder as? NSTextView)?.selectAll(nil)
        }
    }
}

// MARK: - Settings (/settings) — interactive, Leica-style flat list

struct SettingsRootView: View {
    @ObservedObject var chrome: ChromeModel
    @ObservedObject var settings: AppSettings

    var body: some View {
        ZStack {
            if chrome.settingsVisible {
                Color.black.opacity(0.35)
                    .contentShape(Rectangle())
                    .onTapGesture { chrome.settingsVisible = false }
                SettingsPanelView(settings: settings)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One flat scrolling list. No trees, no tabs — the chips up top are just
/// anchors into the same list.
struct SettingsPanelView: View {
    @ObservedObject var settings: AppSettings
    @State private var sites: [String] = []
    @State private var expandedSite: String?
    @State private var expandedPopupsAllowed = false

    private let purple = Color(red: 0.78, green: 0.67, blue: 1.0)

    var body: some View {
        VStack(spacing: 0) {
            Text("Settings")
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(.white)
                .padding(.top, 20)
                .padding(.bottom, 12)

            ScrollViewReader { proxy in
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        chip("Privacy", "privacy", proxy)
                        chip("Sites", "sites", proxy)
                        chip("General", "general", proxy)
                    }
                    .padding(.bottom, 14)

                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 26) {
                            privacySection.id("privacy")
                            sitesSection.id("sites")
                            generalSection.id("general")
                            aboutSection
                        }
                        .padding(.horizontal, 30)
                        .padding(.bottom, 20)
                    }
                }
            }

            Text("esc to close")
                .font(.system(size: 10, design: .monospaced))
                .foregroundColor(.white.opacity(0.3))
                .padding(.vertical, 12)
        }
        .frame(width: 500, height: 560)
        .aiaiGlass(RoundedRectangle(cornerRadius: 20), tint: 0.65)
        .onAppear { sites = RememberedSites.all }
    }

    // MARK: Sections

    private var privacySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            header("PRIVACY")
            toggleRow("Isolate tabs from each other",
                      note: "Each tab gets its own cookies and cache. Applies to new tabs.",
                      isOn: $settings.isolateTabs)
            toggleRow("Block pop-up windows",
                      note: "Individual sites can be allowed below, under Remembered sites.",
                      isOn: $settings.blockPopups)
            toggleRow("Warn about fraudulent websites",
                      note: nil,
                      isOn: $settings.warnFraudulentSites)
            infoRow("Third-party cookies", value: "always blocked")
            footnote("Everything else is wiped when a tab closes or Ai-Ai quits.")
        }
    }

    private var sitesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            header("REMEMBERED SITES")
            if sites.isEmpty {
                Text("None yet. Type /remember on a site to trust it.")
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.6))
            } else {
                ForEach(sites, id: \.self) { site in
                    siteRow(site)
                }
            }
            footnote("Remembered sites stay signed in and work in every tab. Click a site for its own settings.")
        }
    }

    private func siteRow(_ site: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(expandedSite == site ? "▾" : "▸")
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.4))
                Text(site)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundColor(purple)
                Spacer(minLength: 0)
                Button("forget") { forget(site) }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.5))
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if expandedSite == site {
                    expandedSite = nil
                } else {
                    expandedSite = site
                    expandedPopupsAllowed = RememberedSites.allowsPopups(site)
                }
            }

            if expandedSite == site {
                Toggle(isOn: Binding(
                    get: { expandedPopupsAllowed },
                    set: { allowed in
                        expandedPopupsAllowed = allowed
                        RememberedSites.setAllowsPopups(site, allowed)
                    }
                )) {
                    Text("Allow pop-up windows")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.85))
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(Palette.accent)
                .padding(.leading, 18)
                .padding(.bottom, 4)
            }
        }
    }

    private var generalSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            header("GENERAL")
            HStack {
                Text("Search engine")
                    .font(.system(size: 13))
                    .foregroundColor(.white)
                Spacer(minLength: 0)
                HStack(spacing: 10) {
                    cycleButton("‹") { cycleSearchEngine(-1) }
                    Text(settings.searchEngine.label)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundColor(purple)
                        .frame(minWidth: 100)
                    cycleButton("›") { cycleSearchEngine(1) }
                }
            }
            // Ai-Ai Player experiment (see AiAiPlayer.swift — easily removable).
            HStack {
                Text("YouTube videos")
                    .font(.system(size: 13))
                    .foregroundColor(.white)
                Spacer(minLength: 0)
                HStack(spacing: 10) {
                    cycleButton("‹") { cyclePlayerChoice(-1) }
                    Text(settings.playerChoice.label)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundColor(purple)
                        .frame(minWidth: 100)
                    cycleButton("›") { cyclePlayerChoice(1) }
                }
            }
            toggleRow("Ultrawide split view",
                      note: "Show two sites side by side when the window is very wide.",
                      isOn: $settings.ultrawideSplit)
            if settings.ultrawideSplit {
                HStack {
                    Text("Split when wider than")
                        .font(.system(size: 13))
                        .foregroundColor(.white)
                    Spacer(minLength: 0)
                    HStack(spacing: 10) {
                        cycleButton("‹") { cycleSplitRatio(-1) }
                        Text(String(format: "%.1f : 1", settings.splitAspectRatio))
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundColor(purple)
                            .frame(minWidth: 100)
                        cycleButton("›") { cycleSplitRatio(1) }
                    }
                }
            }
        }
    }

    private func cycleSplitRatio(_ direction: Int) {
        let presets: [Double] = [2.0, 2.4, 2.8, 3.2]
        let current = presets.min(by: { abs($0 - settings.splitAspectRatio) < abs($1 - settings.splitAspectRatio) }) ?? 2.4
        guard let index = presets.firstIndex(of: current) else { return }
        let next = (index + direction + presets.count) % presets.count
        settings.splitAspectRatio = presets[next]
    }

    private var aboutSection: some View {
        Text("Ai-Ai Browser 0.7")
            .font(.system(size: 11, design: .monospaced))
            .foregroundColor(.white.opacity(0.35))
            .frame(maxWidth: .infinity)
            .padding(.top, 6)
    }

    // MARK: Pieces

    private func chip(_ label: String, _ anchor: String, _ proxy: ScrollViewProxy) -> some View {
        Button(label) {
            withAnimation { proxy.scrollTo(anchor, anchor: .top) }
        }
        .buttonStyle(.plain)
        .font(.system(size: 11, weight: .semibold))
        .foregroundColor(.white.opacity(0.85))
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Capsule().fill(Color.white.opacity(0.12)))
    }

    private func header(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundColor(.white.opacity(0.4))
    }

    private func toggleRow(_ title: String, note: String?, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundColor(.white)
                if let note {
                    Text(note)
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.45))
                }
            }
        }
        .toggleStyle(.switch)
        .tint(Palette.accent)
    }

    private func infoRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 13))
                .foregroundColor(.white)
            Spacer(minLength: 0)
            Text(value)
                .font(.system(size: 12, design: .monospaced))
                .foregroundColor(.white.opacity(0.5))
        }
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundColor(.white.opacity(0.4))
    }

    private func cycleButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(symbol, action: action)
            .buttonStyle(.plain)
            .font(.system(size: 15, weight: .semibold))
            .foregroundColor(.white.opacity(0.7))
    }

    // MARK: Actions

    private func forget(_ site: String) {
        RememberedSites.remove(site)
        RememberedSites.purgeData(forHost: site, keepingOpenHosts: [])
        sites = RememberedSites.all
    }

    private func cycleSearchEngine(_ direction: Int) {
        let engines = SearchEngine.allCases
        guard let index = engines.firstIndex(of: settings.searchEngine) else { return }
        let next = (index + direction + engines.count) % engines.count
        settings.searchEngine = engines[next]
    }

    private func cyclePlayerChoice(_ direction: Int) {
        let choices = AiAiPlayer.Choice.allCases
        guard let index = choices.firstIndex(of: settings.playerChoice) else { return }
        let next = (index + direction + choices.count) % choices.count
        settings.playerChoice = choices[next]
    }
}

// MARK: - AI answer panel (floats above the dock in /ai mode)

struct AIPanel: View {
    @ObservedObject var chrome: ChromeModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if let image = mascotNSImage {
                    Image(nsImage: image).resizable().scaledToFit()
                        .frame(width: 22, height: 22)
                }
                Text("Ai-Ai")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)
                if chrome.aiBusy {
                    Text("thinking…")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.5))
                }
                Spacer(minLength: 0)
                Text("esc to close")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.white.opacity(0.35))
            }
            if let answer = chrome.aiAnswer, !answer.isEmpty {
                Text(answer)
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.92))
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(28)
            }
        }
        .padding(18)
        .frame(width: 560)
        .aiaiGlass(RoundedRectangle(cornerRadius: 18), tint: 0.6)
        .transition(.opacity)
    }
}

struct ProgressLine: View {
    @ObservedObject var tab: BrowserTab

    var body: some View {
        GeometryReader { geo in
            if tab.isLoading {
                Rectangle()
                    .fill(Palette.accent)
                    .frame(width: geo.size.width * max(tab.progress, 0.05), height: 2)
                    .animation(.easeOut(duration: 0.2), value: tab.progress)
            }
        }
        .frame(height: 2)
    }
}

// MARK: - Help overlay (F1)

struct HelpOverlayView: View {
    static let shortcuts: [(String, String)] = [
        ("⌘ B", "Toolbar — type, hit ⏎"),
        ("⌘ T", "New tab"),
        ("⌘ W", "Close tab"),
        ("⌘ R", "Reload page"),
        ("⌘ F", "Find in page"),
        ("/ai", "Ask AI about this page"),
        ("/remember", "Let this site keep you signed in"),
        ("/forget", "Wipe this site again"),
        ("/bookmark", "Your bookmarks"),
        ("/tabs", "Preview & jump between tabs"),
        ("/pause", "Stop this tab from rotting"),
        ("/resume", "Let this tab rot again"),
        ("/settings", "What Ai-Ai remembers"),
        ("/help", "This help"),
        ("⌃ Tab", "Next tab"),
        ("⌃⇧ Tab", "Previous tab"),
        ("⌘⌥ ← →", "Back / Forward (or swipe)"),
        ("⌘ + − 0", "Zoom in / out / reset"),
        ("F1", "Toggle this help"),
        ("⌘ Q", "Quit"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            Text("Keyboard Shortcuts")
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(.white)
                .padding(.top, 22)
                .padding(.bottom, 16)

            ForEach(Self.shortcuts, id: \.0) { key, description in
                HStack {
                    Text(key)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundColor(Color(red: 0.78, green: 0.67, blue: 1.0))
                        .frame(width: 130, alignment: .leading)
                    Text(description)
                        .font(.system(size: 13))
                        .foregroundColor(.white.opacity(0.6))
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 30)
                .padding(.vertical, 6)
            }
            Spacer().frame(height: 20)
        }
        .frame(width: 420)
        .aiaiGlass(RoundedRectangle(cornerRadius: 20), tint: 0.6)
    }
}
