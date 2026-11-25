import Accessibility
import AppKit
import FoundationModels
import SwiftUI
import Translation

struct ShelfTranslatorView: View {
    let openConnections: () -> Void

    @AppStorage(ShelfTranslationPair.defaultsKey) private var pair = ShelfTranslationPair.defaultPair
    @State private var checked: (pair: ShelfTranslationPair, status: ShelfTranslationReadiness)?
    @State private var request = ShelfLanguageRequest()
    @State private var input = ShelfLanguageInputContext()
    @FocusState private var focused: Bool

    private var readiness: ShelfTranslationReadiness {
        guard let checked, checked.pair == pair else { return .checking }
        return checked.status
    }

    var body: some View {
        @Bindable var request = request
        VStack(alignment: .leading, spacing: 9) {
            ShelfTranslationLanguagePicker(pair: $pair, stackedLabels: true)
            ShelfLanguageInput(title: DCText("원문"), text: $request.draft, focused: $focused, input: input)
            ShelfLanguageOutput(title: DCText("번역 결과"), readyMessage: DCText("번역이 완료되었습니다."), request: request)
            HStack(spacing: 8) {
                if request.submission != nil {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel(DCText("번역 중"))
                    Button(DCText("취소")) {
                        request.reset()
                        focused = true
                    }
                } else if readiness != .ready {
                    Text(readiness.title).font(.caption).foregroundStyle(.secondary)
                    if readiness == .downloadRequired || readiness == .unavailable {
                        Button(DCText("연결 설정"), action: openConnections)
                    }
                }
                Spacer(minLength: 0)
                ShelfLanguageSubmitButton(title: DCText("번역"), request: request, input: input)
                    .disabled(readiness != .ready || !request.canSubmit)
            }
        }
        .padding(.top, 4)
        .task(id: pair) { [pair] in
            checked = nil
            let status = await pair.readiness()
            guard !Task.isCancelled, pair == self.pair else { return }
            checked = (pair, status)
        }
        .task(id: request.submission?.id) { [pair, submission = request.submission] in
            guard let submission else { return }
            await translate(submission, using: pair)
        }
        .onChange(of: pair) { request.reset() }
        .onAppear { focused = true }
        .onDisappear(perform: request.clear)
    }

    private func translate(_ submission: ShelfLanguageRequest.Submission, using pair: ShelfTranslationPair) async {
        do {
            let result = try await pair.translate(submission.text)
            guard pair == self.pair else { return }
            request.finish(submission, with: .text(result))
        } catch {
            guard !Task.isCancelled, pair == self.pair, request.submission == submission else { return }
            switch error {
            case TranslationError.notInstalled:
                checked = (pair, .downloadRequired)
                request.reset()
                AccessibilityNotification.Announcement(ShelfTranslationReadiness.downloadRequired.title).post()
            case TranslationError.unsupportedLanguagePairing,
                 TranslationError.unsupportedSourceLanguage, TranslationError.unsupportedTargetLanguage:
                checked = (pair, .unsupported)
                request.reset()
                AccessibilityNotification.Announcement(ShelfTranslationReadiness.unsupported.title).post()
            default:
                request.finish(submission, with: .problem(DCText("번역하지 못했습니다. 다시 시도해 주세요.")))
            }
        }
    }
}

struct ShelfAskAIView: View {
    let openConnections: () -> Void

    private var preferences = ShelfAskAIPreferences()
    @State private var appleAvailability = SystemLanguageModel.default.availability
    @State private var request = ShelfLanguageRequest()
    @State private var input = ShelfLanguageInputContext()
    @FocusState private var focused: Bool

    private var connection: ShelfAskAIConnection? { preferences.connection }

    private var readinessProblem: String? {
        if preferences.provider == .apple && appleAvailability != .available { return appleAvailability.shelfStatus }
        return preferences.connectionProblem
    }

    private var prompt: ShelfAskAIService.Prompt {
        .init(question: request.draft, context: request.context, customInstructions: preferences.instructions)
    }

