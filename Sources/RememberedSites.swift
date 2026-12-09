import Foundation
import WebKit

extension Notification.Name {
    /// Posted whenever remembered-site data changes in a way the chrome must
    /// reflect (forgetting a site, editing its destroyed elements). Derived UI
    /// like the "let me destroy" pill observes this so it can never go stale.
    static let rememberedSitesChanged = Notification.Name("aiaiRememberedSitesChanged")
}

/// Private by default: all site data (cookies, cache, storage) is wiped on
/// launch and quit, except for sites the user explicitly blessed with
/// "/remember" in the address bar. The list itself is the only persistence.
struct SiteRecord: Codable {
    var host: String
    var allowPopups = false
    /// Whether MCP agents may interact with this remembered site without asking.
    var allowMCP = false
    /// Names of skills that run automatically each time this site loads.
    var autoSkills: [String] = []
    /// CSS selectors of elements the user destroyed here, re-hidden on load.
    var destroyed: [String] = []

    enum CodingKeys: String, CodingKey { case host, allowPopups, allowMCP, autoSkills, destroyed }

    init(host: String, allowPopups: Bool = false, allowMCP: Bool = false, autoSkills: [String] = [], destroyed: [String] = []) {
        self.host = host
        self.allowPopups = allowPopups
        self.allowMCP = allowMCP
        self.autoSkills = autoSkills
        self.destroyed = destroyed
    }

    // Tolerate older records saved before these fields existed.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        host = try c.decode(String.self, forKey: .host)
        allowPopups = (try? c.decode(Bool.self, forKey: .allowPopups)) ?? false
        allowMCP = (try? c.decode(Bool.self, forKey: .allowMCP)) ?? false
        autoSkills = (try? c.decode([String].self, forKey: .autoSkills)) ?? []
        destroyed = (try? c.decode([String].self, forKey: .destroyed)) ?? []
    }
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
        let after = before.filter { !sameSite($0.host, host) }
        guard after.count != before.count else { return false }
        save(after)
        NotificationCenter.default.post(name: .rememberedSitesChanged, object: nil)
        return true
    }

    static func isRemembered(_ host: String) -> Bool {
        records.contains { sameSite($0.host, host) }
    }

    /// The stored record host that owns `host` (exact or subdomain), or nil —
    /// so every subdomain maps to one canonical container.
    static func match(_ host: String?) -> String? {
        guard let host, !host.isEmpty else { return nil }
        return records.first { sameSite($0.host, host) }?.host
    }

    // Per-site pop-up permission — remembering a site does NOT grant it.
    static func allowsPopups(_ host: String) -> Bool {
        records.contains { sameSite($0.host, host) && $0.allowPopups }
    }

    static func setAllowsPopups(_ host: String, _ allowed: Bool) {
        var items = records
        guard let index = items.firstIndex(where: { sameSite($0.host, host) }) else { return }
        items[index].allowPopups = allowed
        save(items)
    }

    // Per-site MCP agent permission — remembering a site does NOT grant it.
    static func allowsMCP(_ host: String) -> Bool {
        records.contains { sameSite($0.host, host) && $0.allowMCP }
    }

    static func setAllowsMCP(_ host: String, _ allowed: Bool) {
        var items = records
        guard let index = items.firstIndex(where: { sameSite($0.host, host) }) else { return }
        items[index].allowMCP = allowed
        save(items)
        NotificationCenter.default.post(name: .rememberedSitesChanged, object: nil)
    }

    // Standing tasks — skills that auto-run on this remembered site.
    static func autoSkills(_ host: String) -> [String] {
        records.first { sameSite($0.host, host) }?.autoSkills ?? []
    }

    static func isAutoSkill(_ host: String, skill: String) -> Bool {
        autoSkills(host).contains(skill)
    }

    /// Every remembered site that has at least one always-on skill.
    static func standingTasks() -> [(host: String, skills: [String])] {
        records.filter { !$0.autoSkills.isEmpty }
            .sorted { $0.host < $1.host }
            .map { ($0.host, $0.autoSkills) }
    }

    static func setAutoSkill(_ host: String, skill: String, on: Bool) {
        var items = records
        guard let index = items.firstIndex(where: { sameSite($0.host, host) }) else { return }
        var list = items[index].autoSkills
        if on {
            if !list.contains(skill) { list.append(skill) }
        } else {
            list.removeAll { $0 == skill }
        }
        items[index].autoSkills = list
        save(items)
    }

    // Destroyed elements — CSS selectors re-hidden on every load of this site.
    // Stored on the site record, so "/forget" drops them along with the site.
    static func destroyed(_ host: String) -> [String] {
        records.first { sameSite($0.host, host) }?.destroyed ?? []
    }

    static func hasDestroyed(_ host: String?) -> Bool {
        guard let host else { return false }
        return !destroyed(host).isEmpty
    }

    @discardableResult
    static func addDestroyed(_ host: String, selector: String) -> Bool {
        var items = records
        guard let index = items.firstIndex(where: { sameSite($0.host, host) }),
              !items[index].destroyed.contains(selector) else { return false }
        items[index].destroyed.append(selector)
        save(items)
        NotificationCenter.default.post(name: .rememberedSitesChanged, object: nil)
        return true
    }

    static func clearDestroyed(_ host: String) {
        var items = records
        guard let index = items.firstIndex(where: { sameSite($0.host, host) }) else { return }
        items[index].destroyed.removeAll()
        save(items)
        NotificationCenter.default.post(name: .rememberedSitesChanged, object: nil)
    }

    /// Every remembered site that has destroyed elements (for Settings restore).
    static func sitesWithDestroyed() -> [String] {
        records.filter { !$0.destroyed.isEmpty }.map(\.host).sorted()
    }

    // Matching here uses the shared sameSite (SiteHost.swift) — the same
    // predicate the sealed-room routing uses, so remember/forget/purge and
    // routing can never disagree about what "the same site" means.

    /// Wipes one site's data the moment its tab closes — people rarely quit
    /// the whole browser. Skips remembered sites and sites still open in
    /// another tab.
    static func purgeData(forHost host: String, keepingOpenHosts openHosts: [String]) {
        guard !isRemembered(host) else { return }
        let store = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        store.fetchDataRecords(ofTypes: types) { records in
            let doomed = records.filter { record in
                sameSite(record.displayName, host)
                    && !all.contains { sameSite($0, record.displayName) }
                    && !openHosts.contains { sameSite($0, record.displayName) }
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
                !all.contains { sameSite($0, record.displayName) }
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
