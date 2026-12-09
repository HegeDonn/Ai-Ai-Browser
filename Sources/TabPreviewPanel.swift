import SwiftUI

private let panelAccent = Palette.accent

/// Distance from a rect's centre to a point — for nearest-card drop targeting.
func dist(_ rect: CGRect, _ p: CGPoint) -> CGFloat {
    hypot(rect.midX - p.x, rect.midY - p.y)
}

// MARK: - Contents of the separate vertical tabs window

/// Reports each card's frame so the drag can find its drop target.
struct CardFrameKey: PreferenceKey {
    static var defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

struct TabsWindowView: View {
    @ObservedObject var chrome: ChromeModel
    @ObservedObject var tabs: TabManager
    private let tick = Timer.publish(every: 5, on: .main, in: .common).autoconnect()
    @State private var now = Date()
    @State private var frames: [UUID: CGRect] = [:]
    @State private var draggingID: UUID?
    @State private var dragOffset: CGSize = .zero

    private let columns = [GridItem(.flexible(), spacing: 12),
                           GridItem(.flexible(), spacing: 12)]

    var body: some View {
        VStack(spacing: 8) {
            slitContent
            // Experiment: the detached chrome — the address bar docked at the
            // bottom of this window, leaving the browser window completely open.
            if chrome.chromeDetached, let tab = tabs.currentTab {
                DetachedCockpit(tab: tab, tabs: tabs, chrome: chrome)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
            }
        }
        // One continuous Liquid Glass sheet for the whole window — the slit
        // and the cockpit share it, so the cockpit reads as part of the
        // window rather than a separate bar floating below it.
        .glassEffect(.regular.tint(.black.opacity(0.4)), in: Rectangle())
        .ignoresSafeArea()
        .onReceive(tick) { t in
            // The panel is hidden with orderOut, never destroyed, so this
            // timer ticks for the whole session — only do the expensive
            // per-tab snapshot work while the panel is actually visible.
            guard chrome.tabsPanelVisible else { return }
            now = t
            tabs.refreshPanelSnapshots()
        }
    }

    private var slitContent: some View {
        ZStack(alignment: .topLeading) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 10) {
                    if chrome.splitActive {
                        // Each pair is wrapped in one framed group — a little
                        // window holding the two sites shown side by side.
                        ForEach(Array(stride(from: 0, to: tabs.tabs.count, by: 2)), id: \.self) { start in
                            HStack(spacing: 6) {
                                card(tabs.tabs[start], index: start)
                                if start + 1 < tabs.tabs.count {
                                    card(tabs.tabs[start + 1], index: start + 1)
                                } else {
                                    Color.clear.frame(maxWidth: .infinity)
                                }
                            }
                            .padding(6)
                            .background(groupFrame(activePair: activePair(start)))
                        }
                    } else {
                        // Normal mode: one site per row.
                        ForEach(Array(tabs.tabs.enumerated()), id: \.element.id) { index, tab in
                            card(tab, index: index)
                        }
                    }
                }
                .padding(10)
                .padding(.top, 26)   // clear the close dot
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .coordinateSpace(name: "slit")
            .onPreferenceChange(CardFrameKey.self) { frames = $0 }

            // Title bar: close dot at left, playful name centered.
            HStack(spacing: 6) {
                if let mascot = mascotNSImage {
                    Image(nsImage: mascot).resizable().scaledToFit()
                        .frame(width: 15, height: 15)
                }
                Text("Ai-Ai Tabs")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white.opacity(0.55))
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.top, 9)

            CloseDot { chrome.tabsPanelVisible = false }
                .padding(.leading, 20)
                .padding(.top, 12)

