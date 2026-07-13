import Foundation

/// Experimental: mask words that Apple's on-device safety guardrail tends to
/// flag, so a blocked page can be retried. Deliberately blunt — this is a
/// "let's try again" helper, not real content moderation, and it can't
/// guarantee the retry passes (the guardrail also inspects the model's output).
enum SafeText {
    static let triggers: [String] = [
        "abuse", "abused", "assault", "rape", "raped", "molest", "incest",
        "suicide", "suicidal", "self-harm", "overdose",
        "death", "dead", "dies", "died", "dying", "kill", "killed", "killing",
        "murder", "murdered", "manslaughter",
        "sex", "sexual", "sexually", "porn", "nude", "naked", "genital",
        "drug", "drugs", "cocaine", "heroin", "meth",
        "terror", "terrorist", "bomb", "shooting", "gun", "weapon",
        "coerced", "coercion", "victim", "victims", "predator", "grooming",
        "blood", "gore", "corpse", "hostage", "torture",
    ]

    /// Replace trigger words with "—", returning the cleaned text and the
    /// distinct words actually masked (to show the user what we took out).
    static func mask(_ text: String) -> (cleaned: String, removed: [String]) {
        var removed = Set<String>()
        var result = text
        for word in triggers {
            let pattern = "\\b" + NSRegularExpression.escapedPattern(for: word) + "\\b"
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
            else { continue }
            let range = NSRange(result.startIndex..., in: result)
            if regex.firstMatch(in: result, options: [], range: range) != nil {
                removed.insert(word)
                result = regex.stringByReplacingMatches(
                    in: result, options: [], range: range, withTemplate: "—")
            }
        }
        return (result, removed.sorted())
    }
}
