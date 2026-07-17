import Foundation

/// The mascot start page, ported from the Python version's _start_page_html().
enum StartPage {
    static func html() -> String {
        var imgTag = ""
        if let path = Bundle.main.path(forResource: "aiai-icon", ofType: "png"),
           let data = FileManager.default.contents(atPath: path) {
            let b64 = data.base64EncodedString()
            imgTag = "<img class=\"mascot\" src=\"data:image/png;base64,\(b64)\">"
        }
        return """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <title>Ai-Ai</title>
        <style>
          * { margin: 0; padding: 0; box-sizing: border-box; }
          html, body {
            height: 100%; width: 100%;
            background: #fff;
            font-family: -apple-system, "Helvetica Neue", Helvetica, sans-serif;
            display: flex; align-items: center; justify-content: center;
            -webkit-user-select: none; user-select: none;
          }
          .container { text-align: center; }
          .mascot {
            width: 260px; height: 260px;
            object-fit: contain;
            margin-bottom: 30px;
          }
          h1 {
            font-size: 62px;
            font-weight: 700;
            letter-spacing: -2px;
            color: #1d1d1f;
            margin-bottom: 12px;
          }
          .slogan {
            font-size: 22px;
            font-weight: 400;
            color: #86868b;
            letter-spacing: 0.3px;
            margin-bottom: 40px;
          }
          .hint {
            font-size: 13px;
            color: #c7c7cc;
            font-family: ui-monospace, Menlo, monospace;
          }
        </style>
        </head>
        <body>
          <div class="container">
            \(imgTag)
            <h1>Ai-Ai</h1>
            <div class="slogan">10x more sleek. 2x more AI.</div>
            <div class="hint">&#8984;B toolbar &nbsp;&middot;&nbsp; F1 shortcuts</div>
          </div>
        </body>
        </html>
        """
    }

    /// Minimal HTML escape for text interpolated into our generated pages —
    /// `errorHTML` receives navigation-derived strings a hostile page can shape.
    private static func htmlEscaped(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    static func errorHTML(message: String, url: String) -> String {
        """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8"><style>
          html, body { height:100%; display:flex; align-items:center; justify-content:center;
                       font-family:-apple-system, Helvetica, sans-serif; background:#fff; }
          .box { text-align:center; color:#86868b; }
          h2 { color:#1d1d1f; font-size:24px; margin-bottom:10px; }
          .url { font-family:ui-monospace, Menlo, monospace; font-size:13px; margin-top:14px; color:#c7c7cc; }
        </style></head><body>
          <div class="box">
            <h2>Page didn&rsquo;t load</h2>
            <div>\(htmlEscaped(message))</div>
            <div class="url">\(htmlEscaped(url))</div>
          </div>
        </body></html>
        """
    }
}