    private var inputLimitProblem: String? {
        if request.draft.count > ShelfAskAIService.questionLimit {
            return DCText("질문은 최대 %d자입니다.", ShelfAskAIService.questionLimit)
        }
        if request.context.count > ShelfAskAIService.contextLimit {
            return DCText("문맥은 최대 %d자입니다.", ShelfAskAIService.contextLimit)
        }
        if preferences.instructions.count > ShelfAskAIService.instructionLimit {
            return DCText("기본 지침은 최대 %d자입니다.", ShelfAskAIService.instructionLimit)
        }
        return nil
    }

    var body: some View {
        @Bindable var request = request
        VStack(alignment: .leading, spacing: 9) {
            if let readinessProblem {
                Text(readinessProblem)
                    .font(.callout).foregroundStyle(.secondary)
                Button(DCText("연결 설정"), action: openConnections)
                Spacer(minLength: 0)
            } else if let connection {
                ShelfLanguageInput(title: DCText("질문"), text: $request.draft, focused: $focused, input: input)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(DCText("문맥 (선택 사항)"))
                        .font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("", text: $request.context, axis: .vertical)
                        .textFieldStyle(.roundedBorder).lineLimit(1 ... 2)
                        .accessibilityLabel(DCText("문맥 (선택 사항)"))
                }
                if let inputLimitProblem {
                    Text(inputLimitProblem).font(.caption).foregroundStyle(.secondary)
                }
                ShelfLanguageOutput(title: DCText("답변"), readyMessage: DCText("답변이 준비되었습니다."), request: request)
                HStack(spacing: 8) {
                    Button(action: openConnections) {
                        Text(connection.title).lineLimit(1)
                    }
                    .buttonStyle(.link)
                    .help(DCText("AI 연결 설정"))
                    if request.submission != nil {
                        ProgressView().controlSize(.small)
                            .accessibilityLabel(DCText("답변 생성 중"))
                        Button(DCText("취소")) {
                            request.reset()
                            focused = true
                        }
                    }
                    Spacer(minLength: 0)
                    ShelfLanguageSubmitButton(title: DCText("묻기"), request: request, input: input,
                                              makeAskAI: { .init(prompt: prompt, connection: connection) })
                        .disabled(inputLimitProblem != nil || !request.canSubmit)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.top, 4)
        .task(id: request.submission?.id) { [submission = request.submission] in
            guard let submission, let input = submission.askAI else { return }
            let outcome: ShelfLanguageRequest.Outcome
            do {
                let response = try await ShelfAskAIService.answer(input.prompt, using: input.connection)
                outcome = .text(response)
            } catch {
                outcome = .problem(ShelfAskAIService.problem(for: error))
            }
            request.finish(submission, with: outcome)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            appleAvailability = SystemLanguageModel.default.availability
        }
        .onChange(of: readinessProblem, initial: true) {
            focused = readinessProblem == nil
            if readinessProblem != nil { request.reset() }
        }
        .onChange(of: connection) { request.reset() }
        .onChange(of: preferences.instructions) { request.reset() }
        .onDisappear(perform: request.clear)
    }
}

struct ShelfTranslationLanguagePicker: View {
    @Binding var pair: ShelfTranslationPair
    var stackedLabels = false
    @State private var availableIDs: [String] = []

    var body: some View {
        let choices = Set(availableIDs + [pair.source, pair.target])
            .map { (id: $0, title: DCLanguage.current.locale.localizedString(forIdentifier: $0) ?? $0) }
            .sorted { $0.title.compare($1.title, options: [.caseInsensitive, .numeric], locale: DCLanguage.current.locale) == .orderedAscending }
        HStack(alignment: stackedLabels ? .bottom : .center, spacing: 8) {
            languagePicker(DCText("원문 언어"), selection: $pair.source, choices: choices)
            Button { pair = pair.reversed } label: { Image(systemName: "arrow.left.arrow.right") }
                .help(DCText("언어 바꾸기"))
                .accessibilityLabel(DCText("언어 바꾸기"))
            languagePicker(DCText("번역 언어"), selection: $pair.target, choices: choices)
        }
        .task {
            let supported = await ShelfTranslationPair.supportedLanguageIDs()
            guard !Task.isCancelled else { return }
            availableIDs = supported
        }
    }

