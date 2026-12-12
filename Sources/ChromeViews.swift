import SwiftUI
import AppKit

// MARK: - Colors

enum Palette {   // shared with TabPreviewPanel's detached dock bar
    // Same translucent black as the F1 help overlay.
    static let dock = Color.black.opacity(0.78)
    static let inset = Color.white.opacity(0.08)
    static let control = Color.white.opacity(0.14)
    static let pill = Color.white.opacity(0.10)
    static let pillActive = Color.white.opacity(0.28)
    // Brand colors — the single source of truth. Change them here, everywhere follows.
    static let accent = Color(red: 0.55, green: 0.42, blue: 1.0)     // strong purple
    static let tint = Color(red: 0.78, green: 0.67, blue: 1.0)       // lighter purple
    static let pairBlue = Color(red: 0.55, green: 0.80, blue: 1.0)   // split-pane blue
    static let youtubeRed = Color(red: 0.86, green: 0.16, blue: 0.16)
    static let destroy = Color(red: 0.42, green: 0.38, blue: 0.34)   // muted brown
    static let close = Color(red: 1.0, green: 0.37, blue: 0.34)      // red close dot
    static let paused = Color(red: 0.98, green: 0.70, blue: 0.24)    // amber
}

extension View {
    /// The house surface: macOS Liquid Glass, tinted dark so the white
    /// chrome text stays readable over any page.
    func aiaiGlass<S: Shape>(_ shape: S, tint: Double = 0.5) -> some View {
        glassEffect(.regular.tint(Color.black.opacity(tint)), in: shape)
    }

