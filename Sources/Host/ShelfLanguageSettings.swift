import AppKit
import FoundationModels
import SwiftUI
import Translation

struct ShelfAskAILabSettings: View {
    @Binding var askAIEnabled: Bool
    let openAskAI: () -> Void
    let openConnections: () -> Void

    var body: some View {
        Section {
            Toggle(DCText("AI에게 묻기 사용"), isOn: $askAIEnabled)
            Button(DCText("아일랜드에서 AI에게 묻기 열기"), action: openAskAI)
                .disabled(!askAIEnabled)
        } header: {
            Label(DCText("AI에게 묻기"), systemImage: "questionmark.bubble")
        } footer: {
            Button(DCText("AI 연결 설정"), action: openConnections)
                .buttonStyle(.link)
        }
    }
}

struct ShelfTranslationConnectionSettings: View {
    @AppStorage(ShelfTranslationPair.defaultsKey) private var pair = ShelfTranslationPair.defaultPair
    @State private var checked: (pair: ShelfTranslationPair, status: ShelfTranslationReadiness)?
    @State private var download: UUID?
    @State private var downloadMessage: String?
    @State private var refresh = 0

    private var readiness: ShelfTranslationReadiness {
        guard let checked, checked.pair == pair else { return .checking }
        return checked.status
    }

    var body: some View {
        Section {
            ShelfTranslationLanguagePicker(pair: $pair)
                .disabled(download != nil)
                .translationTask(configuration, action: prepareLanguages)
            LabeledContent(DCText("번역 언어 상태"), value: readiness.title)
            if readiness == .downloadRequired {
                HStack {
                    if download != nil {
                        ProgressView().controlSize(.small)
                            .accessibilityLabel(DCText("번역 언어 준비 중"))
                    }
                    Button(DCText("언어 다운로드")) {
                        downloadMessage = nil
                        download = UUID()
                    }
                    .disabled(download != nil)
                    Spacer()
                    Button(DCText("상태 새로고침")) { refresh += 1 }
                        .disabled(download != nil)
                }
            } else if readiness == .unavailable {
                Button(DCText("상태 새로고침")) { refresh += 1 }
            }
        } header: {
            Label(DCText("번역기"), systemImage: "translate")
        } footer: {
            if let downloadMessage {
                Text(downloadMessage)
            } else {
                Text(DCText("Apple 번역은 이 Mac에서 원문을 번역합니다. 지원하는 조합의 언어가 준비되어 있어야 합니다."))
            }
        }
        .task(id: "\(pair.rawValue)#\(refresh)") { [pair] in
            checked = nil
            let status = await pair.readiness()
            guard !Task.isCancelled, pair == self.pair else { return }
            checked = (pair, status)
            if status == .ready { downloadMessage = nil }
        }
        .onChange(of: pair) {
            download = nil
            downloadMessage = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if download == nil { refresh += 1 }
        }
        .onDisappear {
            download = nil
            downloadMessage = nil
        }
    }

    private var configuration: TranslationSession.Configuration? {
        guard download != nil else { return nil }
        return .init(source: pair.sourceLanguage, target: pair.targetLanguage,
                     preferredStrategy: ShelfTranslationPair.strategy)
    }

    private var prepareLanguages: @Sendable (TranslationSession) async -> Void {
        { [pair, download] session in
            guard let download, !Task.isCancelled else { return }
            let message: String
            do {
                try await session.prepareTranslation()
                message = DCText("다운로드가 끝나면 상태를 새로고침하세요.")
            } catch {
                message = DCText("언어를 준비하지 못했습니다. 다운로드를 다시 시도해 주세요.")
            }
            await finishDownload(for: pair, request: download, message: message)
        }
    }

    private func finishDownload(for pair: ShelfTranslationPair, request: UUID, message: String) {
        guard !Task.isCancelled, download == request, self.pair == pair else { return }
        downloadMessage = message
        download = nil
        refresh += 1
    }
}

struct ShelfAskAIPreferences: DynamicProperty {
    @AppStorage("shelfAskAIProvider") var provider = ShelfAskAIProvider.apple
    @AppStorage("shelfAskAIDefaultInstructions") var instructions = ""
    @AppStorage("shelfAskAIDefaultContext") var context = ""
    @AppStorage("shelfAskAIOllamaAddress") private var ollamaAddress = "http://127.0.0.1:11434"
    @AppStorage("shelfAskAIOllamaModel") private var ollamaModel = ""
    @AppStorage("shelfAskAICompatibleAddress") private var compatibleAddress = ""
    @AppStorage("shelfAskAICompatibleModel") private var compatibleModel = ""
    @AppStorage("shelfAskAICustomUsesOllama") private var customUsesOllama = false

    var displayedProvider: ShelfAskAIProvider {
        get { provider == .ollama ? .compatible : provider }
        nonmutating set {
            if provider == .ollama { customUsesOllama = true }
            provider = newValue == .compatible && customUsesOllama ? .ollama : newValue
        }
    }

