import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    var controller: BrowserWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Private by default: wipe all site data except "/remember"ed sites.
        // Runs at launch (reliable even after a crash) and again at quit.
        RememberedSites.purgeForgottenData()
        // Delete any leftover per-site container whose site is no longer mapped.
        SiteStores.purgeOrphans()

        let controller = BrowserWindowController()
        self.controller = controller
        MCPServer.shared.configure(controller: controller)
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
        MCPServer.shared.stop()
        controller?.tabManager.saveSession()
        // Remembered sites persist in their own containers automatically; just
        // wipe everything that isn't remembered from the default store.
        RememberedSites.purgeForgottenData()
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }
}