    /// The address-field pill surface — one definition for the main dock bar and
    /// the detached cockpit, so they can't drift apart.
    func addressCapsule(horizontal: CGFloat = 14) -> some View {
        padding(.horizontal, horizontal)
            .padding(.vertical, 7)
            .background(Capsule().fill(Palette.inset))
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

    /// The palette colour assigned to a skill (matches its chip).
    private func skillColor(for skill: Skill) -> Color {
        if let i = chrome.skills.firstIndex(where: { $0.id == skill.id }) {
            return pillColors[i % pillColors.count]
        }
        return pillColors[0]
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
                // The picked skill rides at the head of the bar as a token.
                if chrome.aiMode, let skill = chrome.selectedSkill {
                    SelectedSkillToken(name: skill.name, color: skillColor(for: skill)) {
                        withAnimation(.easeOut(duration: 0.2)) { chrome.selectedSkill = nil }
                        chrome.urlBarFocusToken += 1
                    }
                }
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
                // The AI chip is a row member (not an overlay) so a long URL
                // truncates before it instead of running underneath it.
                if !chrome.aiMode, !chrome.urlBarEditing, chrome.pathSuggestions.isEmpty,
                   chrome.standingReady || chrome.standingPaused
                       || (chrome.aiAvailable && chrome.pageAIUsable) {
                    AIInvite(chrome: chrome)
                }
                // Same spot, same shape as the AI chip: while a video plays in
                // the Ai-Ai Player, open the full YouTube page (with comments).
                if chrome.playerVideoID != nil, !chrome.urlBarEditing {
                    YouTubePill { chrome.actions.openYouTube() }
                }
                // On a remembered site you've curated before, the aye-aye offers
                // to poof more annoyances. Tap re-arms destroy mode.
                if chrome.destroyAvailable, !chrome.urlBarEditing {
                    DestroyPill { chrome.actions.destroy() }
                }
                // Persistent Antigravity / Claude companion chat pill — tap to
                // summon or hide the conversation without losing context.
                if chrome.agentChatTarget != nil, !chrome.aiMode, !chrome.urlBarEditing, chrome.pathSuggestions.isEmpty {
                    AgentChatPill(chrome: chrome)
                }
                // Always visible while an agent acts, so control is never silent.
                // Tap = kill switch (pause all agents), tap again to resume.
                if chrome.drivingAgent != nil || chrome.agentsPaused {
                    AgentDrivingPill(chrome: chrome)
                }
            }
            .addressCapsule()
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
        .padding(.bottom, 24)   // leaves room for the grabber handle below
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

/// The always-visible pull handle beneath the address bar. Click to slide the
/// chrome down out of the way; click again to bring it back; DRAG it onto the
/// Ai-Ai Tabs window to move the whole chrome there. Visual only — clicks and
/// drags are handled by the AppKit hosting view (DraggableKnobView), which can
/// track the mouse across windows.
struct GrabberHandle: View {
    @State private var hovering = false

    var body: some View {
        RoundedRectangle(cornerRadius: 2.5)
            .fill(Color.white.opacity(hovering ? 0.95 : 0.75))
            .frame(width: 34, height: 4)
            .frame(width: 54, height: 15)
            .aiaiGlass(Capsule(), tint: 0.4)
            .frame(width: 84, height: 22)   // generous, forgiving hit area
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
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

/// One shared style for the address-bar pills (AI, YouTube, destroy): an
/// optional icon, an 11pt label, a capsule fill. Only the colour, icon and
/// label vary — so the pills are a consistent family, not three copies.
struct BarPill: View {
    let fill: Color
    var textColor: Color = .white.opacity(0.9)
    var icon: Image? = nil
    var iconSize: CGFloat = 15
    let label: String
    var help: String = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon {
                    icon.resizable().scaledToFit()
                        .frame(width: iconSize, height: iconSize)
                        .foregroundColor(textColor)
                }
                Text(label)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(textColor)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(fill))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// The AI chip in the empty right end of the address bar. Two states:
/// "AI available" (click → palette) or "<skill> ready" when a background
/// always-on task has a result waiting (click → open it). Hidden entirely by
/// the dock when AI can't help this page.
struct AIInvite: View {
    @ObservedObject var chrome: ChromeModel
    @State private var pulse = false

    var body: some View {
        let ready = chrome.standingReady
        let paused = chrome.standingPaused && !ready
        let fill: Color = ready ? Palette.accent
                        : paused ? Palette.paused
                        : Palette.accent.opacity(pulse ? 0.42 : 0.24)
        return BarPill(
            fill: fill,
            textColor: (ready || paused) ? .black.opacity(0.85) : .white.opacity(0.85),
            icon: mascotNSImage.map { Image(nsImage: $0) },
            iconSize: 16,
            label: ready ? "\(chrome.standingSkillName) ready" : paused ? "AI paused" : "AI available",
            help: ready ? "A background skill finished — click to see it"
                  : paused ? "A background skill was blocked — click to check"
                  : "Ai-Ai can help with this page"
        ) {
            if ready { chrome.actions.openStanding() }
            else if paused { chrome.actions.openPaused() }
            else { chrome.actions.enterAI() }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }
}

/// Same shape and place as the AI chip, in a muted YouTube red — while a video
/// plays in the Ai-Ai Player, opens the full YouTube page (with comments).
struct YouTubePill: View {
    let action: () -> Void

    var body: some View {
        BarPill(fill: Palette.youtubeRed.opacity(0.65),
                icon: Image(systemName: "play.rectangle.fill"),
                label: "YouTube",
                help: "Open this video on YouTube — with comments",
                action: action)
    }
}

/// "🐵 let me destroy" — shown on a remembered site that has saved destructions;
/// tapping re-arms destroy mode so you can poof more.
struct DestroyPill: View {
    let action: () -> Void

    var body: some View {
        BarPill(fill: Palette.destroy.opacity(0.75),
                icon: mascotNSImage.map { Image(nsImage: $0) },
                label: "let me destroy",
                help: "Clear the elements you destroyed here before",
                action: action)
    }
}

/// Address-bar pill ("Antigravity chat" / "Claude chat") that hides or summons
/// the persistent companion chat window, glowing when a fresh reply arrives.
struct AgentChatPill: View {
    @ObservedObject var chrome: ChromeModel

    var body: some View {
        if let target = chrome.agentChatTarget {
            let unread = chrome.agentChatUnread && !chrome.agentChatVisible
            let waiting = chrome.agentChatWaiting && !unread
            let open = chrome.agentChatVisible
            let fill: Color = unread ? Palette.accent
                            : waiting ? Palette.paused.opacity(0.72)
                            : open ? Palette.pairBlue.opacity(0.42)
                            : Palette.pairBlue.opacity(0.24)
            let textColor: Color = (unread || waiting) ? .black.opacity(0.86) : .white.opacity(0.92)
            let label = unread ? target.unreadPillLabel
                      : waiting ? "\(target.displayName)…"
                      : target.pillLabel
            BarPill(
                fill: fill,
                textColor: textColor,
                icon: Image(systemName: "bubble.left.and.bubble.right.fill"),
                iconSize: 12,
                label: label,
                help: open ? "Hide \(target.pillLabel)" : "Show \(target.pillLabel)"
            ) {
                chrome.actions.toggleAgentChat()
            }
        }
    }
}

/// "Claude Code is driving" while an MCP agent acts; tap to pause every agent.
struct AgentDrivingPill: View {
    @ObservedObject var chrome: ChromeModel
    @State private var pulse = false

    var body: some View {
        let paused = chrome.agentsPaused
        let name = chrome.drivingAgent ?? "Agent"
        BarPill(
            fill: paused ? Palette.close.opacity(0.85) : Palette.paused.opacity(pulse ? 0.95 : 0.6),
            textColor: .black.opacity(0.86),
            icon: Image(systemName: paused ? "pause.circle.fill" : "cursorarrow.motionlines"),
            iconSize: 13,
            label: paused ? "Agents paused · resume" : "\(name) is driving · pause",
            help: paused ? "Let agents use the browser again" : "Stop all agents from touching your tabs"
        ) {
            chrome.actions.toggleAgentPause()
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true }
        }
    }
}

/// Bottom-anchored wrapper so the palette floats just above the dock inside its
/// full-bounds interactive host.
struct SkillPaletteHost: View {
    @ObservedObject var chrome: ChromeModel

    var body: some View {
        ZStack {
            // Invisible backdrop: keeps the page visible but swallows clicks so
            // they can't fall through to page links. Tap it to leave.
            Color.black.opacity(0.001)
                .contentShape(Rectangle())
                .onTapGesture { chrome.actions.closeAI() }
            VStack {
                Spacer()
                surface.padding(.bottom, 10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var surface: some View {
        if chrome.aiGuardrail {
            GuardrailRetryView(chrome: chrome)
        } else if chrome.aiBusy || !(chrome.aiAnswer ?? "").isEmpty {
            AIPanel(chrome: chrome)
        } else {
            SkillPaletteView(chrome: chrome)
        }
    }
}

/// Shown when Apple's on-device safety guardrail blocked a page: explain it
/// plainly and offer the experimental "retry without flagged words".
struct GuardrailRetryView: View {
    @ObservedObject var chrome: ChromeModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if let mascot = mascotNSImage {
                    Image(nsImage: mascot).resizable().scaledToFit().frame(width: 22, height: 22)
                }
                Text("\(chrome.standingActive && !chrome.standingSkillName.isEmpty ? chrome.standingSkillName : (chrome.selectedSkill?.name ?? "Ai-Ai")) — blocked")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)
                Spacer(minLength: 0)
                Text("esc to close")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.white.opacity(0.35))
            }
            Text("Apple's on-device safety filter flagged this page (topics like death or crime, even in normal news). Nothing left your Mac — this is Apple's model, not us.")
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button { chrome.actions.retryAI() } label: {
                    Text("Try again without flagged words")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.black.opacity(0.85))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Capsule().fill(Palette.accent))
                }
                .buttonStyle(.plain)
                Button("Give up") { chrome.actions.closeAI() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.5))
                Spacer()
            }
        }
        .padding(16)
        .frame(width: 560)
        .aiaiGlass(RoundedRectangle(cornerRadius: 18), tint: 0.6)
        .transition(.opacity)
    }
}

