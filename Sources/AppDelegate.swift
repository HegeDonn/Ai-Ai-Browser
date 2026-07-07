import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    var controller: BrowserWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Private by default: wipe all site data except "/remember"ed sites.
        // Runs at launch (reliable even after a crash) and again at quit.
        RememberedSites.purgeForgottenData()

        let controller = BrowserWindowController()
        self.controller = controller
        NSApp.mainMenu = MainMenu.build(controller: controller)
        controller.showWindow()
        NSApp.activate(ignoringOtherApps: true)
    }

    // Links opened from other apps when Ai-Ai is the default browser.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let controller else { return }
        for url in urls {
            controller.tabManager.newTab(url: url)
        }
        controller.showWindow()
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller?.tabManager.saveSession()
        // Save remembered-site logins from isolated tabs, then purge the rest.
        if AppSettings.shared.isolateTabs, let tabs = controller?.tabManager.tabs {
            for tab in tabs {
                CookieVault.harvest(from: tab.webView.configuration.websiteDataStore)
            }
        }
        RememberedSites.purgeForgottenData()
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }
}