    var customFormat: ShelfAskAIProvider {
        get { provider == .ollama ? .ollama : .compatible }
        nonmutating set {
            customUsesOllama = newValue == .ollama
            provider = newValue
        }
    }

    var address: String {
        get { provider == .ollama ? ollamaAddress : compatibleAddress }
        nonmutating set {
            if provider == .ollama { ollamaAddress = newValue } else { compatibleAddress = newValue }
        }
    }

    var model: String {
        get { provider == .ollama ? ollamaModel : compatibleModel }
        nonmutating set {
            if provider == .ollama { ollamaModel = newValue } else { compatibleModel = newValue }
        }
    }

    var connection: ShelfAskAIConnection? { try? provider.connection(address: address, model: model) }

    var connectionProblem: String? {
        do {
            _ = try provider.connection(address: address, model: model)
            return nil
        } catch {
            return ShelfAskAIService.problem(for: error)
        }
    }
}

struct ShelfAskAIConnectionSettings: View {
    var beginSettingsHandoff: () -> Void = {}
    private struct Discovery: Equatable {
        let id = UUID()
        let endpoint: ShelfAskAIEndpoint
    }

    @State private var availability = SystemLanguageModel.default.availability
    @State private var systemSettingsFailed = false
    @State private var discovery: Discovery?
    @State private var models: [String] = []
    @State private var connectionMessage: String?
    @State private var keyDraft = ""
    private var preferences = ShelfAskAIPreferences()

    private var endpoint: ShelfAskAIEndpoint? { try? ShelfAskAIEndpoint(preferences.address) }
    private var credential: ShelfAskAICredential? { preferences.provider.credential(at: endpoint) }

    var body: some View {
        connectionSettings
        personalizationSettings
    }

