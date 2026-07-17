import Foundation
import WebKit

/// Per-remembered-site persistent containers.
///
/// Each `/remember`ed site gets its own on-disk `WKWebsiteDataStore` (keyed by a
/// stable UUID), fully isolated from every other site and from the default
/// store. That is how a remembered site keeps its IndexedDB, localStorage and
/// login across launches — while its cookies live *only* in its own container
/// and never ride along into any other site's tab.
///
/// Non-remembered sites get a fresh ephemeral store that evaporates with the
/// tab, so ordinary browsing stays private and leaves nothing on disk.
///
/// This replaces the old CookieVault model, which persisted only cookies and
/// (worse) copied a remembered site's cookies into *every* new tab — spreading
/// exactly the identity that lets trackers follow you around.
enum SiteStores {
    private static let mapKey = "siteStoreIDs"   // [canonicalHost: uuidString]

    /// Live store instances, so every tab of one site shares the same store.
    private static var live: [String: WKWebsiteDataStore] = [:]

    private static var map: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: mapKey) as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: mapKey) }
    }

    /// The remembered-list entry that owns `host` (handles subdomains), or nil.
    static func canonicalRememberedHost(for host: String?) -> String? {
        RememberedSites.match(host)
    }

    /// The data store a tab pointed at `host` should use: that site's own
    /// persistent container if it's remembered, otherwise a fresh ephemeral one.
    static func store(forHost host: String?) -> WKWebsiteDataStore {
        guard let owner = canonicalRememberedHost(for: host) else {
            return .nonPersistent()
        }
        return container(for: owner)
    }

    /// The persistent container for a remembered host, created on first use and
    /// reused (same UUID) across tabs and launches.
    static func container(for owner: String) -> WKWebsiteDataStore {
        if let store = live[owner] { return store }
        var m = map
        let uuid: UUID
        if let saved = m[owner], let u = UUID(uuidString: saved) {
            uuid = u
        } else {
            uuid = UUID()
            m[owner] = uuid.uuidString
            map = m
        }
        let store = WKWebsiteDataStore(forIdentifier: uuid)
        live[owner] = store
        return store
    }

    /// Copy `host`'s cookies from an ephemeral store into its container, so a
    /// login made *before* `/remember` survives the switch. IndexedDB built up
    /// beforehand can't be copied — WebKit has no export API — but everything
    /// from here on persists.
    static func adoptCookies(forHost host: String,
                             from source: WKWebsiteDataStore,
                             completion: @escaping () -> Void) {
        let dest = container(for: canonicalRememberedHost(for: host) ?? host).httpCookieStore
        source.httpCookieStore.getAllCookies { cookies in
            let mine = cookies.filter { sameSite(domain(of: $0), host) }   // SiteHost.swift
            guard !mine.isEmpty else { completion(); return }
            let group = DispatchGroup()
            for cookie in mine {
                group.enter()
                dest.setCookie(cookie) { group.leave() }
            }
            group.notify(queue: .main, execute: completion)
        }
    }

    /// Forget a site: drop its container mapping and delete its on-disk data.
    /// Callers must pass the canonical owner, resolved *before* removing the
    /// remembered record — after removal `canonicalRememberedHost` returns nil,
    /// so a lookup here would miss subdomains and leak the container.
    static func forget(host owner: String) {
        live[owner] = nil
        var m = map
        guard let saved = m.removeValue(forKey: owner) else { return }
        // Drop the mapping even if the UUID string is corrupt, so purgeOrphans
        // can reap the directory on next launch instead of protecting it.
        map = m
        guard let uuid = UUID(uuidString: saved) else { return }
        WKWebsiteDataStore.remove(forIdentifier: uuid) { _ in }
    }

    /// On launch, delete any container whose site is no longer mapped (e.g. it
    /// was forgotten while its store was still in use, or a stale UUID).
    static func purgeOrphans() {
        let keep = Set(map.values.compactMap { UUID(uuidString: $0) })
        WKWebsiteDataStore.fetchAllDataStoreIdentifiers { ids in
            for id in ids where !keep.contains(id) {
                WKWebsiteDataStore.remove(forIdentifier: id) { _ in }
            }
        }
    }

    // The same-site predicate lives in SiteHost.swift — one definition shared
    // with the purge logic, so routing and forgetting can never disagree.

    private static func domain(of cookie: HTTPCookie) -> String {
        var d = cookie.domain
        if d.hasPrefix(".") { d.removeFirst() }
        return d
    }
}
