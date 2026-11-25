import Accessibility
import AppKit
import FoundationModels
import SwiftUI

struct ShelfAskAIView: View {
    private enum RetainedWork: Equatable {
        case pending(UUID), presentedResult(UUID)
    }

    let openConnections: () -> Void
    let resize: (CGFloat) -> Void
    var keepVisible: (Bool) -> Void = { _ in }
    var resultVisibilityGrace: Duration = .seconds(24)
    var answerQuestion: @MainActor (ShelfAskAIService.Prompt, ShelfAskAIConnection) async throws -> String = { prompt, connection in
        try await ShelfAskAIService.answer(prompt, using: connection)
    }
    var pasteboard: NSPasteboard = .general

    private var preferences = ShelfAskAIPreferences()
    @State private var appleAvailability = SystemLanguageModel.default.availability
    @State private var request = ShelfLanguageRequest()
    @State private var showsCancellation = false

    private var connection: ShelfAskAIConnection? { preferences.connection }

    private var retainedWork: RetainedWork? {
        if let id = request.submission?.id { return .pending(id) }
        guard let completion = request.completion else { return nil }
        switch completion.outcome {
        case .text where !request.copied, .problem where request.visibleAskAIFailure != nil:
            return .presentedResult(completion.submission.id)
        default:
            return nil
        }
    }

    private var readinessProblem: String? {
        if preferences.provider == .apple && appleAvailability != .available { return appleAvailability.shelfStatus }
        return preferences.connectionProblem
    }

    private var inputLimitProblem: String? {
        if request.draft.count > ShelfAskAIService.questionLimit {
            return DCText("질문은 최대 %d자입니다.", ShelfAskAIService.questionLimit)
        }
        if preferences.context.count > ShelfAskAIService.contextLimit {
            return DCText("기본 문맥은 최대 %d자입니다.", ShelfAskAIService.contextLimit)
        }
        if preferences.instructions.count > ShelfAskAIService.instructionLimit {
            return DCText("기본 지침은 최대 %d자입니다.", ShelfAskAIService.instructionLimit)
        }
        return nil
    }

    var body: some View {
        let content = ShelfAskAIContent(request: request,
                                        readinessProblem: readinessProblem, inputLimitProblem: inputLimitProblem,
                                        showsCancellation: showsCancellation, openConnections: openAISettings,
                                        submit: submit, cancel: cancel, resize: resize, pasteboard: pasteboard)
        content
            .task(id: request.submission?.id) { [submission = request.submission] in
                guard let submission, let input = submission.askAI else { return }
                let outcome: ShelfLanguageRequest.Outcome
                do {
                    let response = try await answerQuestion(input.prompt, input.connection)
                    outcome = .text(response)
                } catch {
                    outcome = .problem(ShelfAskAIService.problem(for: error), recovery: ShelfAskAIService.recovery(for: error))
                }
                request.finish(submission, with: outcome)
            }
            .task(id: retainedWork) { [retainedWork] in
                keepVisible(retainedWork != nil)
                if case .presentedResult = retainedWork {
                    try? await Task.sleep(for: resultVisibilityGrace)
                    if !Task.isCancelled { keepVisible(false) }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                appleAvailability = SystemLanguageModel.default.availability
            }
            .onChange(of: readinessProblem) { reset() }
            .onChange(of: connection) { reset() }
            .onChange(of: preferences.context) { reset() }
            .onChange(of: preferences.instructions) { reset() }
            .onChange(of: request.draft) { showsCancellation = false }
            .onDisappear {
                request.clear()
                showsCancellation = false
                keepVisible(false)
            }
    }

    private func openAISettings() {
        keepVisible(false)
        openConnections()
    }

    private func submit() {
        guard readinessProblem == nil, inputLimitProblem == nil, let connection, request.canSubmit else { return }
        let prompt = ShelfAskAIService.Prompt(question: request.draft.trimmingCharacters(in: .whitespacesAndNewlines),
                                              context: preferences.context, customInstructions: preferences.instructions)
        showsCancellation = false
        request.submit(askAI: .init(prompt: prompt, connection: connection))
    }

    private func cancel() {
        guard request.submission != nil else { return }
        request.reset()
        showsCancellation = true
    }

    private func reset() {
        request.reset()
        showsCancellation = false
    }
}

private extension ShelfLanguageRequest {
    var isPreviousAskAIResult: Bool {
        guard let completion else { return false }
        return completion.submission.text != draft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var visibleAskAIFailure: (message: String, recovery: Recovery)? {
        guard case .problem(let message, let recovery) = completion?.outcome,
              recovery == .settings || !isPreviousAskAIResult else { return nil }
        return (message, recovery)
    }
}

// The panel can keep its compact composer until there is an answer to read.
struct ShelfAskAIContent: View {
    static let compactHeight: CGFloat = 93

