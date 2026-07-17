import SwiftUI

private let panelAccent = Color(red: 0.55, green: 0.42, blue: 1.0)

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
                DetachedDockBar(tab: tab, tabs: tabs, chrome: chrome)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
            }
        }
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
            // Same Liquid Glass as the address bar — here it blurs the
            // desktop behind the floating window for real.
            .glassEffect(.regular.tint(.black.opacity(0.4)), in: Rectangle())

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
                       close: { tabs.close(tab: tab) })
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

/// The detached chrome: a compact address bar living at the bottom of the
/// tabs window while chromeDetached is on. Same field, nav buttons and AI
/// chip as the main dock, squeezed for a narrow panel. The return button
/// sends the bar back to the browser window.
struct DetachedDockBar: View {
    @ObservedObject var tab: BrowserTab
    @ObservedObject var tabs: TabManager
    @ObservedObject var chrome: ChromeModel

    var body: some View {
        HStack(spacing: 6) {
            NavButtons(tab: tab, chrome: chrome)
            HStack(spacing: 6) {
                URLBarField(tab: tab, chrome: chrome)
                    .frame(height: 20)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().fill(Palette.inset))
            .overlay(alignment: .trailing) {
                if !chrome.aiMode, !chrome.urlBarEditing, chrome.pathSuggestions.isEmpty,
                   chrome.standingReady || chrome.standingPaused
                       || (chrome.aiAvailable && chrome.pageAIUsable) {
                    AIInvite(chrome: chrome)
                        .padding(.trailing, 6)
                }
            }
            // Send the bar home to the browser window.
            Button { chrome.actions.reattachChrome() } label: {
                Image(systemName: "arrow.uturn.left")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white.opacity(0.7))
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.white.opacity(0.1)))
            }
            .buttonStyle(.plain)
            .help("Move the bar back to the browser window")
        }
        .padding(8)
        .aiaiGlass(RoundedRectangle(cornerRadius: 14), tint: 0.45)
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
                .fill(Color(red: 1.0, green: 0.37, blue: 0.34))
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

struct TabPreviewCard: View {
    @ObservedObject var tab: BrowserTab
    let isCurrent: Bool
    /// Right side of a split pair — tinted blue; left side purple.
    var pairsRight: Bool = false
    let select: () -> Void
    let close: () -> Void
    @State private var hovering = false

    private var pairTint: Color {
        pairsRight ? Color(red: 0.55, green: 0.80, blue: 1.0)
                   : Color(red: 0.78, green: 0.67, blue: 1.0)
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

                // Close button appears on hover, top-right.
                if hovering {
                    VStack {
                        HStack {
                            Spacer()
                            Button(action: close) {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 16))
                                    .foregroundColor(.white.opacity(0.85))
                                    .shadow(radius: 2)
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

// MARK: - Pizza clock (per-tab rot indicator, click to pause/resume)

struct PizzaClock: View {
    @ObservedObject var tab: BrowserTab

    var body: some View {
        Button {
            tab.rotPaused.toggle()
            if !tab.rotPaused { tab.markActive() }
        } label: {
            ZStack {
                Circle().fill(.black.opacity(0.55))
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
                Circle().stroke(.white.opacity(0.3), lineWidth: 1)
            }
            .frame(width: 20, height: 20)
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
