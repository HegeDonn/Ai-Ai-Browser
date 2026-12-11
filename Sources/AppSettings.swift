import Foundation
import Combine

enum SearchEngine: String, CaseIterable {
    case qwant, duckduckgo, google, bing

    var label: String {
        switch self {
        case .qwant: return "Qwant"
        case .duckduckgo: return "DuckDuckGo"
        case .google: return "Google"
        case .bing: return "Bing"
        }
    }

    /// The search URL for a *raw* query. Encoding happens here, once, via
    /// URLComponents — callers must not pre-encode, and `&`/`=` in the query
    /// get escaped so selected text can't inject extra parameters.
    func queryURL(for query: String) -> String {
        let base: String
        switch self {
        case .qwant: base = "https://www.qwant.com/"
        case .duckduckgo: base = "https://duckduckgo.com/"
        case .google: base = "https://www.google.com/search"
        case .bing: base = "https://www.bing.com/search"
        }
        var components = URLComponents(string: base)
        components?.queryItems = [URLQueryItem(name: "q", value: query)]
        return components?.url?.absoluteString ?? base
    }
}

/// How local MCP clients (Claude, Antigravity, etc.) may interact with tabs.
/// Ephemeral/public tabs work freely unless `.off`; `/remember`ed sites follow
/// this policy so signed-in sessions stay protected unless blessed.
enum MCPAccessMode: String, CaseIterable {
    case askRemembered
    case allowAll
    case publicOnly
    case off

    var label: String {
        switch self {
        case .askRemembered: return "Ask per site"
        case .allowAll: return "Allow all"
        case .publicOnly: return "Public only"
        case .off: return "Off"
        }
    }

    var summary: String {
        switch self {
        case .askRemembered:
            return "Public tabs work freely; signed-in (/remember) sites ask first."
        case .allowAll:
            return "Agents can control any tab, including signed-in (/remember) sites."
        case .publicOnly:
            return "Agents can only use non-remembered tabs; signed-in sites stay off-limits."
        case .off:
            return "The local MCP socket is closed; external agents cannot connect."
        }
    }
}

/// The few knobs Ai-Ai has. Good defaults; the settings panel mostly informs.
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    /// Called when a change should be pushed to existing tabs.
    var onChange: (() -> Void)?

    @Published var isolateTabs: Bool {
        didSet { save("isolateTabs", isolateTabs) }
    }
    @Published var blockPopups: Bool {
        didSet { save("blockPopups", blockPopups) }
    }
    @Published var warnFraudulentSites: Bool {
        didSet {
            save("warnFraudulentSites", warnFraudulentSites)
            onChange?()
        }
    }
    @Published var searchEngine: SearchEngine {
        didSet { UserDefaults.standard.set(searchEngine.rawValue, forKey: "searchEngine") }
    }
    /// The top title capsule. Some people just want the page and nothing
    /// else — off hides the capsule and the traffic lights with it.
    @Published var showTopBar: Bool {
        didSet { save("showTopBar", showTopBar); onChange?() }
    }
    // Ultrawide split view: two sites side by side when the window is very
    // wide. Optional, on by default, tunable threshold.
    @Published var ultrawideSplit: Bool {
        didSet { save("ultrawideSplit", ultrawideSplit); onChange?() }
    }
    @Published var splitAspectRatio: Double {
        didSet { UserDefaults.standard.set(splitAspectRatio, forKey: "splitAspectRatio"); onChange?() }
    }
    /// Ai-Ai Player experiment (see AiAiPlayer.swift — easily removable).
    @Published var playerChoice: AiAiPlayer.Choice {
        didSet { UserDefaults.standard.set(playerChoice.rawValue, forKey: "playerChoice") }
    }
    /// Local MCP server policy (see MCPServer.swift).
    @Published var mcpAccessMode: MCPAccessMode {
        didSet {
            UserDefaults.standard.set(mcpAccessMode.rawValue, forKey: "mcpAccessMode")
            onChange?()
        }
    }

    /// Ask each desktop assistant to run browser actions on a light, fast model
    /// (a subagent) while its main model handles the conversation. A request,
    /// not a guarantee: the browser cannot change a client's model itself.
    @Published var fastActionsClaude: Bool {
        didSet { save("fastActionsClaude", fastActionsClaude) }
    }
    @Published var fastActionsAntigravity: Bool {
        didSet { save("fastActionsAntigravity", fastActionsAntigravity) }
    }

    func fastActions(for target: AgentChatTarget) -> Bool {
        target == .claude ? fastActionsClaude : fastActionsAntigravity
    }

    func toggleFastActions(for target: AgentChatTarget) {
        if target == .claude { fastActionsClaude.toggle() } else { fastActionsAntigravity.toggle() }
    }

    private init() {
        let defaults = UserDefaults.standard
        defaults.register(defaults: [
            "isolateTabs": true,
            "blockPopups": true,
            "warnFraudulentSites": true,
            "showTopBar": false,
            "ultrawideSplit": true,
            "splitAspectRatio": 2.4,
            "fastActionsClaude": true,
            "fastActionsAntigravity": true,
        ])
        isolateTabs = defaults.bool(forKey: "isolateTabs")
        blockPopups = defaults.bool(forKey: "blockPopups")
        warnFraudulentSites = defaults.bool(forKey: "warnFraudulentSites")
        showTopBar = defaults.bool(forKey: "showTopBar")
        ultrawideSplit = defaults.bool(forKey: "ultrawideSplit")
        splitAspectRatio = defaults.double(forKey: "splitAspectRatio")
        searchEngine = SearchEngine(rawValue: defaults.string(forKey: "searchEngine") ?? "") ?? .qwant
        playerChoice = AiAiPlayer.Choice(rawValue: defaults.string(forKey: "playerChoice") ?? "") ?? .ask
        fastActionsClaude = defaults.bool(forKey: "fastActionsClaude")
        fastActionsAntigravity = defaults.bool(forKey: "fastActionsAntigravity")
        mcpAccessMode = MCPAccessMode(rawValue: defaults.string(forKey: "mcpAccessMode") ?? "") ?? .askRemembered
    }

    private func save(_ key: String, _ value: Bool) {
        UserDefaults.standard.set(value, forKey: key)
    }
}
