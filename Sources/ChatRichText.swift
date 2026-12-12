import SwiftUI
import WebKit

// Rich replies in the companion chat: Markdown tables, lists, headings, code,
// inline SVG (```svg fences or raw <svg> blocks) and images.
//
// Safety: an agent's reply can contain text it copied from web pages, so the
// chat must never become a way to send data out. The view runs no scripts
// (allowsContentJavaScript = false), loads nothing from the network (CSP
// default-src 'none'; images only as data: URIs), and links open in a normal
// browser tab instead of inside the bubble. Local image files named by the
// agent are inlined as data: URIs on this Mac; remote images are shown as a
// "blocked" note.

enum ChatMarkdown {
    static func html(_ markdown: String) -> String {
        """
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'; font-src data:">
        <style>\(css)</style></head><body>\(body(markdown))</body></html>
        """
    }

    private static let css = """
    html,body{margin:0;padding:0;background:transparent;color:rgba(255,255,255,.93);
      font:12.5px/1.5 -apple-system,system-ui,sans-serif;-webkit-user-select:text;overflow:hidden}
    p{margin:0 0 6px} p:last-child{margin-bottom:0}
    h1,h2,h3,h4{margin:8px 0 4px;font-weight:700;line-height:1.25} h1{font-size:16px} h2{font-size:14.5px} h3,h4{font-size:13px}
    ul,ol{margin:2px 0 6px;padding-left:20px} li{margin:1px 0}
    a{color:#c7abff} strong{color:#fff}
    code{font:11.5px ui-monospace,Menlo,monospace;background:rgba(255,255,255,.10);padding:1px 4px;border-radius:4px}
    pre{background:rgba(0,0,0,.35);padding:8px 10px;border-radius:8px;overflow-x:auto;margin:4px 0 8px}
    pre code{background:none;padding:0}
    blockquote{margin:4px 0;padding:2px 10px;border-left:3px solid rgba(199,171,255,.6);color:rgba(255,255,255,.75)}
    hr{border:none;border-top:1px solid rgba(255,255,255,.15);margin:8px 0}
    table{border-collapse:collapse;margin:4px 0 8px;font-size:12px;width:auto;max-width:100%}
    th,td{border:1px solid rgba(255,255,255,.16);padding:4px 8px;text-align:left;vertical-align:top}
    th{background:rgba(255,255,255,.08);font-weight:600}
    tr:nth-child(even) td{background:rgba(255,255,255,.03)}
    img{max-width:100%;border-radius:8px;display:block;margin:4px 0}
    .svg{margin:4px 0 8px} .svg svg{max-width:100%;height:auto;display:block}
    .blocked{font-size:11px;color:rgba(255,255,255,.45);font-style:italic}
    """

    // MARK: Blocks

