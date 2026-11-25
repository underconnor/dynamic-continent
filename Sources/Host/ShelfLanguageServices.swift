import AppKit
import FoundationModels
import Observation
import Translation

enum ShelfLanguageLabs {
    static let askAIKey = "shelfAskAIEnabled"
}

struct ShelfTranslationPair: RawRepresentable, Hashable, Sendable {
    static let defaultsKey = "shelfTranslationLanguages"
    static let defaultPair = Self(source: "en", target: "ko")
    static var strategy: TranslationSession.Strategy { .highFidelity }

    var source: String
    var target: String

    init(source: String, target: String) {
        self.source = source
        self.target = target
    }

    init?(rawValue: String) {
        let languages = rawValue.split(separator: "|", omittingEmptySubsequences: false)
        guard languages.count == 2, !languages[0].isEmpty, !languages[1].isEmpty else { return nil }
        self.init(source: String(languages[0]), target: String(languages[1]))
    }

    var rawValue: String { "\(source)|\(target)" }
    var sourceLanguage: Locale.Language { .init(identifier: source) }
    var targetLanguage: Locale.Language { .init(identifier: target) }
    var reversed: Self { Self(source: target, target: source) }

    @concurrent static func supportedLanguageIDs() async -> [String] {
        await LanguageAvailability(preferredStrategy: strategy).supportedLanguages.map(\.minimalIdentifier)
    }

    @concurrent func readiness() async -> ShelfTranslationReadiness {
        guard source != target else { return .sameLanguage }
        switch await LanguageAvailability(preferredStrategy: Self.strategy).status(from: sourceLanguage, to: targetLanguage) {
        case .installed: return .ready
        case .supported: return .downloadRequired
        case .unsupported: return .unsupported
        @unknown default: return .unavailable
        }
    }

    @concurrent func translate(_ text: String) async throws -> String {
        try Task.checkCancellation()
        let session = TranslationSession(installedSource: sourceLanguage, target: targetLanguage,
                                         preferredStrategy: Self.strategy)
        return try await session.translate(text).targetText
    }
}

enum ShelfTranslationReadiness: Equatable, Sendable {
    case checking, ready, downloadRequired, sameLanguage, unsupported, unavailable

    var title: String {
        switch self {
        case .checking: DCText("확인 중…")
        case .ready: DCText("준비됨")
        case .downloadRequired: DCText("언어 다운로드 필요")
        case .sameLanguage: DCText("서로 다른 언어를 선택하세요.")
        case .unsupported: DCText("이 언어 조합은 지원되지 않습니다.")
        case .unavailable: DCText("번역 준비 상태를 확인할 수 없습니다.")
        }
    }
}

enum ShelfAskAIService {
    static let responseTokenLimit = 256
    static let questionLimit = 3_000
    static let contextLimit = 1_200
    static let instructionLimit = 1_000
    static let defaultInstructions = """
        Answer directly, usually in two to four short sentences and in the language of the question. \
        Use plain text and say when you are unsure. Use any supplied context as reference material.
        """

    struct Prompt: Equatable, Sendable {
        let question: String
        let context: String
        let customInstructions: String

        var instructions: String {
            let custom = customInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !custom.isEmpty else { return ShelfAskAIService.defaultInstructions }
            return ShelfAskAIService.defaultInstructions + "\n\nUser's default instructions:\n" + custom
        }

        var input: String {
            let trimmedQuestion = question.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedContext = context.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedContext.isEmpty else { return trimmedQuestion }
            return "Reference context:\n\(trimmedContext)\n\nQuestion:\n\(trimmedQuestion)"
        }

        func validate() throws {
            guard !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  question.count <= ShelfAskAIService.questionLimit,
                  context.count <= ShelfAskAIService.contextLimit,
                  customInstructions.count <= ShelfAskAIService.instructionLimit else {
                throw ShelfAskAIProblem.invalidPrompt
            }
        }
    }

    @MainActor static func answer(_ prompt: Prompt, using connection: ShelfAskAIConnection,
                                  appleModel: SystemLanguageModel = .default,
                                  keychain: ShelfAskAIKeychain = .shared) async throws -> String {
        try Task.checkCancellation()
        try prompt.validate()
        switch connection {
        case .apple:
            let session = LanguageModelSession(model: appleModel, instructions: prompt.instructions)
            let result = try await session.respond(to: prompt.input, options: .init(maximumResponseTokens: responseTokenLimit))
            return try checkedAnswer(result.content)
        case .server(let server):
            let key = try server.credential.flatMap { try keychain.read(for: $0) }
            return try await ShelfAskAIHTTPClient.answer(prompt, server: server, key: key)
        }
    }

