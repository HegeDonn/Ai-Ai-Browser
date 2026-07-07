import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Ask-the-page AI backed by Apple's on-device model (FoundationModels,
/// macOS 26+). No API key, no network — the model runs on the Neural Engine.
/// Requires Apple Intelligence to be enabled in System Settings.
enum PageAI {

    /// Streams the answer via onUpdate (cumulative text), then calls onDone.
    static func ask(question: String,
                    pageTitle: String,
                    pageText: String,
                    onUpdate: @escaping (String) -> Void,
                    onDone: @escaping () -> Void) {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            askOnDevice(question: question, pageTitle: pageTitle, pageText: pageText,
                        onUpdate: onUpdate, onDone: onDone)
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
                                    pageTitle: String,
                                    pageText: String,
                                    onUpdate: @escaping (String) -> Void,
                                    onDone: @escaping () -> Void) {
        let model = SystemLanguageModel.default
        guard case .available = model.availability else {
            var message = "On-device AI is unavailable right now."
            if case .unavailable(let reason) = model.availability {
                switch reason {
                case .appleIntelligenceNotEnabled:
                    message = "Turn on Apple Intelligence in System Settings to use /ai."
                case .deviceNotEligible:
                    message = "This Mac doesn't support Apple Intelligence."
                case .modelNotReady:
                    message = "The on-device model is still downloading — try again in a moment."
                @unknown default:
                    break
                }
            }
            onUpdate(message)
            onDone()
            return
        }

        // The on-device model has a small context window (~4K tokens) —
        // clip the page text rather than overflow it.
        let clippedText = String(pageText.prefix(12_000))
        let effectiveQuestion = question.trimmingCharacters(in: .whitespacesAndNewlines)

        let session = LanguageModelSession(instructions: """
            You are Ai-Ai, a small helpful assistant that lives inside a minimalist web browser. \
            The user is looking at a web page; its text is provided. Answer questions about the \
            page concisely — a short paragraph or a few bullet points at most. If no question is \
            given, summarize the page in 2-3 sentences. Always answer in English, regardless of \
            the question's or the page's language.
            """)

        let prompt = """
            Web page title: \(pageTitle)

            Web page text:
            \(clippedText)

            Question: \(effectiveQuestion.isEmpty ? "Summarize this page." : effectiveQuestion)
            """

        Task { @MainActor in
            do {
                let stream = session.streamResponse(to: prompt)
                for try await partial in stream {
                    onUpdate(partial.content)
                }
            } catch {
                onUpdate("The on-device model hit an error: \(error.localizedDescription)")
            }
            onDone()
        }
    }
    #endif
}