    private static func body(_ markdown: String) -> String {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var out = ""
        var i = 0
        var paragraph: [String] = []

        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            out += "<p>" + paragraph.map(inline).joined(separator: "<br>") + "</p>"
            paragraph.removeAll()
        }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Fenced code (```svg renders as a picture)
            if trimmed.hasPrefix("```") {
                flushParagraph()
                let lang = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces).lowercased()
                var code: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    code.append(lines[i]); i += 1
                }
                i += 1
                let joined = code.joined(separator: "\n")
                if lang == "svg" || (lang.isEmpty && joined.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<svg")) {
                    out += "<div class=\"svg\">" + sanitizeSVG(joined) + "</div>"
                } else {
                    out += "<pre><code>" + escape(joined) + "</code></pre>"
                }
                continue
            }

            // Raw <svg> … </svg> block
            if trimmed.hasPrefix("<svg") {
                flushParagraph()
                var svg: [String] = []
                while i < lines.count {
                    svg.append(lines[i])
                    if lines[i].contains("</svg>") { i += 1; break }
                    i += 1
                }
                out += "<div class=\"svg\">" + sanitizeSVG(svg.joined(separator: "\n")) + "</div>"
                continue
            }

            if trimmed.isEmpty { flushParagraph(); i += 1; continue }

            // Table: header row, then a |---|---| separator
            if trimmed.hasPrefix("|"), i + 1 < lines.count, isTableSeparator(lines[i + 1]) {
                flushParagraph()
                let header = cells(trimmed)
                var html = "<table><thead><tr>" + header.map { "<th>\(inline($0))</th>" }.joined() + "</tr></thead><tbody>"
                i += 2
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    let row = cells(lines[i].trimmingCharacters(in: .whitespaces))
                    html += "<tr>" + row.map { "<td>\(inline($0))</td>" }.joined() + "</tr>"
                    i += 1
                }
                out += html + "</tbody></table>"
                continue
            }

            // Headings
            if let level = headingLevel(trimmed) {
                flushParagraph()
                let text = trimmed.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                out += "<h\(level)>\(inline(text))</h\(level)>"
                i += 1; continue
            }

            // Horizontal rule
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                flushParagraph(); out += "<hr>"; i += 1; continue
            }

            // Blockquote
            if trimmed.hasPrefix(">") {
                flushParagraph()
                var quote: [String] = []
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    quote.append(String(lines[i].trimmingCharacters(in: .whitespaces).dropFirst()).trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                out += "<blockquote>" + quote.map(inline).joined(separator: "<br>") + "</blockquote>"
                continue
            }

            // Lists (bulleted or numbered, one level; indented items nest visually)
            if listMarker(trimmed) != nil {
                flushParagraph()
                let ordered = listMarker(trimmed) == "ol"
                out += ordered ? "<ol>" : "<ul>"
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard let kind = listMarker(t), (kind == "ol") == ordered else { break }
                    let indent = lines[i].prefix(while: { $0 == " " }).count
                    let item = stripListMarker(t)
                    out += indent >= 2 ? "<li style=\"margin-left:16px\">\(inline(item))</li>" : "<li>\(inline(item))</li>"
                    i += 1
                }
                out += ordered ? "</ol>" : "</ul>"
                continue
            }

            paragraph.append(trimmed)
            i += 1
        }
        flushParagraph()
        return out
    }

    private static func headingLevel(_ s: String) -> Int? {
        let hashes = s.prefix(while: { $0 == "#" }).count
        guard (1...4).contains(hashes), s.dropFirst(hashes).first == " " else { return nil }
        return hashes
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix("|"), t.contains("-") else { return false }
        return t.allSatisfy { "|-: ".contains($0) }
    }

    private static func cells(_ row: String) -> [String] {
        var r = row
        if r.hasPrefix("|") { r.removeFirst() }
        if r.hasSuffix("|") { r.removeLast() }
        return r.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func listMarker(_ s: String) -> String? {
        if s.hasPrefix("- ") || s.hasPrefix("* ") || s.hasPrefix("• ") { return "ul" }
        let digits = s.prefix(while: { $0.isNumber })
        if !digits.isEmpty, s.dropFirst(digits.count).hasPrefix(". ") { return "ol" }
        return nil
    }

    private static func stripListMarker(_ s: String) -> String {
        if listMarker(s) == "ul" { return String(s.dropFirst(2)) }
        let digits = s.prefix(while: { $0.isNumber })
        return String(s.dropFirst(digits.count + 2))
    }

    // MARK: Inline

    private static func inline(_ raw: String) -> String {
        // Protect `code` spans first so their contents are not formatted.
        var codes: [String] = []
        var text = ""
        var rest = Substring(raw)
        while let open = rest.firstIndex(of: "`") {
            let after = rest.index(after: open)
            guard let close = rest[after...].firstIndex(of: "`") else { break }
            text += rest[..<open]
            codes.append(String(rest[after..<close]))
            text += "\u{0}C\(codes.count - 1)\u{0}"
            rest = rest[rest.index(after: close)...]
        }
        text += rest

        var s = escape(text)
        // Images before links: ![alt](src)
        s = replace(s, #"!\[([^\]]*)\]\(([^)\s]+)\)"#) { m in image(alt: m[1], src: unescape(m[2])) }
        s = replace(s, #"\[([^\]]+)\]\(([^)\s]+)\)"#) { m in
            let url = unescape(m[2])
            guard url.hasPrefix("https://") || url.hasPrefix("http://") else { return m[1] }
            return "<a href=\"\(escape(url))\">\(m[1])</a>"
        }
        s = replace(s, #"\*\*(.+?)\*\*"#) { "<strong>\($0[1])</strong>" }
        s = replace(s, #"(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])"#) { "<em>\($0[1])</em>" }
        s = replace(s, #"(?<!\w)_(?!\s)(.+?)(?<!\s)_(?!\w)"#) { "<em>\($0[1])</em>" }
        s = replace(s, #"~~(.+?)~~"#) { "<del>\($0[1])</del>" }
        for (index, code) in codes.enumerated() {
            s = s.replacingOccurrences(of: "\u{0}C\(index)\u{0}", with: "<code>\(escape(code))</code>")
        }
        return s
    }

    /// data: images pass through; absolute local image files are inlined; remote URLs are never loaded.
    private static func image(alt: String, src: String) -> String {
        if src.hasPrefix("data:image/") {
            return "<img alt=\"\(alt)\" src=\"\(escape(src))\">"
        }
        let path = (src.hasPrefix("file://") ? String(src.dropFirst(7)) : (src as NSString).expandingTildeInPath)
        if path.hasPrefix("/"), let data = localImage(path) {
            return "<img alt=\"\(alt)\" src=\"\(data)\">"
        }
        return "<span class=\"blocked\">[image not shown: \(escape(alt.isEmpty ? src : alt)). The chat only shows embedded or local images.]</span>"
    }

    private static func localImage(_ path: String) -> String? {
        let types = ["png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg",
                     "gif": "image/gif", "webp": "image/webp", "svg": "image/svg+xml"]
        let ext = (path as NSString).pathExtension.lowercased()
        guard let mime = types[ext],
              let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let size = attrs[.size] as? Int, size < 8_000_000,
              let data = FileManager.default.contents(atPath: path) else { return nil }
        return "data:\(mime);base64,\(data.base64EncodedString())"
    }

    // MARK: SVG sanitizing (belt and braces: scripts are already off and the network is blocked)

    static func sanitizeSVG(_ svg: String) -> String {
        var s = svg
        s = replace(s, #"(?is)<script\b.*?</script\s*>"#) { _ in "" }
        s = replace(s, #"(?is)<foreignObject\b.*?</foreignObject\s*>"#) { _ in "" }
        s = replace(s, #"(?i)\son[a-z]+\s*=\s*("[^"]*"|'[^']*'|[^\s>]+)"#) { _ in "" }
        // Keep only in-document (#id) and data: references.
        s = replace(s, #"(?i)\s(xlink:)?href\s*=\s*("(?!#|data:image/)[^"]*"|'(?!#|data:image/)[^']*')"#) { _ in "" }
        s = replace(s, #"(?i)javascript:"#) { _ in "" }
        return s
    }

    // MARK: Helpers

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func unescape(_ s: String) -> String {
        s.replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func replace(_ s: String, _ pattern: String, _ transform: ([String]) -> String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return s }
        let ns = s as NSString
        var result = ""
        var last = 0
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let groups = (0..<m.numberOfRanges).map { idx -> String in
                let r = m.range(at: idx)
                return r.location == NSNotFound ? "" : ns.substring(with: r)
            }
            result += transform(groups)
            last = m.range.location + m.range.length
        }
        result += ns.substring(from: last)
        return result
    }
}

/// A WKWebView that never scrolls itself, so the chat's own scroll view keeps the wheel.
private final class ChatBubbleWebView: WKWebView {
    override func scrollWheel(with event: NSEvent) {
        nextResponder?.scrollWheel(with: event)
    }
}

/// One assistant message, rendered with ChatMarkdown and sized to its content.
struct RichMessageView: View {
    let markdown: String
    var openLink: (URL) -> Void
    @State private var height: CGFloat = 20

    var body: some View {
        RichMessageWebView(markdown: markdown, height: $height, openLink: openLink)
            .frame(height: height)
    }
}

private struct RichMessageWebView: NSViewRepresentable {
    let markdown: String
    @Binding var height: CGFloat
    var openLink: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = ChatBubbleWebView(frame: .zero, configuration: config)
        view.setValue(false, forKey: "drawsBackground")
        view.navigationDelegate = context.coordinator
        context.coordinator.load(markdown, into: view)
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.load(markdown, into: view)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: RichMessageWebView
        private var loaded: String?

        init(_ parent: RichMessageWebView) { self.parent = parent }

        func load(_ markdown: String, into view: WKWebView) {
            guard loaded != markdown else { return }
            loaded = markdown
            view.loadHTMLString(ChatMarkdown.html(markdown), baseURL: nil)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            // Embedded images decode after load and page scripts are off (no
            // onload hooks), so re-measure a few times as they settle.
            for delay in [0.0, 0.15, 0.4, 0.9, 1.8] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak webView] in
                    if let webView { self?.measure(webView) }
                }
            }
        }

        private func measure(_ webView: WKWebView) {
            // App-evaluated script still runs while page scripts are disabled.
            webView.evaluateJavaScript("Math.max(document.body.scrollHeight, document.documentElement.scrollHeight)") { [weak self] value, _ in
                guard let self, let h = value as? CGFloat, h > 0 else { return }
                if abs(self.parent.height - h) > 0.5 { self.parent.height = ceil(h) }
            }
        }

        func webView(_ webView: WKWebView,
                     decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            // Only the initial HTML string may load inside the bubble.
            if action.navigationType == .other, action.request.url?.absoluteString == "about:blank" {
                decisionHandler(.allow); return
            }
            if action.navigationType == .linkActivated, let url = action.request.url,
               url.scheme == "https" || url.scheme == "http" {
                parent.openLink(url)
            }
            decisionHandler(.cancel)
        }
    }
}