/// The skills palette shown above the dock while in AI mode: pick a chip, then
/// type a task (or just press ↵ to run the skill on this page).
struct SkillPaletteView: View {
    @ObservedObject var chrome: ChromeModel

    var body: some View {
        Group {
            if chrome.selectedSkill == nil {
                pickGrid
            } else {
                actionStrip
            }
        }
        .padding(16)
        .frame(width: 560)
        .aiaiGlass(RoundedRectangle(cornerRadius: 18), tint: 0.6)
        .transition(.opacity)
    }

    // Picking: the grid of skill chips.
    private var pickGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("skills")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white.opacity(0.5))
                Spacer()
                Button("manage") { chrome.actions.openSkills() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.5))
            }
            if chrome.skills.isEmpty {
                Text("No skills yet — “manage” to add one.")
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.5))
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8, alignment: .leading)],
                          alignment: .leading, spacing: 8) {
                    ForEach(Array(chrome.skills.enumerated()), id: \.element.id) { index, skill in
                        SkillChip(skill: skill,
                                  color: pillColors[index % pillColors.count],
                                  selected: false) {
                            // Pick → the skill jumps into the bar as a token and
                            // the palette becomes the run/always strip.
                            withAnimation(.easeOut(duration: 0.2)) {
                                chrome.selectedSkill = skill
                            }
                            chrome.urlBarFocusToken += 1
                        }
                    }
                }
            }
        }
    }

    // Picked: run once, or (on a remembered site) keep it always-on.
    private var actionStrip: some View {
        let remembered = RememberedSites.isRemembered(chrome.currentHost)
        let alwaysOn = chrome.selectedSkill.map {
            RememberedSites.isAutoSkill(chrome.currentHost, skill: $0.name)
        } ?? false
        return HStack(spacing: 10) {
            Text("↵ to run")
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.white.opacity(0.55))
            Spacer()
            Button("view") { chrome.actions.openSkills() }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.55))
            if remembered {
                Button {
                    guard let skill = chrome.selectedSkill else { return }
                    RememberedSites.setAutoSkill(chrome.currentHost, skill: skill.name, on: !alwaysOn)
                    chrome.alwaysTick += 1
                    chrome.showToast(alwaysOn
                        ? "\(skill.name) is no longer always-on here"
                        : "Always on — Ai-Ai runs \(skill.name) on \(chrome.currentHost) each visit")
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: alwaysOn ? "pin.fill" : "pin")
                            .font(.system(size: 10, weight: .bold))
                        Text(alwaysOn ? "always on ✓" : "always on this site")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundColor(alwaysOn ? .black.opacity(0.85) : .white.opacity(0.9))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(alwaysOn ? Palette.accent : Color.white.opacity(0.12)))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// The picked skill, shown as a solid token at the head of the address bar.
/// Tapping the ✕ deselects it and brings the palette back.
struct SelectedSkillToken: View {
    let name: String
    let color: Color
    let clear: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Text(name)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.black.opacity(0.85))
                .lineLimit(1)
            Image(systemName: "xmark")
                .font(.system(size: 8, weight: .bold))
                .foregroundColor(.black.opacity(0.55))
        }
        .padding(.leading, 9)
        .padding(.trailing, 7)
        .padding(.vertical, 4)
        .background(Capsule().fill(color))
        .contentShape(Capsule())
        .onTapGesture(perform: clear)
        .transition(.scale.combined(with: .opacity))
    }
}

struct SkillChip: View {
    let skill: Skill
    let color: Color
    let selected: Bool
    let tap: () -> Void

    var body: some View {
        Text(skill.name)
            .font(.system(size: 12, weight: .medium))
            .lineLimit(1)
            .foregroundColor(selected ? .black.opacity(0.85) : color)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Capsule().fill(selected ? color : color.opacity(0.22)))
            .contentShape(Capsule())
            .onTapGesture(perform: tap)
            .help(skill.when)
    }
}

/// The /skills manager: see, edit, add and delete skills. Skills are plain
/// .md files, so this is really just a friendly editor for that folder.
struct SkillsSettingsView: View {
    @ObservedObject var chrome: ChromeModel
    @State private var editing: Skill?
    @State private var isNew = false
    @State private var draftName = ""
    @State private var draftWhen = ""
    @State private var draftBody = ""

