import SwiftUI
import Combine

/// Shared UI state for the floating chrome, observed by the SwiftUI views
/// and mutated by BrowserWindowController.
final class ChromeModel: ObservableObject {
    @Published var chromeVisible = false
    @Published var helpVisible = false
    @Published var settingsVisible = false
    @Published var bookmarksVisible = false
    @Published var findMode = false
    @Published var toast: String?
    /// Bumped to request keyboard focus in the URL field.
    @Published var urlBarFocusToken = 0

    // "/ai" mode — the address bar becomes an ask-the-page field backed by
    // Apple's on-device model (FoundationModels).
    @Published var aiMode = false
    @Published var aiAnswer: String?
    @Published var aiBusy = false

    // Path suggestion pills: when the typed/completed text is a known root
    // ("yle.fi"), deeper bookmarked paths ("/news") appear as pills beside
    // the field — mouse-clickable, or → / ← to select and Enter to go.
    @Published var suggestionRoot: String?
    @Published var pathSuggestions: [String] = []
    @Published var suggestionSelection: Int?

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
        var closeTab: (Int) -> Void = { _ in }
        var selectTab: (Int) -> Void = { _ in }
        var enterAI: () -> Void = {}
        var exitAI: () -> Void = {}
        var askAI: (String) -> Void = { _ in }
    }
    var actions = Actions()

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

/// "www.github.com" → "github.com"; non-URLs pass through untouched.
func domainOnly(_ urlString: String) -> String {
    if urlString.isEmpty || urlString == "about:blank" { return "" }
    guard let host = URL(string: urlString)?.host else { return urlString }
    return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
}

/// "https://www.yle.fi/saa" → "yle.fi/saa" — the whole address minus the
/// scheme/www noise. Shown when the bar is unfocused, so what the user sees
/// matches what the path pills suggest.
func displayURL(_ urlString: String) -> String {
    if urlString.isEmpty || urlString == "about:blank" { return "" }
    var display = urlString
    for prefix in ["https://", "http://"] where display.hasPrefix(prefix) {
        display.removeFirst(prefix.count)
    }
    if display.hasPrefix("www.") { display.removeFirst(4) }
    if display.hasSuffix("/") { display.removeLast() }
    return display
}
