//
//  main.swift — Ai-Ai Browser
//
//  Native macOS port of the PyQt6 original. Chromeless WKWebView browser:
//  all chrome floats above the page and hides behind Cmd+B.
//

import AppKit

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
