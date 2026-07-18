import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// The in-app help desk: answers questions about Ai-Ai using ONLY the bundled
/// help-guide.md, on-device. The hard rule — enforced in the prompt — is that
/// if the guide doesn't cover something, it says so instead of inventing an
/// answer. A browser's help must never make up features that don't exist.
enum HelpAI {

    /// The help guide, loaded once from the app bundle.
    static let guide: String = {
        guard let url = Bundle.main.url(forResource: "help-guide", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return ""
        }
        return text
    }()

    /// Render the last few turns as plain text for the prompt (a short memory
    /// so follow-ups like "why?" have context). Capped to protect the model's
    /// small context window.
    static func historyText(_ history: [HelpMessage]) -> String {
        let recent = history.suffix(6)
        guard !recent.isEmpty else { return "" }
        let lines = recent.map { ($0.isUser ? "User: " : "Assistant: ") + $0.text }
        return "Conversation so far:\n" + lines.joined(separator: "\n") + "\n\n"
    }

    /// Stream a grounded answer to `question`, then call onDone. `history` is the
    /// prior conversation for follow-up context.
    static func ask(question: String,
                    history: [HelpMessage] = [],
                    onUpdate: @escaping (String) -> Void,
                    onDone: @escaping () -> Void) {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            askOnDevice(question: question, history: history, onUpdate: onUpdate, onDone: onDone)
        } else {
            onUpdate("On-device AI needs macOS 26 or newer.")
            onDone()
        }
        #else
        onUpdate("This build was compiled without FoundationModels support.")
        onDone()
        #endif
    }

    #if canImport(FoundationModels)
    @available(macOS 26.0, *)
    private static func askOnDevice(question: String,
                                    history: [HelpMessage],
                                    onUpdate: @escaping (String) -> Void,
                                    onDone: @escaping () -> Void) {
        let model = PageAI.model()
        guard case .available = model.availability else {
            onUpdate("Turn on Apple Intelligence in System Settings to use the help assistant.")
            onDone()
            return
        }

        // The anti-hallucination contract lives here. It is repeated and blunt
        // on purpose — a small model needs the rule stated plainly.
        let session = LanguageModelSession(model: model, instructions: """
            You are the help assistant for the Ai-Ai web browser. You answer the \
            user's question using ONLY the documentation provided below. \
            Follow these rules exactly:
            - Answer the SPECIFIC question asked, in 1 to 3 plain sentences that \
            actually explain the answer. Write normal prose. Do NOT reply with a \
            list of section titles, headings, or topic labels, and do not copy \
            the documentation's headings — explain it in your own words.
            - Do not include unrelated features. If asked why the tab timer \
            exists, explain the reason; don't list other features.
            - The user may use different words than the documentation (for \
            example "timer" or "clock" for tab rot, "save" for remember, "close \
            itself" for rotting). If the documentation covers the topic under \
            ANY wording, answer from it — match the meaning, not the exact word.
            - Only if the documentation genuinely does not mention the topic at \
            all, reply exactly: "I don't have information about that." Do not \
            guess, do not invent features, do not use outside knowledge about \
            other browsers.
            - A short conversation may be provided for context. A brief \
            follow-up ("why?", "what?", "any other ways?", "how?") is about the \
            SAME topic as the user's previous question — stay on that topic. If \
            the documentation has nothing more to add on that topic, reply "I \
            don't have information about that." NEVER switch to a different, \
            unrelated feature just to have something to say.
            - Answer in English.
            """)

        let prompt = """
            Documentation:
            \(guide)

            \(historyText(history))Question: \(question.trimmingCharacters(in: .whitespacesAndNewlines))
            """

        Task { @MainActor in
            do {
                let stream = session.streamResponse(to: prompt)
                for try await partial in stream {
                    onUpdate(partial.content)
                }
            } catch {
                if let gen = error as? LanguageModelSession.GenerationError,
                   case .guardrailViolation = gen {
                    onUpdate("Apple's on-device safety filter blocked this answer.")
                } else {
                    onUpdate("The on-device model hit an error: \(error.localizedDescription)")
                }
            }
            onDone()
        }
    }
    #endif
}
