import SwiftUI
import Combine

/// Shared UI state for the floating chrome, observed by the SwiftUI views
/// and mutated by BrowserWindowController.
final class ChromeModel: ObservableObject {
    @Published var chromeVisible = false
    @Published var helpVisible = false
    @Published var settingsVisible = false
    @Published var bookmarksVisible = false
    @Published var skillsVisible = false
    @Published var tabsPanelVisible = false
    @Published var splitActive = false
    @Published var findMode = false
    @Published var toast: String?
    /// Bumped to request keyboard focus in the URL field.
    @Published var urlBarFocusToken = 0

    // "/ai" mode — the address bar becomes an ask-the-page field backed by
    // Apple's on-device model (FoundationModels).
    @Published var aiMode = false
    @Published var aiAnswer: String?
    @Published var aiBusy = false
    /// Apple's safety guardrail blocked the last request — offer a retry.
    @Published var aiGuardrail = false

    // Skills palette: the library of user skills, and whichever is picked for
    // the next run. Empty selection = plain ask-the-page.
    @Published var skills: [Skill] = []
    @Published var selectedSkill: Skill?
    /// The current page's host, and a bump to re-read standing-task state —
    /// so the palette knows whether to offer "always on this site".
    @Published var currentHost = ""
    @Published var alwaysTick = 0
    /// Set to the video id when the current tab plays in the Ai-Ai Player —
    /// shows the "YouTube ↗" pill in the dock (opens the full page + comments).
    @Published var playerVideoID: String?
    /// True on a remembered site that has destroyed elements saved — shows the
    /// "🐵 let me destroy" pill in the address bar.
    @Published var destroyAvailable = false
    /// A standing (always-on) skill is showing its result, outside /ai mode.
    @Published var standingActive = false
    /// Drives the address-bar AI chip: is the model usable, does this page have
    /// content worth asking about, and is a background standing result waiting?
    @Published var aiAvailable = false
    @Published var pageAIUsable = false
    @Published var standingReady = false
    /// A background standing skill was blocked/failed — chip shows "AI paused".
    @Published var standingPaused = false
    @Published var standingSkillName = ""

    // True while the URL field is being edited — hides the AI invite so it
    // never sits on top of a URL you're typing.
    @Published var urlBarEditing = false

    /// Experiment: the chrome lives in the Ai-Ai Tabs window instead of the
    /// main window (drag the grabber onto the tabs window to detach; the
    /// return button or closing the tabs window brings it home). The main
    /// window then shows nothing but the page.
    @Published var chromeDetached = false

    // In-app AI help desk (grounded in help-guide.md), with a short memory of
    // the conversation so follow-ups like "why?" have context.
    @Published var helpMessages: [HelpMessage] = []
    @Published var helpBusy = false

    // Path suggestion pills: when the typed/completed text is a known root
    // ("yle.fi"), deeper bookmarked paths ("/news") appear as pills beside
    // the field — mouse-clickable, or → / ← to select and Enter to go.
    @Published var suggestionRoot: String?
    @Published var pathSuggestions: [PathSuggestion] = []
    @Published var suggestionSelection: Int?

    /// Optional section anchor ("mcp", "privacy", …) to scroll to when opening /settings.
    @Published var settingsScrollTarget: String?

    /// Active MCP approval or human-login handoff banner floating at the top.
    @Published var mcpPrompt: MCPPrompt?

    // Persistent companion chat (/antigravity, /claude) — the brain runs in the
    // desktop client (with all its MCP tools and skills) while Ai-Ai serves as
    // a hideable remote window anchored to an address-bar pill.
    @Published var agentChatTarget: AgentChatTarget?
    @Published var agentChatVisible = false
    @Published var agentChatMessages: [AgentChatMessage] = []
    @Published var agentChatWaiting = false
    @Published var agentChatStatus: String?
    @Published var agentChatUnread = false
    @Published var agentCompanionLinked = false
    /// Name of the agent currently acting in the browser (nil when idle).
    @Published var drivingAgent: String?
    /// Kill switch: while true, agents may chat but not touch any tab.
    @Published var agentsPaused = false

