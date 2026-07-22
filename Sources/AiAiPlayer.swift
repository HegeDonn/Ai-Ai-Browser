import AppKit
import WebKit

/// Ai-Ai Player — a Duck-Player-style YouTube theater. Intercepts
/// youtube.com/watch navigations and (with the user's blessing) plays the
/// video through YouTube's own privacy-restricted embed
/// (youtube-nocookie.com): no ad profile, usually no ads, no feeding the
/// recommendation algorithm.
///
/// EXPERIMENT — deliberately loosely coupled. To remove entirely:
///   1. delete this file
///   2. delete the AiAiPlayer hooks in BrowserTab (decidePolicyFor + url observer)
///   3. delete `playerChoice` in AppSettings + its row in SettingsPanelView
///
/// KNOWN LIMITATION (accepted): back/forward can land on a real YouTube
/// watch page from the history (ads and all). Attempts to fix this ran into
/// YouTube's Trusted Types CSP (white page) and embed-referrer checks
/// (error 152-4) — reverted to this simpler, working version on 2026-07-07.
enum AiAiPlayer {

    enum Choice: String, CaseIterable {
        case ask, always, never

        var label: String {
            switch self {
            case .ask: return "ask first"
            case .always: return "Ai-Ai Player"
            case .never: return "YouTube"
            }
        }
    }

    /// URL the user explicitly chose to watch on YouTube — let it through once.
    private static var skipOnce: URL?

    /// Let the next load of `url` bypass the player and show the real page (used
    /// by the "YouTube ↗" button so the full page — with comments — opens).
    static func allowFullPage(_ url: URL) { skipOnce = url }
    /// Last URL we already offered/handled, so YouTube's SPA navigation
    /// (URL changes without page loads) doesn't re-trigger endlessly.
    private static var lastOffered: URL?

    /// YouTube swaps videos with pushState — no full page load, so the
    /// navigation delegate never fires. Called from the tab's URL observer.
    static func spaNavigated(to url: URL?, in webView: WKWebView) {
        guard let url, url != lastOffered, shouldIntercept(url) else { return }
        lastOffered = url
        switch AppSettings.shared.playerChoice {
        case .always:
            play(url, in: webView)
        case .never:
            break
        case .ask:
            // Pause whatever started playing underneath the question.
            webView.evaluateJavaScript(
                "document.querySelectorAll('video').forEach(v => v.pause())",
                completionHandler: nil)
            ask(url, in: webView, alreadyOnPage: true)
        }
    }

    static func shouldIntercept(_ url: URL) -> Bool {
        if url == skipOnce {
            skipOnce = nil
            return false
        }
        guard let host = url.host?.lowercased(),
              ["youtube.com", "www.youtube.com", "m.youtube.com"].contains(host),
              url.path == "/watch",
              videoID(from: url) != nil,
              AppSettings.shared.playerChoice != .never
        else { return false }
        return true
    }

    static func handle(_ url: URL, in webView: WKWebView) {
        lastOffered = url
        switch AppSettings.shared.playerChoice {
        case .always:
            play(url, in: webView)
        case .never:
            skipOnce = url
            webView.load(URLRequest(url: url))
        case .ask:
            ask(url, in: webView, alreadyOnPage: false)
        }
    }

    // MARK: - Internals

    private static func ask(_ url: URL, in webView: WKWebView, alreadyOnPage: Bool) {
        let alert = NSAlert()
        alert.messageText = "Play with Ai-Ai Player?"
        alert.informativeText = "YouTube's private embedded player: no ad profile, "
            + "usually no ads, and nothing added to your recommendations."
        alert.addButton(withTitle: "Ai-Ai Player")
        alert.addButton(withTitle: "Watch on YouTube")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Remember my choice"

        let decide: (NSApplication.ModalResponse) -> Void = { response in
            let remember = alert.suppressionButton?.state == .on
            if response == .alertFirstButtonReturn {
                if remember { AppSettings.shared.playerChoice = .always }
                play(url, in: webView)
            } else {
                if remember { AppSettings.shared.playerChoice = .never }
                if alreadyOnPage {
                    // The page is already showing — just resume it.
                    webView.evaluateJavaScript(
                        "document.querySelectorAll('video').forEach(v => v.play())",
                        completionHandler: nil)
                } else {
                    skipOnce = url
                    webView.load(URLRequest(url: url))
                }
            }
        }
        if let window = webView.window {
            alert.beginSheetModal(for: window, completionHandler: decide)
        } else {
            decide(alert.runModal())
        }
    }

    private static func play(_ url: URL, in webView: WKWebView) {
        guard let id = videoID(from: url) else { return }
        var src = "https://www.youtube-nocookie.com/embed/\(id)?autoplay=1"
        if let start = startSeconds(from: url) {
            src += "&start=\(start)"
        }
        // YouTube (since late 2025) refuses embeds whose host page sends no
        // Referer ("error 153"). So we can't load the embed URL top-level —
        // it must sit in an iframe inside a page that has an identity. The
        // baseURL is never fetched; it just gives the page an origin so the
        // iframe request carries a referrer.
        // The "YouTube ↗" button opens the real watch page (comments and all)
        // via a custom scheme BrowserTab intercepts — see decidePolicyFor. The
        // id is already validated (11 safe chars) so it's safe in the href.
        let html = """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="referrer" content="strict-origin-when-cross-origin">
        <title>Ai-Ai Player</title>
        <style>
          html, body { margin: 0; height: 100%; background: #000; overflow: hidden; }
          iframe { position: absolute; inset: 0; width: 100%; height: 100%; border: 0; }
          .yt { position: absolute; top: 12px; right: 12px; z-index: 2;
                background: #FF0000; color: #fff; opacity: 0.85;
                font: 600 12px -apple-system, system-ui, sans-serif;
                padding: 6px 11px; border-radius: 15px; text-decoration: none; }
          .yt:hover { opacity: 1; }
        </style>
        </head>
        <body>
          <iframe src="\(src)"
                  referrerpolicy="strict-origin-when-cross-origin"
                  allow="autoplay; fullscreen; encrypted-media; picture-in-picture"
                  allowfullscreen></iframe>
          <a class="yt" href="aiaiyt:\(id)">YouTube ↗</a>
        </body>
        </html>
        """
        webView.loadHTMLString(html, baseURL: URL(string: "https://player.aiai/"))
    }

    private static func videoID(from url: URL) -> String? {
        guard let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "v" })?.value else { return nil }
        // The ID gets interpolated into iframe HTML, so allowlist it — a
        // crafted `v` parameter must not be able to inject markup. Real
        // YouTube IDs are exactly 11 chars of [A-Za-z0-9_-].
        guard id.count == 11, id.allSatisfy({ ch in
            ch.isASCII && (ch.isLetter || ch.isNumber || ch == "_" || ch == "-")
        }) else { return nil }
        return id
    }

    /// "t=90", "t=90s" or "t=1m30s" → seconds.
    private static func startSeconds(from url: URL) -> Int? {
        guard let t = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "t" })?.value else { return nil }
        if let plain = Int(t) { return plain }
        var total = 0
        var digits = ""
        for character in t {
            if character.isNumber {
                digits.append(character)
            } else {
                let value = Int(digits) ?? 0
                digits = ""
                switch character {
                case "h": total += value * 3600
                case "m": total += value * 60
                case "s": total += value
                default: break
                }
            }
        }
        total += Int(digits) ?? 0
        return total > 0 ? total : nil
    }
}
