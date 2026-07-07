import AppKit
import SwiftUI

/// The smart URL bar: shows the bare domain when unfocused, reveals the full
/// URL (selected) on focus. Doubles as the find-in-page field (Cmd+F), same
/// as the Python version.
///
/// An NSTextField wrapped for SwiftUI — programmatic focus and select-all
/// need real AppKit control.
struct URLBarField: NSViewRepresentable {
    @ObservedObject var tab: BrowserTab
    @ObservedObject var chrome: ChromeModel

    func makeCoordinator() -> Coordinator {
        Coordinator(chrome: chrome)
    }

    func makeNSView(context: Context) -> SmartTextField {
        let field = SmartTextField()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13)
        field.textColor = .white
        field.lineBreakMode = .byTruncatingTail
        field.usesSingleLineMode = true
        if let cell = field.cell as? NSTextFieldCell {
            cell.isScrollable = true
            cell.wraps = false
        }
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: SmartTextField, context: Context) {
        let coordinator = context.coordinator
        coordinator.chrome = chrome

        let modal = chrome.findMode || chrome.aiMode
        field.fullURL = modal ? "" : tab.urlString
        let placeholder: String
        if chrome.aiMode {
            placeholder = "Ask Ai-Ai about this page…  (Esc to leave)"
        } else if chrome.findMode {
            placeholder = "Find in page…"
        } else {
            placeholder = "Search or enter URL…"
        }
        field.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [
                .foregroundColor: NSColor.white.withAlphaComponent(0.35),
                .font: NSFont.systemFont(ofSize: 13),
            ]
        )

        // Don't stomp the text while the user is editing.
        if field.currentEditor() == nil {
            field.stringValue = modal ? "" : domainOnly(tab.urlString)
        }

        // Focus requests from Cmd+L / Cmd+T / Cmd+F.
        if chrome.urlBarFocusToken != coordinator.lastFocusToken {
            coordinator.lastFocusToken = chrome.urlBarFocusToken
            DispatchQueue.main.async {
                field.window?.makeFirstResponder(field)
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        /// All address-bar commands, alphabetical — the ↑/↓ cycle order.
        static let commands = ["/ai", "/bookmark", "/forget", "/help", "/remember", "/settings"]

        var chrome: ChromeModel
        var lastFocusToken = 0
        /// The text the user actually typed (pre-completion), to tell
        /// forward typing apart from deleting.
        private var typedText = ""

        init(chrome: ChromeModel) {
            self.chrome = chrome
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            if chrome.findMode {
                chrome.actions.findLive(field.stringValue)
                return
            }
            let text = field.stringValue
            defer { typedText = text }

            // Typing "/ai" in normal mode summons the AI.
            if !chrome.aiMode, text == "/ai" {
                field.stringValue = ""
                chrome.actions.enterAI()
                return
            }

            // Inline autocomplete — while typing forward, never on delete.
            guard !chrome.aiMode,
                  !text.isEmpty,
                  text.count > typedText.count,
                  let editor = field.currentEditor(),
                  editor.selectedRange.length == 0,
                  editor.selectedRange.location == text.count
            else { return }

            // Commands complete like domains do: "/b" → "/bookmark".
            let completion: String?
            if text.hasPrefix("/") {
                completion = Self.commands.first { $0.hasPrefix(text) && $0 != text }
            } else {
                completion = AddressCompleter.candidate(for: text)
            }
            guard let completion else { return }

            field.stringValue = completion
            // Select the appended part so the next keystroke replaces it.
            editor.selectedRange = NSRange(location: text.count,
                                           length: completion.count - text.count)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard let field = control as? SmartTextField else { return false }

            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                if chrome.aiMode {
                    chrome.actions.askAI(field.stringValue)
                    field.stringValue = ""
                } else if chrome.findMode {
                    chrome.actions.findNext(field.stringValue)
                } else if field.stringValue.trimmingCharacters(in: .whitespaces) == "/ai" {
                    // "/ai" reached via completion or cycling + Enter.
                    field.stringValue = ""
                    chrome.actions.enterAI()
                } else {
                    chrome.actions.navigate(field.stringValue)
                }
                return true
            }

            // ↑/↓ browse the command list once a "/" is in the bar.
            let isDown = commandSelector == #selector(NSResponder.moveDown(_:))
            let isUp = commandSelector == #selector(NSResponder.moveUp(_:))
            if (isDown || isUp), !chrome.findMode, !chrome.aiMode,
               field.stringValue.hasPrefix("/") {
                let commands = Self.commands
                let text = field.stringValue
                let next: Int
                if let current = commands.firstIndex(where: { $0 == text || $0.hasPrefix(text) }) {
                    // From an exact command step to the neighbour; from a
                    // partial prefix start at its first match.
                    if commands[current] == text {
                        next = (current + (isDown ? 1 : -1) + commands.count) % commands.count
                    } else {
                        next = current
                    }
                } else {
                    next = isDown ? 0 : commands.count - 1
                }
                field.stringValue = commands[next]
                field.currentEditor()?.selectedRange =
                    NSRange(location: commands[next].count, length: 0)
                return true
            }

            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                if chrome.aiMode {
                    // Esc leaves AI mode but keeps the toolbar and focus.
                    chrome.actions.exitAI()
                    return true
                }
                if chrome.findMode {
                    chrome.actions.exitFind()
                }
                chrome.actions.blurURLBar()
                return true
            }
            return false
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? SmartTextField else { return }
            if !chrome.findMode {
                field.stringValue = domainOnly(field.fullURL)
            }
        }
    }
}

/// NSTextField that swaps domain ↔ full URL on focus and selects all.
final class SmartTextField: NSTextField {
    var fullURL = ""

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok {
            if fullURL.isEmpty || fullURL == "about:blank" {
                stringValue = ""
            } else {
                stringValue = fullURL
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, let editor = self.currentEditor() else { return }
                editor.selectAll(nil)
                (editor as? NSTextView)?.insertionPointColor = .white
            }
        }
        return ok
    }
}