    var body: some View {
        ZStack {
            // Dim backdrop that catches clicks (no fall-through to the page) and
            // closes the panel when you click outside the card.
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { chrome.skillsVisible = false }
            Group {
                if isNew || editing != nil { editor } else { list }
            }
            .frame(width: 540)
            .aiaiGlass(RoundedRectangle(cornerRadius: 20), tint: 0.65)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Skills").font(.system(size: 16, weight: .bold)).foregroundColor(.white)
                Spacer()
                Button { startNew() } label: {
                    Label("new", systemImage: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white.opacity(0.9))
                }.buttonStyle(.plain)
            }
            if chrome.skills.isEmpty {
                Text("No skills yet — “new” to add one.")
                    .font(.system(size: 13)).foregroundColor(.white.opacity(0.5))
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(chrome.skills) { skill in row(skill) }
                    }
                }.frame(maxHeight: 240)
            }

            alwaysOnSection

            Text("stored as .md in Application Support ▸ Ai-Ai ▸ skills · esc to close")
                .font(.system(size: 10, design: .monospaced))
                .foregroundColor(.white.opacity(0.3))
        }
        .padding(20)
    }

    // Every site with an always-on skill, each removable — the one place to see
    // and undo what "always on this site" set up. (Add new ones from a page:
    // /ai → pick a skill → "always on this site".)
    private var alwaysOnSection: some View {
        let tasks = RememberedSites.standingTasks()
        return VStack(alignment: .leading, spacing: 8) {
            if !tasks.isEmpty {
                Divider().overlay(Color.white.opacity(0.12))
                Text("Always-on tasks")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white.opacity(0.5))
                ForEach(tasks, id: \.host) { task in
                    HStack(alignment: .top, spacing: 8) {
                        Text(task.host)
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.85))
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        VStack(alignment: .trailing, spacing: 4) {
                            ForEach(task.skills, id: \.self) { skill in
                                HStack(spacing: 4) {
                                    Text(skill)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundColor(.black.opacity(0.8))
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8, weight: .bold))
                                        .foregroundColor(.black.opacity(0.5))
                                }
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Capsule().fill(Palette.accent))
                                .contentShape(Capsule())
                                .onTapGesture {
                                    RememberedSites.setAutoSkill(task.host, skill: skill, on: false)
                                    chrome.alwaysTick += 1   // re-render the list
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func row(_ skill: Skill) -> some View {
        Button { startEdit(skill) } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(skill.name).font(.system(size: 13, weight: .semibold)).foregroundColor(.white)
                if !skill.when.isEmpty {
                    Text(skill.when).font(.system(size: 11)).foregroundColor(.white.opacity(0.5)).lineLimit(1)
                }
                Text(skill.body).font(.system(size: 11)).foregroundColor(.white.opacity(0.4)).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
        }.buttonStyle(.plain)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(isNew ? "New skill" : "Edit skill")
                .font(.system(size: 16, weight: .bold)).foregroundColor(.white)
            field("name", $draftName)
            field("when to use…", $draftWhen)
            Text("instructions")
                .font(.system(size: 10, weight: .semibold)).foregroundColor(.white.opacity(0.4))
            TextEditor(text: $draftBody)
                .font(.system(size: 12))
                .foregroundColor(.white)
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(height: 150)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.08)))
            HStack(spacing: 12) {
                Button("Save") { saveDraft() }
                    .buttonStyle(.plain).font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.black.opacity(0.85))
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .background(Capsule().fill(Palette.accent))
                if !isNew, let editing {
                    Button("Delete") {
                        chrome.skills = Skills.delete(editing)
                        resetEditor()
                    }.buttonStyle(.plain).font(.system(size: 12)).foregroundColor(.red.opacity(0.8))
                }
                Spacer()
                Button("Cancel") { resetEditor() }
                    .buttonStyle(.plain).font(.system(size: 12)).foregroundColor(.white.opacity(0.5))
            }
        }
        .padding(20)
    }

    private func field(_ placeholder: String, _ text: Binding<String>) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.plain).font(.system(size: 13)).foregroundColor(.white)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.08)))
    }

    private func startNew() {
        isNew = true; editing = nil
        draftName = ""; draftWhen = ""; draftBody = ""
    }
    private func startEdit(_ s: Skill) {
        editing = s; isNew = false
        draftName = s.name; draftWhen = s.when; draftBody = s.body
    }
    private func resetEditor() { editing = nil; isNew = false }
    private func saveDraft() {
        let name = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        chrome.skills = Skills.upsert(name: name, when: draftWhen, body: draftBody, replacing: editing)
        resetEditor()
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
// Dr. Mario hues, but kept high-luminance so the label text stays legible
// against the gray glass bar (the earlier deep red washed out).
let pillColors: [Color] = [
    Color(red: 1.00, green: 0.58, blue: 0.55),
    Color(red: 1.00, green: 0.84, blue: 0.34),
    Color(red: 0.55, green: 0.75, blue: 1.00),
    Color(red: 0.55, green: 0.90, blue: 0.60),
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
            .background(Capsule().fill(selected ? color : color.opacity(0.22)))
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
        return pairsRight ? Palette.pairBlue : Palette.tint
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
            // (The AI answer card, palette and guardrail retry all live in the
            // interactive palette host now, so they catch clicks instead of
            // letting them fall through to the page.)
            // (Help moved to its own interactive host — HelpView — since it
            // now has an ask field.)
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

    private let purple = Palette.tint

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
        let canAdd = currentURL != nil && currentURL != aboutBlank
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
              let url = tab.webView.url?.absoluteString, url != aboutBlank else { return }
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
                SettingsPanelView(chrome: chrome, settings: settings)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One flat scrolling list. No trees, no tabs — the chips up top are just
/// anchors into the same list.
struct SettingsPanelView: View {
    @ObservedObject var chrome: ChromeModel
    @ObservedObject var settings: AppSettings
    @State private var sites: [String] = []
    @State private var expandedSite: String?
    @State private var expandedPopupsAllowed = false
    @State private var expandedMCPAllowed = false
    @State private var expandedDestroyed = 0
    @State private var copiedMCPConfig = false

    private let purple = Palette.tint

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
                        chip("MCP", "mcp", proxy)
                        chip("Sites", "sites", proxy)
                        chip("General", "general", proxy)
                    }
                    .padding(.bottom, 14)

                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 26) {
                            privacySection.id("privacy")
                            mcpSection.id("mcp")
                            sitesSection.id("sites")
                            generalSection.id("general")
                            aboutSection
                        }
                        .padding(.horizontal, 30)
                        .padding(.bottom, 20)
                    }
                }
                .onAppear {
                    if let target = chrome.settingsScrollTarget {
                        chrome.settingsScrollTarget = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                            withAnimation { proxy.scrollTo(target, anchor: .top) }
                        }
                    }
                }
                .onChange(of: chrome.settingsScrollTarget) { _, target in
                    guard let target else { return }
                    chrome.settingsScrollTarget = nil
                    withAnimation { proxy.scrollTo(target, anchor: .top) }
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

    private var mcpSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            header("MCP AGENTS")
            HStack {
                Text("External AI control")
                    .font(.system(size: 13))
                    .foregroundColor(.white)
                Spacer(minLength: 0)
                HStack(spacing: 10) {
                    cycleButton("‹") { cycleMCPMode(-1) }
                    Text(settings.mcpAccessMode.label)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundColor(purple)
                        .frame(minWidth: 110)
                    cycleButton("›") { cycleMCPMode(1) }
                }
            }
            footnote(settings.mcpAccessMode.summary)
            HStack {
                Text("MCP server config")
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.75))
                Spacer(minLength: 0)
                Button(copiedMCPConfig ? "copied ✓" : "copy JSON") {
                    copyMCPConfig()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundColor(copiedMCPConfig ? Palette.accent : purple)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.white.opacity(0.10)))
            }
            footnote("Connects Claude Desktop, Antigravity, or other local MCP clients over a user-only Unix socket. During sign-in handoffs, the agent is blindfolded until you click Continue.")
            fastActionsRow("Claude browser actions", target: .claude)
            fastActionsRow("Antigravity browser actions", target: .antigravity)
            footnote("Fast asks the assistant to click and read pages with a light, fast model (a subagent) while the chat keeps its main model. It is a request: Claude Code follows it; other apps may not.")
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
                    expandedMCPAllowed = RememberedSites.allowsMCP(site)
                    expandedDestroyed = RememberedSites.destroyed(site).count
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
                .padding(.bottom, 2)

                Toggle(isOn: Binding(
                    get: { expandedMCPAllowed },
                    set: { allowed in
                        expandedMCPAllowed = allowed
                        RememberedSites.setAllowsMCP(site, allowed)
                    }
                )) {
                    Text("Always allow MCP agents")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.85))
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(Palette.accent)
                .padding(.leading, 18)
                .padding(.bottom, 4)

                if expandedDestroyed > 0 {
                    HStack {
                        Text("\(expandedDestroyed) destroyed element\(expandedDestroyed == 1 ? "" : "s")")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.85))
                        Spacer()
                        Button("restore all") {
                            RememberedSites.clearDestroyed(site)
                            expandedDestroyed = 0
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.5))
                    }
                    .padding(.leading, 18)
                    .padding(.bottom, 4)
                }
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
            toggleRow("Top title bar",
                      note: "The floating capsule with the page title. Off means just the page.",
                      isOn: $settings.showTopBar)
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

    /// Version read from Info.plist so the plist is the single source of truth.
    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    private var aboutSection: some View {
        Text("Ai-Ai Browser \(appVersion)")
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

    private func fastActionsRow(_ title: String, target: AgentChatTarget) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 13))
                .foregroundColor(.white)
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                cycleButton("‹") { settings.toggleFastActions(for: target) }
                Text(settings.fastActions(for: target) ? "fast model" : "same model")
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundColor(purple)
                    .frame(minWidth: 110)
                cycleButton("›") { settings.toggleFastActions(for: target) }
            }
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
        // Resolve the container owner *before* removing the record — after
        // removal the lookup returns nil and the site's persistent container
        // (cookies, logins, IndexedDB) would survive on disk forever.
        let owner = SiteStores.canonicalRememberedHost(for: site) ?? site
        RememberedSites.remove(site)
        SiteStores.forget(host: owner)   // delete its container from disk
        RememberedSites.purgeData(forHost: site, keepingOpenHosts: [])   // isolation-off mode: default store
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

    private func cycleMCPMode(_ direction: Int) {
        let modes = MCPAccessMode.allCases
        guard let index = modes.firstIndex(of: settings.mcpAccessMode) else { return }
        let next = (index + direction + modes.count) % modes.count
        settings.mcpAccessMode = modes[next]
    }

    private func copyMCPConfig() {
        let defaultPath = "/Applications/Ai-Ai Browser.app/Contents/MacOS/aiai-mcp"
        let bundledPath = Bundle.main.bundleURL
            .appendingPathComponent("Contents/MacOS/aiai-mcp").path
        let binaryPath = FileManager.default.isExecutableFile(atPath: defaultPath)
            ? defaultPath : bundledPath
        let snippet = """
        {
          "mcpServers": {
            "aiai-browser": {
              "command": "\(binaryPath)"
            }
          }
        }
        """
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(snippet, forType: .string)
        copiedMCPConfig = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            copiedMCPConfig = false
        }
    }
}

