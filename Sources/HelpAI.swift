import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// The in-app help desk: answers questions about Ai-Ai using ONLY the bundled
/// help-guide.md, on-device. Memory is the framework's own conversation
/// transcript — one persistent session across the chat — rather than replaying
/// prior messages as text, so follow-ups ("why?", "any other ways?") actually
/// track what was already said. The hard rule, in the instructions, is that if
/// the guide doesn't cover something it says so instead of inventing an answer.
enum HelpAI {

    /// The help guide, loaded once from the app bundle.
    static let guide: String = {
        guard let url = Bundle.main.url(forResource: "help-guide", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return ""
        }
        return text
    }()

    /// Instructions + grounding doc, set once when the session is created.
    private static var instructions: String {
        """
        You are the help assistant for the Ai-Ai web browser. Answer the user's \
        questions using ONLY the documentation at the end. Rules:
        - Answer the specific question in 1 to 3 plain sentences of normal prose. \
        Do NOT reply with a list of section titles, headings or topic labels, and \
        do not copy the documentation's headings — explain in your own words.
        - Match meaning over exact wording (e.g. "timer"/"clock" = tab rot, \
        "save" = remember, "close itself" = rotting).
        - This is a conversation. A brief follow-up ("why?", "what?", "any other \
        ways?", "how?") is about the SAME topic as the previous question. If the \
        user asks for another way to do something you just answered, give a \
        DIFFERENT method from the documentation — never repeat the method you \
        already gave. If there is nothing more in the documentation on that \
        topic, say "I don't have information about that." NEVER switch to an \
        unrelated feature just to have something to say.
        - If the documentation does not mention the topic at all, reply exactly \
        "I don't have information about that." Do not guess or invent features, \
        and do not use outside knowledge about other browsers.
        - Answer in English.

        Documentation:
        \(guide)
        """
    }

    /// The live session, held type-erased because its type is macOS-26-only.
    private static var sessionBox: Any?

    /// Start a fresh conversation (called when the help panel closes).
    static func reset() { sessionBox = nil }

    #if canImport(FoundationModels)
    @available(macOS 26.0, *)
    private static func session(model: SystemLanguageModel) -> LanguageModelSession {
        if let existing = sessionBox as? LanguageModelSession { return existing }
        let created = LanguageModelSession(model: model, instructions: instructions)
        sessionBox = created
        return created
    }
    #endif

    /// Stream a grounded answer to `question`, then call onDone. Memory comes
    /// from the persistent session, so no history needs to be passed in.
    static func ask(question: String,
                    onUpdate: @escaping (String) -> Void,
                    onDone: @escaping () -> Void) {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            askOnDevice(question: question, onUpdate: onUpdate, onDone: onDone)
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
                                    onUpdate: @escaping (String) -> Void,
                                    onDone: @escaping () -> Void) {
        let model = PageAI.model()
        guard case .available = model.availability else {
            onUpdate("Turn on Apple Intelligence in System Settings to use the help assistant.")
            onDone()
            return
        }

        let session = session(model: model)
        Task { @MainActor in
            do {
                for try await partial in session.streamResponse(to: question) {
                    onUpdate(partial.content)
                }
            } catch {
                if let gen = error as? LanguageModelSession.GenerationError,
                   case .guardrailViolation = gen {
                    onUpdate("Apple's on-device safety filter blocked this answer.")
                } else {
                    // Most likely the conversation outgrew the context window —
                    // start fresh so the next question works.
                    reset()
                    onUpdate("The chat got too long — I cleared it. Ask again.")
                }
            }
            onDone()
        }
    }
    #endif
}