    @ViewBuilder
    private func languagePicker(_ title: String, selection: Binding<String>, choices: [(id: String, title: String)]) -> some View {
        let picker = Picker(title, selection: selection) {
            ForEach(choices, id: \.id) { Text($0.title).tag($0.id) }
        }
        if stackedLabels {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
                picker.labelsHidden()
            }
            .frame(maxWidth: .infinity)
        } else {
            picker.frame(maxWidth: .infinity)
        }
    }
}

private struct ShelfLanguageSubmitButton: View {
    let title: String
    let request: ShelfLanguageRequest
    let input: ShelfLanguageInputContext
    var makeAskAI: (() -> ShelfLanguageRequest.Submission.AskAI)?

    var body: some View {
        Button {
            // Let an input method finish composing before submitting its text.
            guard !input.hasMarkedText else { return }
            request.submit(askAI: makeAskAI?())
        } label: {
            HStack(spacing: 6) {
                Text(title)
                Text("⌘↩").font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityLabel(title)
        .accessibilityHint(DCText("Command-Return을 눌러 실행합니다."))
        .keyboardShortcut(.return, modifiers: .command)
    }
}

@MainActor
private final class ShelfLanguageInputContext {
    weak var anchor: NSView?

    var hasMarkedText: Bool {
        // A nonactivating panel may deliver its shortcut when AppKit's key window points elsewhere.
        guard let content = anchor?.window?.contentView else { return false }
        return containsMarkedEditor(content)
    }

    private func containsMarkedEditor(_ view: NSView) -> Bool {
        guard !view.isHiddenOrHasHiddenAncestor else { return false }
        if let editor = view as? NSTextView, editor.isEditable { return editor.hasMarkedText() }
        return view.subviews.contains { containsMarkedEditor($0) }
    }
}

private struct ShelfLanguageInputAnchor: NSViewRepresentable {
    let input: ShelfLanguageInputContext

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        input.anchor = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

private struct ShelfLanguageInput: View {
    let title: String
    @Binding var text: String
    let focused: FocusState<Bool>.Binding
    let input: ShelfLanguageInputContext

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
            TextEditor(text: $text)
                .font(.body)
                .focused(focused)
                .accessibilityLabel(title)
                .scrollContentBackground(.hidden)
                .padding(5)
                .frame(minHeight: 50, maxHeight: .infinity)
                .background(.primary.opacity(0.055), in: .rect(cornerRadius: 8))
                .background(ShelfLanguageInputAnchor(input: input).allowsHitTesting(false).accessibilityHidden(true))
        }
    }
}

private struct ShelfLanguageOutput: View {
    let title: String
    let readyMessage: String
    let request: ShelfLanguageRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
                Spacer()
                if request.isPreviousResult {
                    Text(DCText("이전 입력")).font(.caption).foregroundStyle(.secondary)
                }
                if case .text = request.completion?.outcome {
                    Button {
                        request.copyResult()
                        if request.copied { AccessibilityNotification.Announcement(DCText("복사됨")).post() }
                    } label: {
                        Label(request.copied ? DCText("복사됨") : DCText("결과 복사"),
                              systemImage: request.copied ? "checkmark" : "document.on.document")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(DCText("결과 복사"))
                    .accessibilityValue(request.copied ? DCText("복사됨") : "")
                    .help(request.copied ? DCText("복사됨") : DCText("결과 복사"))
                }
            }
            .frame(minHeight: 18)
            ScrollView {
                switch request.completion?.outcome {
                case .text(let text):
                    Text(text).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                case .problem(let message):
                    Text(message).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                case nil:
                    EmptyView()
                }
            }
            .id(request.completion?.submission.id)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(title)
            .accessibilityHidden(request.completion == nil)
            .frame(maxWidth: .infinity, minHeight: 46, maxHeight: .infinity)
            .background(.primary.opacity(0.055), in: .rect(cornerRadius: 8))
        }
        .onChange(of: request.completion) { _, completion in
            switch completion?.outcome {
            case .text:
                AccessibilityNotification.Announcement(readyMessage).post()
            case .problem(let message):
                AccessibilityNotification.Announcement(message).post()
            case nil:
                break
            }
        }
    }
}
