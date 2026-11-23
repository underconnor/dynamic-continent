import SwiftUI

struct HostSettingsView: View {
    let model: HostSessionModel
    @ObservedObject var usage: CodexUsageStore
    let refreshDrop: () -> Void
    @AppStorage("notchDropEnabled") private var dropEnabled = true
    @AppStorage("nativeActivityEnabled") private var nativeEnabled = false
    @State private var confirmPurge = false

    var body: some View {
        Form {
            Section {
                Toggle("노치에서 파일 받기", isOn: $dropEnabled)
                    .onChange(of: dropEnabled) { refreshDrop() }
            } header: {
                Text("노치")
            } footer: {
                Text("Finder 파일을 AirDrop 표시 위에 놓으세요. Option(⌥) 키를 누른 채 놓으면 보관함에 담습니다.")
            }
            usageSettings
            Section {
                Toggle("보관함 상태를 Live Activity로 표시", isOn: $nativeEnabled)
                    .disabled(model.nativeStatus == .unsupported)
                    .onChange(of: nativeEnabled) { model.updateActivityPreference() }
            } header: {
                Text("보관함")
            } footer: {
                if let hint = activityHint { Text(hint) }
            }
            if let error = model.storageError {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle")
                }
            } else if model.canPurgePreviousStages {
                Section("저장 공간") {
                    Button("이전 AirDrop 임시 사본 정리…") { confirmPurge = true }
                }
            }
        }
        .onAppear { usage.refreshIfNeeded() }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
        .alert("이전 실행의 임시 사본을 정리할까요?", isPresented: $confirmPurge) {
            Button("취소", role: .cancel) {}
            Button("정리", role: .destructive) { model.purgePreviousStages() }
        } message: {
            Text("이전 AirDrop 전송이 끝났는지 먼저 확인해 주세요. 원본 파일은 보존됩니다.")
        }
    }

    private var usageSettings: some View {
        Section {
            switch usage.state {
            case .available(let snapshot):
                if let window = snapshot.fiveHour { usageRow("5시간", window) }
                if let window = snapshot.weekly { usageRow("주간", window) }
                LabeledContent("마지막 확인", value: snapshot.observedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.callout)
                if snapshot.isStale { Text(snapshot.warning ?? "이전 기록입니다. 새로 고쳐 현재 잔여량을 확인하세요.").foregroundStyle(.secondary) }
            case .loading:
                ProgressView("Codex 사용량 확인 중").controlSize(.small)
            case .unavailable(let message):
                Text(message).foregroundStyle(.secondary)
            case .disconnected:
                Text("Codex를 연결하면 노치에서 남은 사용량을 볼 수 있습니다.")
                    .foregroundStyle(.secondary)
            }
            HStack {
                if usage.isConnected {
                    Button("새로 고침") { usage.refresh() }
                    Menu("연결 옵션") {
                        Button("세션 폴더 연결…") { usage.chooseSessionsFolder() }
                        if usage.hasLiveHelper && usage.isSessionsConnected {
                            Button(usage.isLiveEnabled ? "세션 기록 사용" : "App Server 사용") {
                                usage.setLiveEnabled(!usage.isLiveEnabled)
                            }
                        }
                        Divider()
                        Button("연결 해제") { usage.disconnect() }
                    }
                } else if usage.hasLiveHelper {
                    Button("Codex 연결") { usage.setLiveEnabled(true) }
                } else {
                    Button("세션 폴더 연결…") { usage.chooseSessionsFolder() }
                }
            }
        } header: {
            Text("Codex 사용량")
        } footer: {
            Text(usage.sourceDescription)
        }
    }

    private func usageRow(_ label: String, _ window: CodexUsageWindow) -> some View {
        LabeledContent(label) {
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(window.remainingPercent.formatted(.number.precision(.fractionLength(0...1))))% 남음")
                    .monospacedDigit()
                if let reset = window.resetsAt {
                    Text("\(reset.formatted(date: .abbreviated, time: .shortened)) 초기화")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var activityHint: LocalizedStringKey? {
        switch model.nativeStatus {
        case .unsupported:
            return "이 기능에는 macOS 27.3 이상과 Live Activity 지원 버전의 앱이 필요합니다."
        case .notAuthorized where nativeEnabled:
            return "시스템 설정에서 Live Activity를 허용해 주세요."
        case .startFailed where nativeEnabled:
            return "보관함 활동을 시작하지 못했습니다."
        default:
            return nil
        }
    }
}