// MARK: - MCP agent permission & sign-in handoff banner

struct MCPBannerView: View {
    @ObservedObject var chrome: ChromeModel
    @State private var rememberLogin = false

    var body: some View {
        if let prompt = chrome.mcpPrompt {
            VStack(spacing: 0) {
                card(for: prompt)
                    .padding(.top, AppSettings.shared.showTopBar && chrome.chromeVisible && !chrome.chromeDetached ? 56 : 14)
                    .transition(.move(edge: .top).combined(with: .opacity))
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: prompt.id) { _, _ in
                rememberLogin = false
            }
        }
    }

    @ViewBuilder
    private func card(for prompt: MCPPrompt) -> some View {
        switch prompt.kind {
        case .sitePermission(let host, let agent, let from):
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 8) {
                    mascotIcon
                    Text("\(agent) wants to use a signed-in site")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                    Spacer(minLength: 0)
                }
                HStack(spacing: 6) {
                    if let from {
                        SiteTile(host: from, style: .destination)
                        FlowArrow(label: agent)
                    } else {
                        SiteTile(agent: agent)
                        FlowArrow()
                    }
                    SiteTile(host: host, style: .signedIn)
                    Spacer(minLength: 0)
                }
                if from != nil {
                    Text("Did you ask for this? A page can try to send the agent elsewhere.")
                        .font(.system(size: 11.5))
                        .foregroundColor(.white.opacity(0.7))
                }
                HStack(spacing: 8) {
                    primaryButton("Allow session") {
                        chrome.actions.mcpAllowSession()
                    }
                    secondaryButton("Always on \(friendlySiteName(host))") {
                        chrome.actions.mcpAllowAlways()
                    }
                    Spacer(minLength: 0)
                    denyButton
                }
            }
            .bannerCard(width: 560)

