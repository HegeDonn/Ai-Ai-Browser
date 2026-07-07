import AppKit

/// Programmatic main menu. Menu key equivalents are the canonical macOS way
/// to get shortcuts that respect keyboard layouts (the Python version needed
/// Finnish-layout workarounds; this doesn't).
enum MainMenu {

    static func build(controller: BrowserWindowController) -> NSMenu {
        let main = NSMenu()

        main.addItem(submenu(appMenu(), title: "Ai-Ai Browser"))
        main.addItem(submenu(fileMenu(controller), title: "File"))
        main.addItem(submenu(editMenu(), title: "Edit"))
        main.addItem(submenu(viewMenu(controller), title: "View"))
        main.addItem(submenu(historyMenu(controller), title: "History"))
        main.addItem(submenu(windowMenu(controller), title: "Window"))
        main.addItem(submenu(helpMenu(controller), title: "Help"))

        return main
    }

    // MARK: - Menus

    private static func appMenu() -> NSMenu {
        let menu = NSMenu(title: "Ai-Ai Browser")
        menu.addItem(item("About Ai-Ai Browser",
                          action: #selector(NSApplication.orderFrontStandardAboutPanel(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Hide Ai-Ai Browser",
                          action: #selector(NSApplication.hide(_:)), key: "h"))
        menu.addItem(item("Hide Others",
                          action: #selector(NSApplication.hideOtherApplications(_:)),
                          key: "h", modifiers: [.command, .option]))
        menu.addItem(.separator())
        menu.addItem(item("Quit Ai-Ai Browser",
                          action: #selector(NSApplication.terminate(_:)), key: "q"))
        return menu
    }

    private static func fileMenu(_ c: BrowserWindowController) -> NSMenu {
        let menu = NSMenu(title: "File")
        menu.addItem(item("New Tab",
                          action: #selector(BrowserWindowController.newTabAction(_:)),
                          key: "t", target: c))
        menu.addItem(.separator())
        menu.addItem(item("Close Tab",
                          action: #selector(BrowserWindowController.closeTabAction(_:)),
                          key: "w", target: c))
        return menu
    }

    private static func editMenu() -> NSMenu {
        let menu = NSMenu(title: "Edit")
        menu.addItem(item("Undo", action: Selector(("undo:")), key: "z"))
        menu.addItem(item("Redo", action: Selector(("redo:")), key: "z",
                          modifiers: [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(item("Cut", action: #selector(NSText.cut(_:)), key: "x"))
        menu.addItem(item("Copy", action: #selector(NSText.copy(_:)), key: "c"))
        menu.addItem(item("Paste", action: #selector(NSText.paste(_:)), key: "v"))
        menu.addItem(item("Select All", action: #selector(NSText.selectAll(_:)), key: "a"))
        return menu
    }

    private static func viewMenu(_ c: BrowserWindowController) -> NSMenu {
        let menu = NSMenu(title: "View")
        menu.addItem(item("Toggle Toolbar",
                          action: #selector(BrowserWindowController.toggleChromeAction(_:)),
                          key: "b", target: c))
        menu.addItem(.separator())
        menu.addItem(item("Reload Page",
                          action: #selector(BrowserWindowController.reloadAction(_:)),
                          key: "r", target: c))
        menu.addItem(item("Find in Page…",
                          action: #selector(BrowserWindowController.findAction(_:)),
                          key: "f", target: c))
        menu.addItem(.separator())
        menu.addItem(item("Zoom In",
                          action: #selector(BrowserWindowController.zoomInAction(_:)),
                          key: "+", target: c))
        menu.addItem(item("Zoom Out",
                          action: #selector(BrowserWindowController.zoomOutAction(_:)),
                          key: "-", target: c))
        menu.addItem(item("Actual Size",
                          action: #selector(BrowserWindowController.actualSizeAction(_:)),
                          key: "0", target: c))
        menu.addItem(.separator())
        menu.addItem(item("Enter Full Screen",
                          action: #selector(BrowserWindowController.toggleFullScreenAction(_:)),
                          key: "f", modifiers: [.command, .control], target: c))
        return menu
    }

    private static func historyMenu(_ c: BrowserWindowController) -> NSMenu {
        let menu = NSMenu(title: "History")
        menu.addItem(item("Back",
                          action: #selector(BrowserWindowController.backAction(_:)),
                          key: key(NSLeftArrowFunctionKey),
                          modifiers: [.command, .option], target: c))
        menu.addItem(item("Forward",
                          action: #selector(BrowserWindowController.forwardAction(_:)),
                          key: key(NSRightArrowFunctionKey),
                          modifiers: [.command, .option], target: c))
        menu.addItem(.separator())
        // Safari-style equivalents too, for muscle memory.
        menu.addItem(item("Back (bracket)",
                          action: #selector(BrowserWindowController.backAction(_:)),
                          key: "[", target: c, hidden: true))
        menu.addItem(item("Forward (bracket)",
                          action: #selector(BrowserWindowController.forwardAction(_:)),
                          key: "]", target: c, hidden: true))
        return menu
    }

    private static func windowMenu(_ c: BrowserWindowController) -> NSMenu {
        let menu = NSMenu(title: "Window")
        menu.addItem(item("Minimize",
                          action: #selector(NSWindow.performMiniaturize(_:)), key: "m"))
        menu.addItem(item("Zoom", action: #selector(NSWindow.performZoom(_:))))
        menu.addItem(.separator())
        let next = item("Show Next Tab",
                        action: #selector(BrowserWindowController.nextTabAction(_:)),
                        key: "\t", modifiers: [.control], target: c)
        menu.addItem(next)
        let previous = item("Show Previous Tab",
                            action: #selector(BrowserWindowController.previousTabAction(_:)),
                            key: "\t", modifiers: [.control, .shift], target: c)
        menu.addItem(previous)
        return menu
    }

    private static func helpMenu(_ c: BrowserWindowController) -> NSMenu {
        let menu = NSMenu(title: "Help")
        let f1 = item("Keyboard Shortcuts",
                      action: #selector(BrowserWindowController.toggleHelpAction(_:)),
                      key: key(NSF1FunctionKey), modifiers: [.function], target: c)
        menu.addItem(f1)
        menu.addItem(item("Keyboard Shortcuts (⌘/)",
                          action: #selector(BrowserWindowController.toggleHelpAction(_:)),
                          key: "/", target: c, hidden: true))
        return menu
    }

    // MARK: - Helpers

    private static func submenu(_ menu: NSMenu, title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    private static func item(_ title: String,
                             action: Selector,
                             key: String = "",
                             modifiers: NSEvent.ModifierFlags = [.command],
                             target: AnyObject? = nil,
                             hidden: Bool = false) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = key.isEmpty ? [] : modifiers
        item.target = target
        item.isHidden = hidden
        item.allowsKeyEquivalentWhenHidden = hidden
        return item
    }

    private static func key(_ functionKey: Int) -> String {
        guard let scalar = UnicodeScalar(UInt16(functionKey)) else { return "" }
        return String(Character(scalar))
    }
}
