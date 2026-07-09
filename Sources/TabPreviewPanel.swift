import SwiftUI

private let panelAccent = Color(red: 0.55, green: 0.42, blue: 1.0)

// MARK: - Contents of the separate vertical tabs window

struct TabsWindowView: View {
    @ObservedObject var chrome: ChromeModel
    @ObservedObject var tabs: TabManager
    private let tick = Timer.publish(every: 5, on: .main, in: .common).autoconnect()
    @State private var now = Date()

    var body: some View {
        ZStack(alignment: .topLeading) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 12) {
                    ForEach(Array(tabs.tabs.enumerated()), id: \.element.id) { index, tab in
                        TabPreviewCard(tab: tab, isCurrent: index == tabs.currentIndex,
                                       select: { tabs.currentIndex = index },
                                       close: { tabs.close(tab: tab) })
                    }
                }
                .padding(14)
                .padding(.top, 26)   // clear the close dot
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                .padding(.leading, 12)
                .padding(.top, 12)
        }
        .ignoresSafeArea()
        .onReceive(tick) { t in
            now = t
            tabs.refreshPanelSnapshots()
        }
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
    let select: () -> Void
    let close: () -> Void
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.06))
                if let snapshot = tab.snapshot {
                    Image(nsImage: snapshot)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(height: 130)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                } else {
                    Image(systemName: "globe")
                        .font(.system(size: 26))
                        .foregroundColor(.white.opacity(0.25))
                        .frame(maxWidth: .infinity, minHeight: 130)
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
            .frame(height: 130)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(isCurrent ? panelAccent : .clear, lineWidth: 2)
            )
            .contentShape(Rectangle())
            .onTapGesture(perform: select)
            .onHover { hovering = $0 }

            Text(tab.pillLabel)
                .font(.system(size: 12))
                .lineLimit(1)
                .foregroundColor(.white.opacity(isCurrent ? 0.95 : 0.7))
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
