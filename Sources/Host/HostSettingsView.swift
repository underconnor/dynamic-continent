import SwiftUI

struct HostSettingsView: View {
    let model: HostSessionModel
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
