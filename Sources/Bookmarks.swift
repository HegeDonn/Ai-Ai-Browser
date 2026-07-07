import Foundation

struct Bookmark: Codable, Equatable, Identifiable {
    var name: String
    var url: String
    var id: String { url }
}

/// Bookmarks — like /remember, memory as an explicit command. A flat list,
/// no folders. Stored as JSON in preferences.
enum Bookmarks {
    private static let key = "bookmarks"

    static var all: [Bookmark] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let items = try? JSONDecoder().decode([Bookmark].self, from: data) else { return [] }
        return items
    }

    static func contains(_ url: String) -> Bool {
        all.contains { $0.url == url }
    }

    static func add(name: String, url: String) {
        var items = all
        guard !items.contains(where: { $0.url == url }) else { return }
        items.append(Bookmark(name: name, url: url))
        save(items)
    }

    static func rename(url: String, to name: String) {
        var items = all
        guard let index = items.firstIndex(where: { $0.url == url }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        items[index].name = trimmed.isEmpty ? items[index].name : trimmed
        save(items)
    }

    static func remove(url: String) {
        save(all.filter { $0.url != url })
    }

    private static func save(_ items: [Bookmark]) {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

/// Inline address-bar completion, drawn from the browser's deliberate memory:
/// remembered sites and bookmarked hosts. Nothing is suggested that the user
/// didn't explicitly save.
enum AddressCompleter {
    static func candidate(for prefix: String) -> String? {
        let p = prefix.lowercased()
        guard !p.isEmpty else { return nil }

        var hosts = RememberedSites.all
        for bookmark in Bookmarks.all {
            if var host = URL(string: bookmark.url)?.host {
                if host.hasPrefix("www.") { host.removeFirst(4) }
                hosts.append(host)
            }
        }
        return hosts
            .filter { $0.lowercased().hasPrefix(p) && $0.lowercased() != p }
            .sorted { $0.count < $1.count }
            .first
    }
}