    static func checkedAnswer(_ text: String) throws -> String {
        let answer = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty else { throw ShelfAskAIProblem.emptyAnswer }
        return answer
    }

    static func recovery(for error: any Error) -> ShelfLanguageRequest.Recovery {
        switch error {
        case ShelfAskAIProblem.invalidAddress, ShelfAskAIProblem.invalidModel, ShelfAskAIProblem.invalidKey,
             ShelfAskAIProblem.missingKey, ShelfAskAIProblem.keychain, ShelfAskAIProblem.unauthorized,
             ShelfAskAIProblem.modelNotFound, ShelfAskAIProblem.rejected,
             SystemLanguageModel.Error.assetsUnavailable:
            .settings
        case ShelfAskAIProblem.invalidPrompt, LanguageModelError.unsupportedLanguageOrLocale,
             LanguageModelError.guardrailViolation, LanguageModelError.refusal, LanguageModelError.contextSizeExceeded:
            .reviseQuestion
        default:
            .retry
        }
    }

    static func problem(for error: any Error) -> String {
        switch error {
        case let problem as ShelfAskAIProblem:
            problem.message
        case SystemLanguageModel.Error.assetsUnavailable:
            DCText("이 Mac의 언어 모델이 아직 준비되지 않았습니다.")
        case LanguageModelError.unsupportedLanguageOrLocale:
            DCText("Apple Intelligence가 지원하는 언어로 질문해 주세요.")
        case LanguageModelError.guardrailViolation, LanguageModelError.refusal:
            DCText("Apple Intelligence가 이 질문에 답변할 수 없습니다.")
        case LanguageModelError.contextSizeExceeded:
            DCText("질문이나 문맥을 줄여서 다시 시도해 주세요.")
        default:
            DCText("답변을 생성하지 못했습니다. 다시 시도해 주세요.")
        }
    }
}

extension SystemLanguageModel.Availability {
    var shelfStatus: String {
        switch self {
        case .available: DCText("준비됨")
        case .unavailable(.deviceNotEligible): DCText("이 Mac에서 Apple Intelligence를 사용할 수 없습니다.")
        case .unavailable(.appleIntelligenceNotEnabled): DCText("Apple Intelligence가 꺼져 있습니다.")
        case .unavailable(.modelNotReady): DCText("이 Mac의 언어 모델이 아직 준비되지 않았습니다.")
        case .unavailable: DCText("Apple Intelligence 상태를 확인할 수 없습니다.")
        }
    }

    var shelfCanOpenSystemSettings: Bool {
        switch self {
        case .unavailable(.appleIntelligenceNotEnabled), .unavailable(.modelNotReady): true
        default: false
        }
    }
}

/// A submission owns a snapshot of the input so typing can continue while it runs.
@MainActor @Observable
final class ShelfLanguageRequest {
    struct Submission: Equatable {
        let id = UUID()
        let text: String
        let askAI: AskAI?

        struct AskAI: Equatable {
            let prompt: ShelfAskAIService.Prompt
            let connection: ShelfAskAIConnection
        }
    }

    enum Recovery: Equatable {
        case retry, settings, reviseQuestion
    }

    enum Outcome: Equatable {
        case text(String)
        case problem(String, recovery: Recovery = .retry)
    }

    struct Completion: Equatable {
        let submission: Submission
        let outcome: Outcome
    }

    var draft = ""
    private(set) var submission: Submission?
    private(set) var completion: Completion?
    private(set) var copied = false

    var canSubmit: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && submission == nil }
    var isPreviousResult: Bool { completion.map { $0.submission.text != draft } ?? false }

    func submit(askAI: Submission.AskAI? = nil) {
        guard canSubmit else { return }
        reset()
        submission = Submission(text: askAI?.prompt.question ?? draft, askAI: askAI)
    }

    func finish(_ submission: Submission, with outcome: Outcome) {
        guard self.submission == submission, !Task.isCancelled else { return }
        self.submission = nil
        completion = Completion(submission: submission, outcome: outcome)
    }

    func reset() {
        submission = nil
        completion = nil
        copied = false
    }

    func clear() {
        draft = ""
        reset()
    }

    func copyResult(to pasteboard: NSPasteboard = .general) {
        guard case .text(let text) = completion?.outcome else { return }
        pasteboard.clearContents()
        copied = pasteboard.setString(text, forType: .string)
    }
}