            // New-tab affordance mirrored opposite the close dot, tucked into
            // the header's trailing edge so it costs the list no vertical room.
            HStack {
                Spacer()
                NewTabDot { chrome.actions.newTab() }
                    .padding(.trailing, 20)
                    .padding(.top, 12)
            }
        }
    }

    /// One draggable preview card with frame reporting for drop detection.
    @ViewBuilder
    private func card(_ tab: BrowserTab, index: Int) -> some View {
        TabPreviewCard(tab: tab,
                       isCurrent: index == tabs.currentIndex,
                       pairsRight: chrome.splitActive && index % 2 == 1,
                       select: {
                           tabs.currentIndex = index
                           chrome.actions.raiseWindow()   // pop the browser up front
                       },
                       close: { tabs.close(tab: tab) },
                       askAI: {
                           tabs.currentIndex = index
                           chrome.actions.enterAI()
                       })
            .background(GeometryReader { geo in
                Color.clear.preference(key: CardFrameKey.self,
                    value: [tab.id: geo.frame(in: .named("slit"))])
            })
            .offset(draggingID == tab.id ? dragOffset : .zero)
            .zIndex(draggingID == tab.id ? 1 : 0)
            .gesture(reorderGesture(for: tab))
    }

    private func activePair(_ start: Int) -> Bool {
        tabs.currentIndex == start || tabs.currentIndex == start + 1
    }

    private func groupFrame(activePair: Bool) -> some View {
        RoundedRectangle(cornerRadius: 14)
            .fill(.white.opacity(0.05))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(activePair ? panelAccent.opacity(0.7) : .white.opacity(0.12),
                            lineWidth: 1)
            )
    }

    /// Manual drag-to-reorder: lift a card, drop it on another to move it
    /// there. Reordering is what re-pairs the split panes.
    private func reorderGesture(for tab: BrowserTab) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .named("slit"))
            .onChanged { value in
                draggingID = tab.id
                dragOffset = value.translation
            }
            .onEnded { value in
                let moved = hypot(value.translation.width, value.translation.height)
                let loc = value.location
                // Nearest card to where you dropped — forgiving of gaps
                // between the pair frames.
                if moved > 20,
                   let target = frames
                    .filter({ $0.key != tab.id })
                    .min(by: { dist($0.value, loc) < dist($1.value, loc) }) {
                    let f = target.value
                    let after = loc.y > f.midY + 8
                        || (abs(loc.y - f.midY) <= 40 && loc.x > f.midX)
                    withAnimation(.spring(response: 0.3)) {
                        tabs.moveTab(id: tab.id, target: target.key, after: after)
                    }
                }
                draggingID = nil
                dragOffset = .zero
            }
    }
}

/// The detached chrome, redesigned for a narrow, tall window: a stacked
/// cockpit at the bottom of the tabs window. AI output and the skills grid
/// render *here* (not over the page), the address line gets a full row of
/// its own, and back/forward is dropped — swipe gestures and the page cover
/// that. The return button sends the bar home to the browser window.
struct DetachedCockpit: View {
    @ObservedObject var tab: BrowserTab
    @ObservedObject var tabs: TabManager
    @ObservedObject var chrome: ChromeModel

    var body: some View {
        VStack(spacing: 8) {
            if chrome.aiGuardrail {
                guardrailCard.padding(10).background(sectionFrame)
            } else if chrome.aiBusy || !(chrome.aiAnswer ?? "").isEmpty {
                answerCard.padding(10).background(sectionFrame)
            } else if chrome.aiMode {
                skillsGrid.padding(10).background(sectionFrame)
            }
            addressRow
        }
    }