        case .leavePrivate(let from, let to, let agent):
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 16))
                        .foregroundColor(Palette.paused)
                    Text("Private content could move to another site")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                    Spacer(minLength: 0)
                }
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(from.prefix(3), id: \.self) { site in
                            SiteTile(host: site, style: .signedIn)
                        }
                    }
                    FlowArrow(label: agent, color: Palette.paused)
                    SiteTile(host: to, style: .destination)
                    Spacer(minLength: 0)
                }
                Text("\(agent) read \(from.map(friendlySiteName).joined(separator: ", ")) and now wants to act on \(friendlySiteName(to)).")
                    .font(.system(size: 11.5))
                    .foregroundColor(.white.opacity(0.7))
                HStack(spacing: 8) {
                    primaryButton("Block") {
                        chrome.actions.mcpDeny()
                    }
                    secondaryButton("Allow") {
                        chrome.actions.mcpAllowSession()
                    }
                    Spacer(minLength: 0)
                }
            }
            .bannerCard(width: 560)

        case .waitForHuman(let message, let alreadyRemembered, let host, let agent):
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    mascotIcon
                    Text("\(agent) needs you to sign in")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                    Spacer(minLength: 0)
                    Text("agent blindfolded")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(Palette.tint)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(Capsule().fill(Palette.accent.opacity(0.22)))
                }
                HStack(spacing: 6) {
                    SiteTile(agent: agent)
                    FlowArrow()
                    if host.isEmpty {
                        SiteTile(host: "this page", style: .destination)
                    } else {
                        SiteTile(host: host, style: alreadyRemembered ? .signedIn : .destination)
                    }
                    Spacer(minLength: 0)
                }
                if !alreadyRemembered {
                    Text("Check the address in the box. Only sign in if it is the real site.")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(Palette.paused)
                }
                Text("Agent's note: \u{201C}\(message)\u{201D}")
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
                    .lineLimit(4)
                HStack(spacing: 12) {
                    if !alreadyRemembered {
                        Button {
                            rememberLogin.toggle()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: rememberLogin ? "checkmark.square.fill" : "square")
                                    .font(.system(size: 12))
                                    .foregroundColor(rememberLogin ? Palette.accent : .white.opacity(0.55))
                                Text("Remember login (/remember)")
                                    .font(.system(size: 11.5))
                                    .foregroundColor(.white.opacity(0.82))
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer(minLength: 0)
                    Button("Cancel") { chrome.actions.mcpHumanCancel() }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white.opacity(0.6))
                    primaryButton("I'm signed in — Continue") {
                        chrome.actions.mcpHumanContinue(rememberLogin)
                    }
                }
            }
            .bannerCard(width: 560)
        }
    }

    @ViewBuilder
    private var mascotIcon: some View {
        if let mascot = mascotNSImage {
            Image(nsImage: mascot).resizable().scaledToFit()
                .frame(width: 24, height: 24)
        }
    }

    private var denyButton: some View {
        Button("Deny") { chrome.actions.mcpDeny() }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .medium))
            .foregroundColor(.white.opacity(0.6))
    }

    private func primaryButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.black.opacity(0.88))
                .padding(.horizontal, 13)
                .padding(.vertical, 6)
                .background(Capsule().fill(Palette.accent))
        }
        .buttonStyle(.plain)
    }

    private func secondaryButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white.opacity(0.9))
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.white.opacity(0.14)))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Companion chat window (/antigravity, /claude)

struct AgentChatHost: View {
    @ObservedObject var chrome: ChromeModel

    var body: some View {
        ZStack {
            if chrome.agentChatVisible, chrome.agentChatTarget != nil {
                // Click outside the card to tuck it back into the address-bar pill.
                Color.black.opacity(0.001)
                    .contentShape(Rectangle())
                    .onTapGesture { chrome.actions.hideAgentChat() }
                VStack {
                    Spacer()
                    AgentChatPanelView(chrome: chrome)
                        .padding(.bottom, 10)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct AgentChatPanelView: View {
    @ObservedObject var chrome: ChromeModel
    @State private var draft = ""
    @FocusState private var inputFocused: Bool

    private var target: AgentChatTarget {
        chrome.agentChatTarget ?? .antigravity
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerRow
            Divider().overlay(Color.white.opacity(0.10))
            messagesArea
            inputRow
        }
        .padding(16)
        .frame(width: 620, height: 500)
        .aiaiGlass(RoundedRectangle(cornerRadius: 20), tint: 0.65)
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .stroke(Palette.pairBlue.opacity(0.32), lineWidth: 1)
        )
        .onAppear { inputFocused = true }
    }

    private var headerRow: some View {
        HStack(spacing: 8) {
            if let mascot = mascotNSImage {
                Image(nsImage: mascot).resizable().scaledToFit()
                    .frame(width: 22, height: 22)
            }
            Text("\(target.displayName) chat")
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(.white)

            HStack(spacing: 5) {
                Circle()
                    .fill(chrome.agentCompanionLinked
                          ? Color(red: 0.35, green: 0.90, blue: 0.52)
                          : Palette.paused)
                    .frame(width: 6.5, height: 6.5)
                Text(chrome.agentCompanionLinked ? "linked" : "waiting for link")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(.white.opacity(0.75))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.white.opacity(0.10)))

            if !chrome.agentCompanionLinked {
                Button("open \(target.displayName)") {
                    chrome.actions.openCompanionApp()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(Palette.tint)
            }

            Spacer(minLength: 0)

            FastActionsChip(target: target)

            if !chrome.agentChatMessages.isEmpty {
                Button("clear") { chrome.actions.clearAgentChat() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.45))
            }
            Button("hide · esc") { chrome.actions.hideAgentChat() }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundColor(.white.opacity(0.4))
        }
    }

    private var messagesArea: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    if chrome.agentChatMessages.isEmpty {
                        Text("Ask \(target.displayName) anything about this page, your local documents, or ask it to browse for you. Hide anytime with the '\(target.pillLabel)' pill or Esc.")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.48))
                            .padding(.top, 4)
                    }

