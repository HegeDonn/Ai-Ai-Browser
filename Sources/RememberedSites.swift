import Foundation
import WebKit

/// Private by default: all site data (cookies, cache, storage) is wiped on
/// launch and quit, except for sites the user explicitly blessed with
/// "/remember" in the address bar. The list itself is the only persistence.
struct SiteRecord: Codable {
    var host: String
    var allowPopups = false
}

enum RememberedSites {
    private static let key = "rememberedSiteRecords"
    private static let legacyKey = "rememberedSites"

    private static var records: [SiteRecord] {
        get {
            if let data = UserDefaults.standard.data(forKey: key),
               let items = try? JSONDecoder().decode([SiteRecord].self, from: data) {
                return items
            }
            // Migrate the old plain-string list (pop-ups default to off).
            if let legacy = UserDefaults.standard.stringArray(forKey: legacyKey) {
                let migrated = legacy.map { SiteRecord(host: $0) }
                save(migrated)
                UserDefaults.standard.removeObject(forKey: legacyKey)
                return migrated
            }
            return []
        }
    }

    private static func save(_ items: [SiteRecord]) {
        if let data = try? JSONEncoder().encode(items.sorted { $0.host < $1.host }) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static var all: [String] {
        records.map(\.host)
    }

    static func add(_ host: String) {
        var items = records
        guard !items.contains(where: { $0.host == host }) else { return }
        items.append(SiteRecord(host: host))
        save(items)
    }

    /// Removes any entry matching the host (exact or subdomain). Returns
    /// whether something was actually forgotten.
    @discardableResult
    static func remove(_ host: String) -> Bool {
        let before = records
        let after = before.filter { !related($0.host, host) }
        guard after.count != before.count else { return false }
        save(after)
        return true
    }

    static func isRemembered(_ host: String) -> Bool {
        records.contains { related($0.host, host) }
    }

    // Per-site pop-up permission — remembering a site does NOT grant it.
    static func allowsPopups(_ host: String) -> Bool {
        records.contains { related($0.host, host) && $0.allowPopups }
    }

    static func setAllowsPopups(_ host: String, _ allowed: Bool) {
        var items = records
        guard let index = items.firstIndex(where: { related($0.host, host) }) else { return }
        items[index].allowPopups = allowed
        save(items)
    }

    /// WebKit data records use the registrable domain ("yle.fi") while we
    /// store full hosts ("areena.yle.fi") — treat either direction of
    /// subdomain relationship as a match.
    private static func related(_ a: String, _ b: String) -> Bool {
        a == b || a.hasSuffix("." + b) || b.hasSuffix("." + a)
    }

    /// Wipes one site's data the moment its tab closes — people rarely quit
    /// the whole browser. Skips remembered sites and sites still open in
    /// another tab.
    static func purgeData(forHost host: String, keepingOpenHosts openHosts: [String]) {
        guard !isRemembered(host) else { return }
        let store = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        store.fetchDataRecords(ofTypes: types) { records in
            let doomed = records.filter { record in
                related(record.displayName, host)
                    && !all.contains { related($0, record.displayName) }
                    && !openHosts.contains { related($0, record.displayName) }
            }
            guard !doomed.isEmpty else { return }
            store.removeData(ofTypes: types, for: doomed) {}
        }
    }

    /// Deletes all website data except for remembered sites.
    static func purgeForgottenData(completion: (() -> Void)? = nil) {
        let store = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        store.fetchDataRecords(ofTypes: types) { records in
            let doomed = records.filter { record in
                !all.contains { related($0, record.displayName) }
            }
            guard !doomed.isEmpty else {
                completion?()
                return
            }
            store.removeData(ofTypes: types, for: doomed) {
                completion?()
            }
        }
    }
}