    /// The same framed-group look the tab pairs use, so the cockpit reads as
    /// one more group in the slit, not a foreign widget.
    private var sectionFrame: some View {
        RoundedRectangle(cornerRadius: 14)
            .fill(.white.opacity(0.05))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(.white.opacity(0.12), lineWidth: 1)
            )
    }

    // One full-width line just for the address (plus the picked-skill token
    // and the AI chip, exactly like the main dock's bar).
    private var addressRow: some View {
        HStack(spacing: 6) {
            if chrome.aiMode, let skill = chrome.selectedSkill {
                SelectedSkillToken(name: skill.name, color: skillColor(skill)) {
                    withAnimation(.easeOut(duration: 0.2)) { chrome.selectedSkill = nil }
                    chrome.urlBarFocusToken += 1
                }
            }
            URLBarField(tab: tab, chrome: chrome)
                .frame(height: 20)
            // Row member, not overlay — the URL truncates before the chip.
            if !chrome.aiMode, !chrome.urlBarEditing,
               chrome.standingReady || chrome.standingPaused
                   || (chrome.aiAvailable && chrome.pageAIUsable) {
                AIInvite(chrome: chrome)
            }
            if chrome.agentChatTarget != nil, !chrome.aiMode, !chrome.urlBarEditing {
                AgentChatPill(chrome: chrome)
            }
        }
        .addressCapsule(horizontal: 12)
        .padding(6)
        .background(sectionFrame)
    }

    // Compact skills palette, wrapping to the window's width.
    private var skillsGrid: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("skills")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.white.opacity(0.5))
                Spacer()
                Text("esc to leave")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(.white.opacity(0.35))
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 86), spacing: 6, alignment: .leading)],
                      alignment: .leading, spacing: 6) {
                ForEach(Array(chrome.skills.enumerated()), id: \.element.id) { index, skill in
                    SkillChip(skill: skill,
                              color: pillColors[index % pillColors.count],
                              selected: false) {
                        withAnimation(.easeOut(duration: 0.2)) { chrome.selectedSkill = skill }
                        chrome.urlBarFocusToken += 1
                    }
                }
            }
        }
    }

    // The AI's answer, right here in the cockpit — not over the page.
    private var answerCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if let mascot = mascotNSImage {
                    Image(nsImage: mascot).resizable().scaledToFit().frame(width: 16, height: 16)
                }
                Text(chrome.standingActive && !chrome.standingSkillName.isEmpty
                        ? chrome.standingSkillName
                        : (chrome.selectedSkill?.name ?? "Ai-Ai"))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.white)
                if chrome.aiBusy {
                    Text("thinking…")
                        .font(.system(size: 10))
                        .foregroundColor(.white.opacity(0.5))
                }
                Spacer(minLength: 0)
                Button { chrome.actions.closeAI() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(.white.opacity(0.55))
                }
                .buttonStyle(.plain)
            }
            if let answer = chrome.aiAnswer, !answer.isEmpty {
                ScrollView(.vertical, showsIndicators: false) {
                    Text(answer)
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.92))
                        .lineSpacing(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 220)
            }
        }
    }

    // Apple's guardrail block, compact — same honesty, smaller footprint.
    private var guardrailCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Blocked by Apple's on-device safety filter")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.white)
            HStack(spacing: 8) {
                Button { chrome.actions.retryAI() } label: {
                    Text("Retry without flagged words")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.black.opacity(0.85))
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Capsule().fill(Palette.accent))
                }
                .buttonStyle(.plain)
                Button("Give up") { chrome.actions.closeAI() }
                    .buttonStyle(.plain)
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.5))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func skillColor(_ skill: Skill) -> Color {
        if let i = chrome.skills.firstIndex(where: { $0.id == skill.id }) {
            return pillColors[i % pillColors.count]
        }
        return pillColors[0]
    }
}

/// A lone red close dot — like a traffic light's close button, since it's the
/// only control this window needs.
struct CloseDot: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(Palette.close)
                .frame(width: 13, height: 13)
                .overlay(
                    Group {
                        if hovering {
                            Image(systemName: "xmark")
                                .font(.system(size: 7, weight: .bold))
                                .foregroundColor(.black.opacity(0.5))
                        }
                    }
                )
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// A compact "+" dot in the header, sized to match the close dot on the far
/// side. Glassy and quiet until hovered, when the plus brightens — one tap
/// opens a fresh tab.
struct NewTabDot: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(.white.opacity(hovering ? 0.18 : 0.1))
                .frame(width: 13, height: 13)
                .overlay(
                    Image(systemName: "plus")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundColor(.white.opacity(hovering ? 0.9 : 0.55))
                )
                .overlay(Circle().stroke(.white.opacity(0.15), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("New tab")
    }
}

struct TabPreviewCard: View {
    @ObservedObject var tab: BrowserTab
    let isCurrent: Bool
    /// Right side of a split pair — tinted blue; left side purple.
    var pairsRight: Bool = false
    let select: () -> Void
    let close: () -> Void
    var askAI: () -> Void = {}
    @State private var hovering = false