                    ForEach(chrome.agentChatMessages) { msg in
                        messageBubble(msg)
                    }

                    if !chrome.agentCompanionLinked && chrome.agentChatWaiting {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "link.badge.plus")
                                .font(.system(size: 12))
                                .foregroundColor(Palette.paused)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Your message is queued for \(target.displayName).")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundColor(.white.opacity(0.9))
                                Text("In \(target.displayName) Desktop, say \"Link to Ai-Ai Browser chat\" once — it will immediately read this message and stay connected for follow-ups.")
                                    .font(.system(size: 11))
                                    .foregroundColor(.white.opacity(0.62))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.07)))
                    } else if chrome.agentChatWaiting {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text(chrome.agentChatStatus ?? "\(target.displayName) is working…")
                                .font(.system(size: 11.5))
                                .foregroundColor(.white.opacity(0.6))
                        }
                        .padding(.vertical, 2)
                    }

                    Color.clear.frame(height: 1).id("chatBottom")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onAppear {
                proxy.scrollTo("chatBottom", anchor: .bottom)
            }
            .onChange(of: chrome.agentChatMessages.count) { _, _ in
                withAnimation { proxy.scrollTo("chatBottom", anchor: .bottom) }
            }
            .onChange(of: chrome.agentChatStatus) { _, _ in
                withAnimation { proxy.scrollTo("chatBottom", anchor: .bottom) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func messageBubble(_ message: AgentChatMessage) -> some View {
        HStack {
            if message.isUser { Spacer(minLength: 48) }
            VStack(alignment: message.isUser ? .trailing : .leading, spacing: 3) {
                Group {
                    if message.isUser {
                        Text(message.text)
                    } else {
                        RichMessageView(markdown: message.text) { url in
                            chrome.actions.openInNewTab(url.absoluteString)
                        }
                    }
                }
                .font(.system(size: 12.5))
                .foregroundColor(message.isUser ? .black.opacity(0.86) : .white.opacity(0.93))
                .lineSpacing(2)
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 13)
                        .fill(message.isUser ? Palette.accent : Color.white.opacity(0.09))
                )
                if let ctx = message.tabContext, !ctx.isEmpty {
                    Text(ctx)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundColor(.white.opacity(0.35))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: message.isUser ? 420 : .infinity, alignment: message.isUser ? .trailing : .leading)
            if !message.isUser { Spacer(minLength: 12) }
        }
    }

    private var inputRow: some View {
        HStack(spacing: 8) {
            TextField("", text: $draft,
                      prompt: Text("Message \(target.displayName)…")
                        .foregroundColor(.white.opacity(0.4)))
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundColor(.white)
                .focused($inputFocused)
                .onSubmit { send() }
                .padding(.horizontal, 13)
                .padding(.vertical, 8)
                .background(Capsule().fill(Color(white: 0.16)))

            Button { send() } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.black.opacity(0.85))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Palette.accent))
            }
            .buttonStyle(.plain)
            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private func send() {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        draft = ""
        chrome.actions.sendAgentChat(trimmed)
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
                Text(chrome.standingActive && !chrome.standingSkillName.isEmpty
                        ? chrome.standingSkillName
                        : (chrome.selectedSkill?.name ?? "Ai-Ai"))
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)
                if chrome.standingActive {
                    Text("always-on")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.black.opacity(0.7))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Palette.accent.opacity(0.8)))
                }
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

/// A lightweight markdown renderer for AI answers: handles `#`/`##` headings,
/// `-`/`*` bullets, and inline **bold** / *italic* / `code`. Enough for what
/// the on-device model produces, without a full markdown engine.
struct MarkdownText: View {
    let raw: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                lineView(line)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var lines: [String] {
        raw.components(separatedBy: "\n")
    }

    @ViewBuilder
    private func lineView(_ line: String) -> some View {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            Color.clear.frame(height: 2)
        } else if let heading = headingBody(trimmed) {
            inline(heading).font(.system(size: 13.5, weight: .bold))
        } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
            HStack(alignment: .top, spacing: 6) {
                Text("•").foregroundColor(.white.opacity(0.5))
                inline(String(trimmed.dropFirst(2)))
                Spacer(minLength: 0)
            }
        } else {
            inline(trimmed)
        }
    }

    private func headingBody(_ s: String) -> String? {
        for prefix in ["### ", "## ", "# "] where s.hasPrefix(prefix) {
            return String(s.dropFirst(prefix.count))
        }
        return nil
    }

    /// Inline markdown (bold/italic/code) for one line.
    private func inline(_ s: String) -> Text {
        if let attributed = try? AttributedString(
            markdown: s,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            return Text(attributed)
        }
        return Text(s)
    }
}

/// The help panel: ask the on-device assistant about Ai-Ai (answers grounded
/// strictly in help-guide.md), with the keyboard-shortcuts reference below.
struct HelpView: View {
    @ObservedObject var chrome: ChromeModel
    @State private var question = ""
    @FocusState private var asking: Bool