    let request: ShelfLanguageRequest
    let readinessProblem: String?
    let inputLimitProblem: String?
    let showsCancellation: Bool
    let openConnections: () -> Void
    let submit: () -> Void
    let cancel: () -> Void
    let resize: (CGFloat) -> Void
    var pasteboard: NSPasteboard = .general

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @FocusState private var questionFocused: Bool
    @State private var input = ShelfLanguageInputContext()
    @State private var measuredDraftHeight: CGFloat = 19
    @State private var measuredAnswer: (id: UUID, height: CGFloat)?
    @State private var answerContinuesBelow = false

    private var isWorking: Bool { request.submission != nil }

    private var showsPreviousAnswer: Bool { request.isPreviousAskAIResult }
    private var failure: (message: String, recovery: ShelfLanguageRequest.Recovery)? { request.visibleAskAIFailure }

    private var canRetry: Bool { failure?.recovery == .retry }
    private var needsSettings: Bool { readinessProblem != nil || failure?.recovery == .settings }

    private var answer: String? {
        if case .text(let answer) = request.completion?.outcome { return answer }
        return nil
    }

    private var problem: String? { readinessProblem ?? failure?.message }

    private var inputNotice: String? { readinessProblem == nil ? inputLimitProblem : nil }

    private var editorHeight: CGFloat { min(85, max(41, measuredDraftHeight + 18)) }

    var contentHeight: CGFloat {
        let composerAndFooter = editorHeight + 52
        let noticeHeight: CGFloat = inputNotice == nil ? 0 : 54
        if answer != nil {
            let height = measuredAnswer?.id == request.completion?.submission.id ? measuredAnswer?.height : nil
            let readingHeight = min(160, max(40, height ?? 50))
            let earlierAnswerLabel: CGFloat = showsPreviousAnswer ? 20 : 0
            return composerAndFooter + noticeHeight + 12 + readingHeight + earlierAnswerLabel
        }
        if problem != nil { return composerAndFooter + noticeHeight + 61 }
        if isWorking || showsCancellation { return composerAndFooter + noticeHeight + 34 }
        return composerAndFooter + noticeHeight
    }

    var body: some View {
        GeometryReader { geometry in
            VStack(alignment: .leading, spacing: 10) {
                composer
                    .frame(height: editorHeight)
                    .layoutPriority(1)
                if let inputNotice {
                    statusLabel(inputNotice, symbol: "exclamationmark.circle", warning: true)
                        .frame(height: 44, alignment: .top)
                        .layoutPriority(1)
                }
                if let answer, let id = request.completion?.submission.id {
                    answerReader(answer, id: id)
                } else if isWorking {
                    workingMessage
                } else if let problem {
                    ScrollView { statusLabel(problem, symbol: "exclamationmark.circle", warning: true) }
                } else if showsCancellation {
                    statusLabel(DCText("요청을 취소했습니다."), symbol: "xmark.circle")
                        .frame(maxHeight: .infinity)
                }
                footer(width: geometry.size.width)
                    .layoutPriority(1)
            }
            .padding(.horizontal, 6)
            .padding(.top, 8)
            .padding(.bottom, 2)
        }
        .onChange(of: contentHeight, initial: true) { _, height in resize(height) }
        .onAppear { questionFocused = true }
        .onChange(of: showsCancellation) { _, cancelled in
            if cancelled {
                questionFocused = true
                AccessibilityNotification.Announcement(DCText("요청을 취소했습니다.")).post()
            }
        }
        .onChange(of: isWorking) { _, working in
            if working { AccessibilityNotification.Announcement(DCText("답변 생성 중")).post() }
        }
        .onChange(of: request.completion) { _, completion in
            switch completion?.outcome {
            case .text:
                AccessibilityNotification.Announcement(DCText("답변이 준비되었습니다.")).post()
            case .problem(let message, _):
                AccessibilityNotification.Announcement(message).post()
            case nil:
                break
            }
        }
    }