    private var pairTint: Color {
        pairsRight ? Palette.pairBlue : Palette.tint
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.06))
                if let snapshot = tab.snapshot {
                    Image(nsImage: snapshot)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(maxWidth: .infinity)
                        .frame(height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                } else {
                    Image(systemName: "globe")
                        .font(.system(size: 22))
                        .foregroundColor(.white.opacity(0.25))
                        .frame(maxWidth: .infinity, minHeight: 72)
                }

                // Player tabs get a "YT" badge top-left: open the full YouTube
                // page (with comments). Handy here since the cockpit's address
                // bar is too small for the pill.
                if tab.isAiAiPlayer, let id = tab.playerVideoID {
                    VStack {
                        HStack {
                            Button { tab.manager?.openYouTubePage(id: id) } label: {
                                Text("YT")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 5).padding(.vertical, 2)
                                    .background(Capsule().fill(Palette.youtubeRed))
                                    .shadow(radius: 2)
                            }
                            .buttonStyle(.plain)
                            .help("Open on YouTube — with comments")
                            .padding(5)
                            Spacer()
                        }
                        Spacer()
                    }
                }

                // Close button appears on hover, top-right.
                if hovering {
                    VStack {
                        HStack {
                            Spacer()
                            Button(action: close) {
                                CornerBadge(fill: .black.opacity(0.55)) {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundColor(.white.opacity(0.9))
                                }
                            }
                            .buttonStyle(.plain)
                            .padding(6)
                        }
                        Spacer()
                    }
                }

                // Pizza clock lives bottom-right.
                if tab.showsRotClock {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            PizzaClock(tab: tab).padding(6)
                        }
                    }
                }

                // Purple aye-aye, bottom-left: shown ONLY when AI is actually
                // available for this page (same test as the main-window pill).
                // Tapping it opens AI for this tab, exactly like the pill.
                if tab.aiUsable, let mascot = mascotNSImage {
                    VStack {
                        Spacer()
                        HStack {
                            Button(action: askAI) {
                                CornerBadge(fill: Palette.accent.opacity(0.92)) {
                                    Image(nsImage: mascot).resizable().scaledToFit().padding(3)
                                }
                            }
                            .buttonStyle(.plain)
                            .help("Ask Ai-Ai about this page")
                            .padding(6)
                            Spacer()
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 72)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(isCurrent ? panelAccent : pairTint.opacity(0.35),
                            lineWidth: isCurrent ? 2 : 1)
            )
            .contentShape(Rectangle())
            .onTapGesture(perform: select)
            .onHover { hovering = $0 }

            Text(tab.pillLabel)
                .font(.system(size: 10))
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundColor(.white.opacity(isCurrent ? 0.95 : 0.7))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// One shared style for every circular corner control on a tab card — the AI
/// mascot, the close button, the pizza clock. Same diameter, stroke and shadow,
/// so they're a consistent family by construction, not by eyeballing. Only the
/// fill and the inner glyph vary.
private struct CornerBadge<Inner: View>: View {
    var fill: Color
    @ViewBuilder var inner: Inner

    var body: some View {
        ZStack {
            Circle().fill(fill)
            inner
            Circle().stroke(.white.opacity(0.3), lineWidth: 1)
        }
        .frame(width: 20, height: 20)
        .shadow(radius: 2)
    }
}

// MARK: - Pizza clock (per-tab rot indicator, click to pause/resume)

struct PizzaClock: View {
    @ObservedObject var tab: BrowserTab

    var body: some View {
        Button {
            tab.rotPaused.toggle()
            if !tab.rotPaused { tab.markActive() }
        } label: {
            CornerBadge(fill: .black.opacity(0.55)) {
                if tab.rotPaused {
                    // Two calm bars — paused, not rotting.
                    HStack(spacing: 2) {
                        Capsule().frame(width: 2.5, height: 8)
                        Capsule().frame(width: 2.5, height: 8)
                    }
                    .foregroundColor(.white.opacity(0.85))
                } else {
                    // A pizza slowly eaten as the tab ages.
                    PieShape(fraction: tab.rotFraction)
                        .fill(Color.white.opacity(0.85))
                        .padding(3.5)
                }
            }
        }
        .buttonStyle(.plain)
        .help(tab.rotPaused ? "Paused — click to let this tab rot again"
                            : "This tab rots when unused — click to pause")
    }
}

/// A wedge from 12 o'clock, clockwise, covering `fraction` of the circle.
struct PieShape: Shape {
    var fraction: Double
    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        var path = Path()
        path.move(to: center)
        path.addArc(center: center, radius: radius,
                    startAngle: .degrees(-90),
                    endAngle: .degrees(-90 + 360 * max(0, min(1, fraction))),
                    clockwise: false)
        path.closeSubpath()
        return path
    }
}
