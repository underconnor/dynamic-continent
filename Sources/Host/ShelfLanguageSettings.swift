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

struct ShelfAskAIConnectionSettings: View {
    @State private var model = SystemLanguageModel.default
    @State private var systemSettingsFailed = false

    var body: some View {
        Section {
            LabeledContent("Apple Intelligence", value: model.availability.shelfStatus)
            if model.availability.shelfCanOpenSystemSettings {
                Button(DCText("시스템 설정 열기"), action: openSystemSettings)
            }
        } header: {
            Label(DCText("AI에게 묻기"), systemImage: "questionmark.bubble")
        } footer: {
            if systemSettingsFailed {
                Text(DCText("Apple Intelligence를 설정하려면 시스템 설정을 직접 여세요."))
            } else {
                Text(DCText("이 Mac의 Apple Intelligence 모델로 답변합니다."))
            }
        }
    }

    private func openSystemSettings() {
        let workspace = NSWorkspace.shared
        guard let settings = workspace.urlForApplication(withBundleIdentifier: "com.apple.systempreferences") else {
            systemSettingsFailed = true
            return
        }
        systemSettingsFailed = !workspace.open(settings)
    }
}
