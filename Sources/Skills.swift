import Foundation

/// One user-authored skill: a small, reusable capability the on-device model
/// can be pointed at. Kept short on purpose — the on-device model's context is
/// tiny, so a skill teaches it *what it doesn't know*, not *how to think*.
struct Skill: Identifiable, Equatable {
    let id = UUID()
    let name: String
    let when: String     // one-line "use this when…" (tooltip + future routing)
    let body: String     // the instructions injected into the model
    var fileURL: URL?    // where it's stored (nil until saved)

    static func == (l: Skill, r: Skill) -> Bool { l.id == r.id }
}

/// Loads skills from ~/Library/Application Support/Ai-Ai/skills/*.md so the
/// user can add their own by dropping in a markdown file. Ships a few seeds on
/// first run.
enum Skills {
    static private(set) var all: [Skill] = []

    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Ai-Ai", isDirectory: true)
            .appendingPathComponent("skills", isDirectory: true)
    }

    @discardableResult
    static func load() -> [Skill] {
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        seedIfEmpty()
        let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        all = files
            .filter { $0.pathExtension == "md" }
            .compactMap(parse)
            .sorted { $0.name < $1.name }
        return all
    }

    /// Parse a `.md` with optional `--- name / when ---` frontmatter.
    private static func parse(_ url: URL) -> Skill? {
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        var name = url.deletingPathExtension().lastPathComponent
        var when = ""
        var body = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        if body.hasPrefix("---") {
            let parts = body.components(separatedBy: "---")
            if parts.count >= 3 {
                for line in parts[1].split(separator: "\n") {
                    let kv = line.split(separator: ":", maxSplits: 1).map {
                        $0.trimmingCharacters(in: .whitespaces)
                    }
                    guard kv.count == 2 else { continue }
                    if kv[0] == "name" { name = kv[1] }
                    if kv[0] == "when" { when = kv[1] }
                }
                body = parts[2...].joined(separator: "---")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        guard !body.isEmpty else { return nil }
        return Skill(name: name, when: when, body: body, fileURL: url)
    }

    /// A safe on-disk filename for a skill name.
    static func fileURL(forName name: String) -> URL {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let safe = String(name.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" })
        return folder.appendingPathComponent((safe.isEmpty ? "skill" : safe) + ".md")
    }

    /// Create or update a skill file, then reload. Renaming removes the old file.
    @discardableResult
    static func upsert(name: String, when: String, body: String, replacing existing: Skill? = nil) -> [Skill] {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = fileURL(forName: name)
        if let old = existing?.fileURL, old != target {
            try? FileManager.default.removeItem(at: old)
        }
        let content = "---\nname: \(name)\nwhen: \(when)\n---\n\(body)\n"
        try? content.write(to: target, atomically: true, encoding: .utf8)
        return load()
    }

    @discardableResult
    static func delete(_ skill: Skill) -> [Skill] {
        if let url = skill.fileURL { try? FileManager.default.removeItem(at: url) }
        return load()
    }

    private static func seedIfEmpty() {
        let fm = FileManager.default
        let existing = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        guard existing.filter({ $0.pathExtension == "md" }).isEmpty else { return }
        for (file, content) in seeds {
            try? content.write(to: folder.appendingPathComponent(file),
                               atomically: true, encoding: .utf8)
        }
    }

    private static let seeds: [(String, String)] = [
        ("summarize.md", """
        ---
        name: summarize
        when: user wants the gist of the page
        ---
        Summarize the page in 3 short sentences. Neutral tone, no preamble,
        don't start with "This page".
        """),
        ("key-points.md", """
        ---
        name: key-points
        when: user wants the main points as a list
        ---
        Pull the 5 most important points from the page as short bullets.
        No intro line — just the bullets.
        """),
        ("explain.md", """
        ---
        name: explain
        when: the page is technical or dense
        ---
        Explain what this page is about in plain language, as if to a smart
        friend who isn't an expert. Keep it to one short paragraph.
        """),
    ]
}
