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

    func queryURL(for query: String) -> String {
        switch self {
        case .qwant: return "https://www.qwant.com/?q=\(query)"
        case .duckduckgo: return "https://duckduckgo.com/?q=\(query)"
        case .google: return "https://www.google.com/search?q=\(query)"
        case .bing: return "https://www.bing.com/search?q=\(query)"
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
            "ultrawideSplit": true,
            "splitAspectRatio": 2.4,
        ])
        isolateTabs = defaults.bool(forKey: "isolateTabs")
        blockPopups = defaults.bool(forKey: "blockPopups")
        warnFraudulentSites = defaults.bool(forKey: "warnFraudulentSites")
        ultrawideSplit = defaults.bool(forKey: "ultrawideSplit")
        splitAspectRatio = defaults.double(forKey: "splitAspectRatio")
        searchEngine = SearchEngine(rawValue: defaults.string(forKey: "searchEngine") ?? "") ?? .qwant
        playerChoice = AiAiPlayer.Choice(rawValue: defaults.string(forKey: "playerChoice") ?? "") ?? .ask
    }

    private func save(_ key: String, _ value: Bool) {
        UserDefaults.standard.set(value, forKey: key)
    }
}
