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
    /// Experimental: use Apple's "permissive content transformations" guardrail
    /// mode for the on-device AI, so ordinary pages (news, etc.) get blocked as
    /// "unsafe" less often. Does not disable Apple's core safety filter.
    @Published var permissiveAI: Bool {
        didSet { save("permissiveAI", permissiveAI) }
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

    private init() {
        let defaults = UserDefaults.standard
        defaults.register(defaults: [
            "isolateTabs": true,
            "blockPopups": true,
            "warnFraudulentSites": true,
            "showTopBar": false,
            "permissiveAI": false,
            "ultrawideSplit": true,
            "splitAspectRatio": 2.4,
        ])
        isolateTabs = defaults.bool(forKey: "isolateTabs")
        blockPopups = defaults.bool(forKey: "blockPopups")
        warnFraudulentSites = defaults.bool(forKey: "warnFraudulentSites")
        showTopBar = defaults.bool(forKey: "showTopBar")
        permissiveAI = defaults.bool(forKey: "permissiveAI")
        ultrawideSplit = defaults.bool(forKey: "ultrawideSplit")
        splitAspectRatio = defaults.double(forKey: "splitAspectRatio")
        searchEngine = SearchEngine(rawValue: defaults.string(forKey: "searchEngine") ?? "") ?? .qwant
        playerChoice = AiAiPlayer.Choice(rawValue: defaults.string(forKey: "playerChoice") ?? "") ?? .ask
    }

    private func save(_ key: String, _ value: Bool) {
        UserDefaults.standard.set(value, forKey: key)
    }
}
