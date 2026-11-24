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
    @MainActor static func answer(_ question: String, using model: SystemLanguageModel) async throws -> String {
        try Task.checkCancellation()
        let session = LanguageModelSession(model: model, instructions: """
            Answer the question directly and concisely, using the language of the question.
            Use plain text. If you are unsure about a fact, say so.
            """)
        return try await session.respond(to: question, options: .init(maximumResponseTokens: 480)).content
    }

    static func problem(for error: any Error) -> String {
        switch error {
        case SystemLanguageModel.Error.assetsUnavailable:
            DCText("이 Mac의 언어 모델이 아직 준비되지 않았습니다.")
        case LanguageModelError.unsupportedLanguageOrLocale:
            DCText("Apple Intelligence가 지원하는 언어로 질문해 주세요.")
        case LanguageModelError.guardrailViolation, LanguageModelError.refusal:
            DCText("Apple Intelligence가 이 질문에 답변할 수 없습니다.")
        case LanguageModelError.contextSizeExceeded:
            DCText("질문을 줄여서 다시 시도해 주세요.")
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
    }

    enum Outcome: Equatable {
        case text(String)
        case problem(String)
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

    func submit() {
        guard canSubmit else { return }
        reset()
        submission = Submission(text: draft)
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

    func copyResult() {
        guard case .text(let text) = completion?.outcome else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        copied = pasteboard.setString(text, forType: .string)
    }
}
