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
        // Custom cell that selects the whole string when editing begins, so a
        // click focuses-and-selects instead of dropping a caret.
        let cell = SelectAllTextFieldCell(textCell: "")
        cell.isEditable = true
        cell.isSelectable = true
        cell.isScrollable = true
        cell.wraps = false
        field.cell = cell
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13)
        field.textColor = .white
        field.lineBreakMode = .byTruncatingTail
        field.usesSingleLineMode = true
        field.delegate = context.coordinator
        // Focusing programmatically fills the field with the full URL, which
        // doesn't fire textDidChange — reset suggestion state explicitly so
        // stale pills can't linger over the new text.
        field.onFocus = { [weak field] in
            guard let field else { return }
            context.coordinator.fieldDidFocus(field)
        }
        return field
    }

    func updateNSView(_ field: SmartTextField, context: Context) {
        let coordinator = context.coordinator
        coordinator.chrome = chrome

        let modal = chrome.findMode || chrome.aiMode
        field.fullURL = modal ? "" : tab.urlString
        let placeholder: String
        if chrome.aiMode {
            if let skill = chrome.selectedSkill {
                placeholder = "\(skill.name) ▸ add a task, or ↵ to run  (Esc to leave)"
            } else {
                placeholder = "Ask Ai-Ai, or pick a skill…  (Esc to leave)"
            }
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

        // Don't stomp the text while the user is editing — EXCEPT when the
        // shown tab itself changed (card click in the tabs window while the
        // field held focus): a stale URL over the new page is worse than a
        // dropped edit.
        let tabChanged = coordinator.lastTabID != tab.id
        coordinator.lastTabID = tab.id
        if field.currentEditor() == nil || (tabChanged && !modal) {
            field.stringValue = modal ? "" : displayURL(tab.urlString)
        }

        // Focus requests from Cmd+B / Cmd+T / Cmd+F. With the detachable
        // chrome there can be two of these fields alive (main dock + tabs
        // window bar) — only the visible one takes the focus, and its window
        // is made key so typing actually lands in it.
        if chrome.urlBarFocusToken != coordinator.lastFocusToken {
            coordinator.lastFocusToken = chrome.urlBarFocusToken
            DispatchQueue.main.async {
                guard !field.isHiddenOrHasHiddenAncestor, let window = field.window else { return }
                window.makeKeyAndOrderFront(nil)
                window.makeFirstResponder(field)
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        /// All address-bar commands, alphabetical — the ↑/↓ cycle order.
        static let commands = ["/ai", "/antigravity", "/bookmark", "/claude", "/destroy",
                               "/forget", "/help", "/mcp", "/pause", "/remember",
                               "/resume", "/settings", "/skills", "/tabs"]

        var chrome: ChromeModel
        var lastFocusToken = 0
        /// The tab whose URL the field last showed — a change forces a text
        /// sync even mid-edit (see updateNSView).
        var lastTabID: UUID?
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
                clearSuggestions()
                chrome.actions.enterAI()
                return
            }

            // Inline autocomplete — while typing forward, never on delete.
            if !chrome.aiMode,
               !text.isEmpty,
               text.count > typedText.count,
               let editor = field.currentEditor(),
               editor.selectedRange.length == 0,
               editor.selectedRange.location == text.count {
                // Commands complete like domains do: "/b" → "/bookmark".
                let completion: String?
                if text.hasPrefix("/") {
                    completion = Self.commands.first { $0.hasPrefix(text) && $0 != text }
                } else {
                    completion = AddressCompleter.candidate(for: text)
                }
                if let completion {
                    field.stringValue = completion
                    // Select the appended part so the next keystroke replaces it.
                    editor.selectedRange = NSRange(location: text.count,
                                                   length: completion.count - text.count)
                }
            }

            updateSuggestions(for: field)
        }

        /// Path pills: shown when the (possibly just-completed) text is a
        /// saved root that has deeper bookmarked destinations.
        private func updateSuggestions(for field: NSTextField) {
            chrome.suggestionSelection = nil
            let current = field.stringValue
            guard !chrome.aiMode, !chrome.findMode,
                  !current.isEmpty, !current.hasPrefix("/"),
                  AddressCompleter.isKnownRoot(current)
            else {
                chrome.suggestionRoot = nil
                chrome.pathSuggestions = []
                return
            }
            chrome.suggestionRoot = current
            chrome.pathSuggestions = AddressCompleter.paths(forRoot: current)
        }

        private func clearSuggestions() {
            chrome.suggestionRoot = nil
            chrome.pathSuggestions = []
            chrome.suggestionSelection = nil
        }

        /// Focus reset: no stale pills, and the first keystroke (which
        /// replaces the select-all) counts as forward typing so completion
        /// fires immediately.
        func fieldDidFocus(_ field: NSTextField) {
            clearSuggestions()
            typedText = ""
            chrome.urlBarEditing = true
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard let field = control as? SmartTextField else { return false }

            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                if chrome.aiMode {
                    chrome.actions.askAI(field.stringValue)
                    field.stringValue = ""
                } else if chrome.findMode {
                    chrome.actions.findNext(field.stringValue)
                } else if let selection = chrome.suggestionSelection,
                          selection < chrome.pathSuggestions.count,
                          let root = chrome.suggestionRoot {
                    // Enter with a pill highlighted → go to root + path.
                    let target = root + chrome.pathSuggestions[selection].path
                    clearSuggestions()
                    chrome.actions.navigate(target)
                } else if field.stringValue.trimmingCharacters(in: .whitespaces) == "/ai" {
                    // "/ai" reached via completion or cycling + Enter.
                    field.stringValue = ""
                    chrome.actions.enterAI()
                } else {
                    chrome.actions.navigate(field.stringValue)
                }
                return true
            }

            // Tab accepts an inline command completion (adding a trailing space
            // for commands that take a prompt like /antigravity or /claude).
            if commandSelector == #selector(NSResponder.insertTab(_:)),
               !chrome.findMode, !chrome.aiMode,
               field.stringValue.hasPrefix("/"),
               let editor = field.currentEditor() {
                let value = field.stringValue
                let takesPrompt = value == "/antigravity" || value == "/claude" || value == "/mcp"
                let accepted = takesPrompt ? value + " " : value
                field.stringValue = accepted
                typedText = accepted
                editor.selectedRange = NSRange(location: accepted.count, length: 0)
                return true
            }

            // → / ← select the path suggestion pills. One → is enough: if
            // the inline completion's remainder is still selected, accept it
            // and highlight the first pill in the same stroke. Mid-text
            // cursor movement stays untouched.
            if commandSelector == #selector(NSResponder.moveRight(_:)),
               !chrome.findMode, !chrome.aiMode,
               !chrome.pathSuggestions.isEmpty,
               let editor = field.currentEditor() {
                let range = editor.selectedRange
                let end = field.stringValue.count
                let caretAtEnd = range.length == 0 && range.location == end
                let selectionToEnd = range.length > 0 && range.location + range.length == end
                if caretAtEnd || selectionToEnd {
                    if selectionToEnd {
                        editor.selectedRange = NSRange(location: end, length: 0)
                    }
                    let count = chrome.pathSuggestions.count
                    chrome.suggestionSelection = ((chrome.suggestionSelection ?? -1) + 1) % count
                    return true
                }
            }
            if commandSelector == #selector(NSResponder.moveLeft(_:)),
               let selection = chrome.suggestionSelection {
                chrome.suggestionSelection = selection > 0 ? selection - 1 : nil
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
            clearSuggestions()
            chrome.urlBarEditing = false
            if !chrome.findMode {
                field.stringValue = displayURL(field.fullURL)
            }
        }
    }
}