    private var composer: some View {
        @Bindable var request = request
        let placeholder = DCText("무엇이 궁금한가요?")
        let sizingText = request.draft.isEmpty ? placeholder : request.draft + "\u{200B}"
        return TextEditor(text: $request.draft)
            .font(.system(size: 16))
            .lineSpacing(3)
            .scrollContentBackground(.hidden)
            .focused($questionFocused)
            .tint(.accentColor)
            .accessibilityLabel(DCText("질문"))
            .padding(.vertical, 7)
            .overlay(alignment: .topLeading) {
                Text(sizingText)
                    .font(.system(size: 16))
                    .lineSpacing(3)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 5)
                    .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: {
                        measuredDraftHeight = $0
                    }
                    .hidden()
                    .accessibilityHidden(true)
            }
            .overlay(alignment: .topLeading) {
                if request.draft.isEmpty {
                    Text(placeholder)
                        .font(.system(size: 16))
                        .lineSpacing(3)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.top, 8)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(questionFocused ? Color.accentColor : Color.primary.opacity(contrast == .increased ? 0.48 : 0.17))
                    .frame(height: questionFocused && contrast == .increased ? 2 : 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .background(ShelfLanguageInputAnchor(input: input).allowsHitTesting(false).accessibilityHidden(true))
    }

    private func answerReader(_ answer: String, id: UUID) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if showsPreviousAnswer {
                Text(DCText("이전 질문의 답변"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            ScrollView {
                Text(answer)
                    .font(.system(size: 14))
                    .lineSpacing(5)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, 10)
                    .padding(.vertical, 3)
                    .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { height in
                        measuredAnswer = (id, height)
                    }
            }
            .id(id)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.visibleRect.maxY < geometry.contentSize.height - 2
            } action: { _, continuesBelow in
                answerContinuesBelow = continuesBelow
            }
            .mask(alignment: .bottom) {
                if answerContinuesBelow {
                    VStack(spacing: 0) {
                        Rectangle()
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                            .frame(height: 13)
                    }
                } else {
                    Rectangle()
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if answerContinuesBelow {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.trailing, 2)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(DCText("답변"))
            .accessibilityHint(answerContinuesBelow ? DCText("아래로 스크롤하여 계속 읽습니다.") : "")
        }
        .padding(.horizontal, 5)
        .padding(.top, 2)
    }

    private var workingMessage: some View {
        HStack(spacing: 8) {
            if reduceMotion {
                Image(systemName: "hourglass")
                    .accessibilityHidden(true)
            } else {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
            }
            Text(DCText("답변 생성 중"))
        }
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 5)
        .frame(maxHeight: .infinity)
    }

    private func statusLabel(_ message: String, symbol: String, warning: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: symbol)
                .foregroundStyle(warning ? Color.orange : Color.secondary)
                .accessibilityHidden(true)
            Text(message)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 12))
        .lineSpacing(2)
        .foregroundStyle(warning ? .primary : .secondary)
        .padding(.horizontal, 5)
    }