    var body: some View {
        ZStack {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { chrome.helpVisible = false }
            HStack(spacing: 0) {
                shortcutsColumn
                Divider().overlay(Color.white.opacity(0.12))
                chatColumn
            }
            .frame(width: 720, height: 520)
            .aiaiGlass(RoundedRectangle(cornerRadius: 20), tint: 0.6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // Left: the full shortcuts reference, all visible, no scrolling.
    private var shortcutsColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Keyboard shortcuts")
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(.white)
                .padding(.bottom, 12)
            ForEach(HelpView.shortcuts, id: \.0) { key, description in
                HStack {
                    Text(key)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundColor(Palette.tint)
                        .frame(width: 96, alignment: .leading)
                    Text(description)
                        .font(.system(size: 11.5))
                        .foregroundColor(.white.opacity(0.6))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 2.5)
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(width: 320)
    }

    // Right: the AI help chat. Only this content scrolls.
    private var chatColumn: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                if let mascot = mascotNSImage {
                    Image(nsImage: mascot).resizable().scaledToFit().frame(width: 20, height: 20)
                }
                Text("Ask about Ai-Ai")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
                Spacer()
                Text("esc to close")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.white.opacity(0.35))
            }

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 8) {
                        if chrome.helpMessages.isEmpty {
                            Text("Ask anything about Ai-Ai — how it works, or why. I only answer from the help guide, so I'll say when I don't know.")
                                .font(.system(size: 12))
                                .foregroundColor(.white.opacity(0.45))
                                .padding(.top, 4)
                        }
                        ForEach(chrome.helpMessages) { message in
                            bubble(message)
                        }
                        if chrome.helpBusy {
                            Text("thinking…")
                                .font(.system(size: 11)).foregroundColor(.white.opacity(0.5))
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: chrome.helpMessages.last?.text) { _, _ in
                    withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 8) {
                TextField("", text: $question,
                          prompt: Text("How is remember different from a bookmark?")
                            .foregroundColor(.white.opacity(0.4)))
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundColor(.white)
                    .focused($asking)
                    .onSubmit { run() }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Capsule().fill(Color(white: 0.16)))
                Button { run() } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.black.opacity(0.8))
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Palette.accent))
                }
                .buttonStyle(.plain)
                .disabled(chrome.helpBusy)
            }
        }
        .padding(16)
        .frame(width: 400)
        .onAppear { asking = true }
    }

    private func bubble(_ message: HelpMessage) -> some View {
        HStack {
            if message.isUser { Spacer(minLength: 40) }
            Group {
                if message.isUser {
                    Text(message.text.isEmpty ? " " : message.text)
                } else {
                    MarkdownText(raw: message.text.isEmpty ? " " : message.text)
                }
            }
            .font(.system(size: 12.5))
            .foregroundColor(message.isUser ? .black.opacity(0.85) : .white.opacity(0.92))
            .lineSpacing(2)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 12)
                .fill(message.isUser ? Palette.accent : Color.white.opacity(0.08)))
            .frame(maxWidth: 300, alignment: message.isUser ? .trailing : .leading)
            if !message.isUser { Spacer(minLength: 40) }
        }
    }

    private func run() {
        chrome.actions.askHelp(question)
        question = ""
    }

    static let shortcuts: [(String, String)] = [
        ("⌘ B", "Toolbar — type, hit ⏎"),
        ("⌘ T", "New tab"),
        ("⌘ W", "Close tab"),
        ("⌘ R", "Reload page"),
        ("⌘ F", "Find in page"),
        ("/ai", "Ask AI about this page"),
        ("/antigravity", "Chat with Antigravity (or /claude)"),
        ("/remember", "Let this site keep you signed in"),
        ("/forget", "Wipe this site again"),
        ("/bookmark", "Your bookmarks"),
        ("/tabs", "Preview & jump between tabs"),
        ("/pause", "Stop this tab from rotting"),
        ("/resume", "Let this tab rot again"),
        ("/destroy", "Poof away annoying page elements (⌘D)"),
        ("/mcp", "MCP external agent settings"),
        ("/settings", "What Ai-Ai remembers"),
        ("/help", "This help"),
        ("⌘⌥ ← →", "Switch tabs (or ⌃ Tab)"),
        ("⌘ ← →", "Back / Forward (or ⌘ [ ], swipe)"),
        ("⌘ + − 0", "Zoom in / out / reset"),
        ("F1", "Toggle this help"),
        ("⌘ Q", "Quit"),
    ]
}

private extension View {
    /// Shared glass frame for the MCP permission / sign-in banners.
    func bannerCard(width: CGFloat) -> some View {
        self
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .frame(width: width)
            .aiaiGlass(RoundedRectangle(cornerRadius: 18), tint: 0.65)
            .overlay(
                RoundedRectangle(cornerRadius: 18)
                    .stroke(Palette.accent.opacity(0.55), lineWidth: 1)
            )
    }
}

/// Chat-header toggle: ask the assistant to run browser actions on a fast model.
struct FastActionsChip: View {
    let target: AgentChatTarget
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        let fast = settings.fastActions(for: target)
        Button {
            settings.toggleFastActions(for: target)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: fast ? "bolt.fill" : "bolt.slash")
                    .font(.system(size: 10, weight: .bold))
                Text(fast ? "fast actions" : "same model")
                    .font(.system(size: 10.5, weight: .semibold))
            }
            .foregroundColor(fast ? .black.opacity(0.85) : .white.opacity(0.75))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(fast ? Palette.paused.opacity(0.85) : Color.white.opacity(0.10)))
        }
        .buttonStyle(.plain)
        .help(fast
              ? "Browser clicks and reading run on a light, fast model; the chat keeps its main model. Tap to use the same model for both."
              : "The chat model also does the browser actions. Tap to ask for a fast model for actions.")
    }
}