/// NSTextField that swaps domain ↔ full URL on focus. The whole string is
/// selected on focus via SelectAllTextFieldCell.
final class SmartTextField: NSTextField {
    var fullURL = ""
    var onFocus: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        // Set the full URL *before* editing begins, so the cell selects the
        // full string (not the shortened domain).
        if fullURL.isEmpty || fullURL == aboutBlank {
            stringValue = ""
        } else {
            stringValue = fullURL
        }
        let ok = super.becomeFirstResponder()
        if ok {
            onFocus?()
            (currentEditor() as? NSTextView)?.insertionPointColor = .white
        }
        return ok
    }

    override func mouseDown(with event: NSEvent) {
        // Clicking the address bar selects the whole URL (Safari-style) so you
        // can immediately type a new address or a "/ai" command. The field
        // almost always already holds focus here, so a "select on first focus"
        // check never fires — we let super place the caret, then select all.
        super.mouseDown(with: event)
        if currentEditor() == nil { window?.makeFirstResponder(self) }
        currentEditor()?.selectAll(nil)
    }
}

/// Selects the whole string when editing begins from a keyboard/programmatic
/// focus (Cmd+B). Mouse-click select-all is handled in SmartTextField.mouseDown
/// so the focusing click also selects everything.
final class SelectAllTextFieldCell: NSTextFieldCell {
    override func select(withFrame rect: NSRect, in controlView: NSView,
                         editor textObj: NSText, delegate: Any?,
                         start selStart: Int, length selLength: Int) {
        let full = (stringValue as NSString).length
        super.select(withFrame: rect, in: controlView, editor: textObj,
                     delegate: delegate, start: 0, length: full)
    }
}