    private func footer(width: CGFloat) -> some View {
        let compact = width < 248
        return HStack(spacing: 5) {
            if !needsSettings {
                Button(action: openConnections) {
                    HStack(spacing: 5) {
                        Image(systemName: "slider.horizontal.3")
                        if !compact { Text(DCText("AI 설정")).lineLimit(1) }
                    }
                    .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(ShelfAskAIButtonStyle())
                .accessibilityLabel(DCText("AI 설정"))
                .help(DCText("AI 설정"))
            }

            Spacer(minLength: 0)
            if needsSettings {
                Button(DCText("AI 설정"), action: openConnections)
                    .buttonStyle(ShelfAskAIButtonStyle(prominent: true))
            } else if isWorking {
                Button(DCText("취소"), action: cancel)
                    .buttonStyle(ShelfAskAIButtonStyle())
                    .keyboardShortcut(".", modifiers: .command)
                    .accessibilityHint(DCText("Command-마침표를 눌러 취소합니다."))
            } else if failure?.recovery == .reviseQuestion {
                Button(DCText("질문 수정")) { questionFocused = true }
                    .buttonStyle(ShelfAskAIButtonStyle(prominent: true))
            } else {
                if answer != nil { copyButton(compact: compact) }
                if answer != nil && !showsPreviousAnswer {
                    Button {
                        request.clear()
                        questionFocused = true
                    } label: {
                        if width < 185 {
                            Image(systemName: "plus")
                        } else {
                            Text(DCText("새 질문")).lineLimit(1)
                        }
                    }
                    .accessibilityLabel(DCText("새 질문"))
                    .buttonStyle(ShelfAskAIButtonStyle(prominent: true))
                    .fixedSize(horizontal: true, vertical: false)
                } else {
                    sendButton(compact: compact)
                }
            }
        }
        .frame(height: 32)
    }

    private func copyButton(compact: Bool) -> some View {
        let label = request.copied ? DCText("복사됨") : DCText("복사")
        return Button {
            request.copyResult(to: pasteboard)
            if request.copied { AccessibilityNotification.Announcement(DCText("복사됨")).post() }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: request.copied ? "checkmark" : "document.on.document")
                if !compact { Text(label) }
            }
        }
        .buttonStyle(ShelfAskAIButtonStyle())
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityLabel(DCText("답변 복사"))
        .accessibilityValue(request.copied ? DCText("복사됨") : "")
        .keyboardShortcut("c", modifiers: [.command, .shift])
        .help(request.copied ? DCText("복사됨") : DCText("답변 복사"))
    }

    private func sendButton(compact: Bool) -> some View {
        let title = canRetry ? DCText("다시 시도") : DCText("보내기")
        return Button {
            // Do not send while the input method is still composing text.
            guard !input.hasMarkedText else { return }
            submit()
        } label: {
            HStack(spacing: 7) {
                Text(title)
                if !compact {
                    Text("⌘↩")
                        .font(.system(size: 10, weight: .medium))
                        .opacity(contrast == .increased ? 1 : 0.69)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: canRetry ? "arrow.clockwise" : "arrow.up")
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(ShelfAskAIButtonStyle(prominent: true))
        .fixedSize(horizontal: true, vertical: false)
        .disabled(inputLimitProblem != nil || !request.canSubmit)
        .accessibilityHint(DCText("Command-Return을 눌러 실행합니다."))
        .keyboardShortcut(.return, modifiers: .command)
    }
}

private struct ShelfAskAIButtonStyle: ButtonStyle {
    var prominent = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let emphasis = configuration.isPressed ? 0.83 : hovered ? 0.93 : 1
        let ink: Color = prominent && enabled ? (scheme == .dark ? .black : .white) :
            .primary.opacity(enabled ? 0.86 : 0.48)
        let fill = prominent ? Color.primary.opacity(enabled ? emphasis : 0.11) :
            Color.primary.opacity(configuration.isPressed ? 0.15 : hovered ? 0.09 : 0)
        configuration.label
            .font(.system(size: 12, weight: prominent ? .semibold : .medium))
            .foregroundStyle(ink)
            .padding(.horizontal, prominent ? 11 : 7)
            .frame(height: 30)
            .background(fill, in: .capsule)
            .contentShape(.capsule)
            .onHover { hovered = $0 }
    }
}