    private var connectionSettings: some View {
        Section {
            Picker(DCText("모델 제공자"), selection: Binding(get: { preferences.displayedProvider },
                                                              set: { preferences.displayedProvider = $0 })) {
                ForEach(ShelfAskAIProvider.settingsChoices, id: \.self) { provider in
                    Text(provider.title).tag(provider)
                }
            }
            if let preset = preferences.provider.preset {
                LabeledContent(DCText("기본 모델")) {
                    Text(preset.model)
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                keySettings(required: true)
            } else if preferences.provider == .apple {
                LabeledContent(DCText("모델 상태"), value: availability.shelfStatus)
                if availability.shelfCanOpenSystemSettings {
                    Button(DCText("시스템 설정 열기"), action: openSystemSettings)
                }
            } else {
                Picker(DCText("API 형식"), selection: Binding(get: { preferences.customFormat }, set: { preferences.customFormat = $0 })) {
                    Text(DCText("OpenAI 호환")).tag(ShelfAskAIProvider.compatible)
                    Text(ShelfAskAIProvider.ollama.title).tag(ShelfAskAIProvider.ollama)
                }
                serverSettings
            }
            if let connectionMessage {
                Text(connectionMessage).font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            Label(DCText("AI에게 묻기"), systemImage: "questionmark.bubble")
        } footer: {
            Text(connectionDescription)
        }
        .task(id: discovery) { [discovery] in
            guard let discovery else { return }
            await listModels(for: discovery)
        }
        .onAppear { availability = SystemLanguageModel.default.availability }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            availability = SystemLanguageModel.default.availability
        }
        .onChange(of: preferences.provider) { resetServerState() }
        .onChange(of: preferences.address) { resetServerState() }
        .onDisappear(perform: resetServerState)
    }

    private var personalizationSettings: some View {
        Section {
            personalizationField(DCText("기본 문맥"), text: preferences.$context,
                                 placeholder: DCText("예: 자주 사용하는 용어나 배경 정보"),
                                 limit: ShelfAskAIService.contextLimit,
                                 limitMessage: DCText("기본 문맥은 최대 %d자입니다.", ShelfAskAIService.contextLimit))
            personalizationField(DCText("기본 지침"), text: preferences.$instructions,
                                 placeholder: DCText("간결하게 사실을 답합니다."),
                                 limit: ShelfAskAIService.instructionLimit,
                                 limitMessage: DCText("기본 지침은 최대 %d자입니다.", ShelfAskAIService.instructionLimit))
        } header: {
            Text(DCText("답변 맞춤 설정"))
        } footer: {
            Text(DCText("기본 문맥과 지침은 선택 사항이며 각 질문에 함께 사용됩니다."))
        }
    }

    private var connectionDescription: String {
        switch preferences.provider {
        case .apple:
            systemSettingsFailed ? DCText("Apple Intelligence를 설정하려면 시스템 설정을 직접 여세요.")
                : DCText("이 Mac의 Apple Intelligence 모델로 답변합니다.")
        case .openai, .claude, .gemini:
            DCText("질문과 기본 문맥, 기본 지침이 %@ API로 전송됩니다. API 사용 요금이 발생할 수 있습니다.",
                   preferences.provider.title)
        case .ollama:
            DCText("Ollama를 실행한 뒤 설치한 모델을 선택하세요. 질문과 기본 문맥, 기본 지침이 지정한 서버로 전송됩니다.")
        case .compatible:
            DCText("질문과 기본 문맥, 기본 지침이 지정한 서버로 전송됩니다.")
        }
    }

    private func personalizationField(_ title: String, text: Binding<String>, placeholder: String,
                                      limit: Int, limitMessage: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .accessibilityHidden(true)
            TextField(title, text: text, prompt: Text(placeholder), axis: .vertical)
                .lineLimit(2 ... 4)
                .labelsHidden().textFieldStyle(.roundedBorder)
            if text.wrappedValue.count > limit {
                Text(limitMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var serverSettings: some View {
        LabeledContent(DCText("서버 주소")) {
            TextField(DCText("서버 주소"), text: Binding(get: { preferences.address }, set: { preferences.address = $0 }),
                      prompt: Text(preferences.provider == .ollama ? "http://127.0.0.1:11434" : "https://api.example.com/v1"))
                .labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.leading)
                .frame(minWidth: 210, maxWidth: 300)
        }
        LabeledContent(DCText("모델 이름")) {
            TextField(DCText("모델 이름"), text: Binding(get: { preferences.model }, set: { preferences.model = $0 }),
                      prompt: Text(DCText("모델 이름 입력")))
                .labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.leading)
                .frame(minWidth: 210, maxWidth: 300)
        }
        if let problem = preferences.connectionProblem {
            Text(problem).font(.caption).foregroundStyle(.secondary)
        }
        if preferences.provider == .ollama {
            HStack {
                Button(DCText("모델 목록 불러오기")) {
                    guard let endpoint else { return }
                    connectionMessage = nil
                    models = []
                    discovery = Discovery(endpoint: endpoint)
                }
                .disabled(endpoint == nil || discovery != nil)
                if discovery != nil {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel(DCText("모델 목록 확인 중"))
                    Button(DCText("취소")) { discovery = nil }
                }
            }
            if !models.isEmpty {
                Picker(DCText("서버에 설치된 모델"), selection: Binding(
                    get: { models.contains(preferences.model) ? preferences.model : "" },
                    set: { if !$0.isEmpty { preferences.model = $0 } }
                )) {
                    Text(DCText("모델 선택")).tag("")
                    ForEach(models, id: \.self) { Text($0).tag($0) }
                }
            }
        } else {
            keySettings(required: false)
        }
    }

    @ViewBuilder private func keySettings(required: Bool) -> some View {
        let title = required ? DCText("API 키") : DCText("API 키 (선택 사항)")
        LabeledContent(title) {
            SecureField(title, text: $keyDraft, prompt: Text(DCText("키 입력")))
                .labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.leading)
                .frame(minWidth: 170, maxWidth: 300)
                .onSubmit { if canSaveKey { updateKey(remove: false) } }
        }
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                keyActions
                Spacer(minLength: 8)
                keyStorageDescription
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) { keyActions }
                keyStorageDescription
            }
        }
    }

    private var canSaveKey: Bool {
        credential != nil && !keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @ViewBuilder private var keyActions: some View {
        Button(DCText("키 저장")) { updateKey(remove: false) }
            .buttonStyle(.borderedProminent)
            .disabled(!canSaveKey)
        Button(DCText("저장된 키 삭제")) { updateKey(remove: true) }
            .disabled(credential == nil)
    }

    private var keyStorageDescription: some View {
        Text(DCText("API 키는 키체인에 저장됩니다."))
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private func listModels(for request: Discovery) async {
        do {
            let results = try await ShelfAskAIHTTPClient.ollamaModels(at: request.endpoint)
            guard !Task.isCancelled, discovery == request else { return }
            models = results
            if results.isEmpty { connectionMessage = DCText("Ollama 서버에 설치된 모델이 없습니다.") }
        } catch {
            guard !Task.isCancelled, discovery == request else { return }
            connectionMessage = ShelfAskAIService.problem(for: error)
        }
        discovery = nil
    }

    private func updateKey(remove: Bool) {
        guard let credential else { return }
        do {
            if remove {
                try ShelfAskAIKeychain.shared.remove(for: credential)
                connectionMessage = DCText("저장된 API 키를 삭제했습니다.")
            } else {
                try ShelfAskAIKeychain.shared.save(keyDraft, for: credential)
                connectionMessage = DCText("API 키를 키체인에 저장했습니다.")
            }
            keyDraft = ""
        } catch {
            connectionMessage = ShelfAskAIService.problem(for: error)
        }
    }

    private func resetServerState() {
        discovery = nil
        models = []
        connectionMessage = nil
        keyDraft = ""
    }

    private func openSystemSettings() {
        let workspace = NSWorkspace.shared
        guard let settings = workspace.urlForApplication(withBundleIdentifier: "com.apple.systempreferences") else {
            systemSettingsFailed = true
            return
        }
        beginSettingsHandoff()
        systemSettingsFailed = !workspace.open(settings)
    }
}
