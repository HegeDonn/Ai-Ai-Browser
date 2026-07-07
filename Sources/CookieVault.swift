import Foundation
import WebKit

/// With tab isolation on, every tab lives in its own ephemeral data store.
/// Remembered sites still work everywhere because their cookies are kept in
/// the persistent default store (the "vault") and copied into each new tab.
enum CookieVault {

    /// Copies remembered-site cookies from the vault into a fresh tab's store.
    static func seed(into store: WKWebsiteDataStore, completion: @escaping () -> Void) {
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
            let wanted = cookies.filter { RememberedSites.isRemembered(domain(of: $0)) }
            guard !wanted.isEmpty else {
                completion()
                return
            }
            let group = DispatchGroup()
            for cookie in wanted {
                group.enter()
                store.httpCookieStore.setCookie(cookie) { group.leave() }
            }
            group.notify(queue: .main, execute: completion)
        }
    }

    /// Copies remembered-site cookies from a tab's store back into the vault
    /// (after logins, on tab close, and at quit).
    static func harvest(from store: WKWebsiteDataStore) {
        store.httpCookieStore.getAllCookies { cookies in
            let keep = cookies.filter { RememberedSites.isRemembered(domain(of: $0)) }
            let vault = WKWebsiteDataStore.default().httpCookieStore
            for cookie in keep {
                vault.setCookie(cookie)
            }
        }
    }

    private static func domain(of cookie: HTTPCookie) -> String {
        var d = cookie.domain
        if d.hasPrefix(".") { d.removeFirst() }
        return d
    }
}
