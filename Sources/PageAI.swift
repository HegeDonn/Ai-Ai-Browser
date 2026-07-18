import Foundation
import NaturalLanguage
#if canImport(FoundationModels)
import FoundationModels
#endif

/// How an AI request ended, so the caller can react (e.g. offer a retry when
/// Apple's safety guardrail blocks the page).
enum PageAIResult {
    case finished          // streamed an answer (or a plain error message)
    case guardrail         // Apple's on-device safety filter refused
}

/// Ask-the-page AI backed by Apple's on-device model (FoundationModels,
/// macOS 26+). No API key, no network — the model runs on the Neural Engine.
/// Requires Apple Intelligence to be enabled in System Settings.
enum PageAI {

    /// Fallback only — used if the model can't tell us its languages. The live
    /// list below is authoritative.
    static let fallbackSupportedLanguages: Set<String> = [
        "en", "fr", "de", "it", "es", "pt", "ja", "ko", "zh",
        "da", "nl", "nb", "no", "sv", "tr", "vi",
    ]

    /// The languages the on-device model *actually* supports right now, queried
    /// from the model — so when Apple ships an update that adds a language, we
    /// pick it up automatically instead of assuming from a stale list.
    static var supportedLanguageCodes: Set<String> {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            let codes = SystemLanguageModel.default.supportedLanguages
                .compactMap { $0.languageCode?.identifier }
            if !codes.isEmpty { return Set(codes) }
        }
        #endif
        return fallbackSupportedLanguages
    }

    /// A super-light, no-inference check that the page is in a language the
    /// model can handle. `NLLanguageRecognizer` runs in microseconds.
    static func languageSupported(_ text: String) -> Bool {
        guard text.count > 40 else { return true }   // too short to judge — allow
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let language = recognizer.dominantLanguage else { return true }
        let code = String(language.rawValue.prefix(2))
        return supportedLanguageCodes.contains(code)
    }

    #if canImport(FoundationModels)
    /// The model to use, honoring the experimental "permissive AI" setting.
    /// Permissive mode uses Apple's relaxed content-transformation guardrails so
    /// ordinary pages get falsely blocked as "unsafe" less often.
    @available(macOS 26.0, *)
    static func model() -> SystemLanguageModel {
        let guardrails: SystemLanguageModel.Guardrails =
            AppSettings.shared.permissiveAI ? .permissiveContentTransformations : .default
        return SystemLanguageModel(useCase: .general, guardrails: guardrails)
    }

    /// How many characters of page text to send, derived from the model's own
    /// context window (tokens) so we adapt automatically if Apple ever grows it.
    @available(macOS 26.0, *)
    static func pageTextBudget() -> Int {
        // ~3 chars/token, reserving room for instructions + question + answer.
        max(4_000, (SystemLanguageModel.default.contextSize - 1024) * 3)
    }
    #endif

    /// Whether the on-device model is usable right now (Apple Intelligence on,
    /// device eligible, model downloaded). Cheap — no inference.
    static var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability { return true }
            return false
        }
        return false
        #else
        return false
        #endif
    }

    /// Streams the answer via onUpdate (cumulative text), then calls onDone
    /// with how it ended. `skill`, when present, is a small set of extra
    /// instructions from the active skill (see Skills.swift).
    static func ask(question: String,
                    pageTitle: String,
                    pageText: String,
                    skill: String? = nil,
                    onUpdate: @escaping (String) -> Void,
                    onDone: @escaping (PageAIResult) -> Void) {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            askOnDevice(question: question, pageTitle: pageTitle, pageText: pageText,
                        skill: skill, onUpdate: onUpdate, onDone: onDone)
        } else {
            onUpdate("On-device AI needs macOS 26 or newer.")
            onDone(.finished)
        }
        #else
        onUpdate("This build was compiled without FoundationModels support.")
        onDone(.finished)
        #endif
    }

    #if canImport(FoundationModels)
    @available(macOS 26.0, *)
    private static func askOnDevice(question: String,
                                    pageTitle: String,
                                    pageText: String,
                                    skill: String?,
                                    onUpdate: @escaping (String) -> Void,
                                    onDone: @escaping (PageAIResult) -> Void) {
        let model = Self.model()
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
            onDone(.finished)
            return
        }

        // Clip the page text to the model's actual context budget rather than
        // overflowing it (the budget scales with contextSize automatically).
        let clippedText = String(pageText.prefix(Self.pageTextBudget()))
        let effectiveQuestion = question.trimmingCharacters(in: .whitespacesAndNewlines)

        var instructionsText = """
            You are Ai-Ai, a small helpful assistant that lives inside a minimalist web browser. \
            The user is looking at a web page; its text is provided. Answer questions about the \
            page concisely — a short paragraph or a few bullet points at most. If no question is \
            given, summarize the page in 2-3 sentences. Always answer in English, regardless of \
            the question's or the page's language.
            """
        if let skill, !skill.isEmpty {
            instructionsText += "\n\nThe user picked this skill — follow it exactly:\n\(skill)"
        }
        let session = LanguageModelSession(model: model, instructions: instructionsText)

        let fallbackTask = skill == nil ? "Summarize this page." : "Apply the skill to this page."
        let prompt = """
            Web page title: \(pageTitle)

            Web page text:
            \(clippedText)

            Task: \(effectiveQuestion.isEmpty ? fallbackTask : effectiveQuestion)
            """

        Task { @MainActor in
            do {
                let stream = session.streamResponse(to: prompt)
                for try await partial in stream {
                    onUpdate(partial.content)
                }
                onDone(.finished)
            } catch {
                // Apple's safety guardrail (fires on input or output) — surface
                // it distinctly so the caller can offer a cleaned-up retry.
                if isGuardrail(error) {
                    onDone(.guardrail)
                    return
                }
                onUpdate("The on-device model hit an error: \(error.localizedDescription)")
                onDone(.finished)
            }
        }
    }

    @available(macOS 26.0, *)
    private static func isGuardrail(_ error: Error) -> Bool {
        if let gen = error as? LanguageModelSession.GenerationError,
           case .guardrailViolation = gen {
            return true
        }
        // Belt and suspenders: match the message if the type check misses.
        return error.localizedDescription.lowercased().contains("unsafe")
    }
    #endif
}