    /// Actions wired up by BrowserWindowController so SwiftUI views can
    /// drive the browser without holding a reference to the controller.
    struct Actions {
        var navigate: (String) -> Void = { _ in }
        var findLive: (String) -> Void = { _ in }
        var findNext: (String) -> Void = { _ in }
        var exitFind: () -> Void = {}
        var blurURLBar: () -> Void = {}
        var goBack: () -> Void = {}
        var goForward: () -> Void = {}
        var reload: () -> Void = {}
        var newTab: () -> Void = {}
        var openInNewTab: (String) -> Void = { _ in }
        var closeTab: (Int) -> Void = { _ in }
        var selectTab: (Int) -> Void = { _ in }
        var enterAI: () -> Void = {}
        var exitAI: () -> Void = {}
        var askAI: (String) -> Void = { _ in }
        var raiseWindow: () -> Void = {}
        var reloadSkills: () -> Void = {}
        var openSkills: () -> Void = {}
        var closeAI: () -> Void = {}
        var retryAI: () -> Void = {}
        var openStanding: () -> Void = {}
        var openPaused: () -> Void = {}
        var reattachChrome: () -> Void = {}
        var askHelp: (String) -> Void = { _ in }
        var openYouTube: () -> Void = {}
        var destroy: () -> Void = {}
        var mcpAllowSession: () -> Void = {}
        var mcpAllowAlways: () -> Void = {}
        var mcpDeny: () -> Void = {}
        var mcpHumanContinue: (Bool) -> Void = { _ in }
        var mcpHumanCancel: () -> Void = {}
        var toggleAgentChat: () -> Void = {}
        var toggleAgentPause: () -> Void = {}
        var hideAgentChat: () -> Void = {}
        var sendAgentChat: (String) -> Void = { _ in }
        var clearAgentChat: () -> Void = {}
        var openCompanionApp: () -> Void = {}
    }
    var actions = Actions()

    // Mascot pops up when the chrome auto-hides, reminding how to get it back.
    @Published var showLeaveHint = false
    private var hintWork: DispatchWorkItem?

    func flashLeaveHint() {
        withAnimation { showLeaveHint = true }
        hintWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            withAnimation { self?.showLeaveHint = false }
        }
        hintWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }

    private var toastWork: DispatchWorkItem?

    func showToast(_ text: String) {
        withAnimation { toast = text }
        toastWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            withAnimation { self?.toast = nil }
        }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5, execute: work)
    }
}

/// One line of the help conversation.
struct HelpMessage: Identifiable {
    let id = UUID()
    let isUser: Bool
    var text: String
}

/// Interactive banner shown when an MCP agent asks to access a remembered site
/// or hands control to the human user for a login / 2FA step.
struct MCPPrompt: Identifiable, Equatable {
    enum Kind: Equatable {
        /// Agent wants a signed-in site. `from` is the site it last acted on, if different.
        case sitePermission(host: String, agent: String, from: String?)
        /// Agent has read signed-in `from` sites and now wants to act on `to`.
        case leavePrivate(from: [String], to: String, agent: String)
        /// Agent handed a tab to the user to sign in; `host` is the live address.
        case waitForHuman(message: String, alreadyRemembered: Bool, host: String, agent: String)

        /// Banners that wait for an Allow / Deny answer (Esc denies).
        var isDecision: Bool {
            if case .waitForHuman = self { return false }
            return true
        }
    }
    let id = UUID()
    var kind: Kind
}

/// Which desktop AI assistant owns the persistent companion chat.
enum AgentChatTarget: String, Codable, Equatable {
    case antigravity
    case claude

    var displayName: String {
        switch self {
        case .antigravity: return "Antigravity"
        case .claude: return "Claude"
        }
    }

    var pillLabel: String {
        "\(displayName) chat"
    }

    var unreadPillLabel: String {
        "\(displayName) reply"
    }
}

/// One message in the `/antigravity` or `/claude` companion chat drawer.
struct AgentChatMessage: Identifiable, Equatable {
    let id = UUID()
    let isUser: Bool
    var text: String
    var tabContext: String?
}

/// The blank-page URL a start page reports — one spelling for every check.
let aboutBlank = "about:blank"

/// "www.github.com" → "github.com"; non-URLs pass through untouched.
func domainOnly(_ urlString: String) -> String {
    if urlString.isEmpty || urlString == aboutBlank { return "" }
    guard let host = URL(string: urlString)?.host else { return urlString }
    return siteHost(host)
}

/// The address exactly as it is — no stripping, no abbreviation. The bar
/// always tells the whole truth; only the start page shows as empty.
func displayURL(_ urlString: String) -> String {
    if urlString.isEmpty || urlString == aboutBlank { return "" }
    return urlString
}
