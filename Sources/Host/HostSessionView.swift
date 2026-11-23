import IslandCore
import SwiftUI

struct HostSessionView: View {
    let model: HostSessionModel
    let add: () -> Void
    let share: () -> Void

    @State private var selection: Set<UUID> = []

    var body: some View {
        VStack(spacing: 0) {
            if let session = model.session {
                header(session)
                Divider()
                fileList(session.files)
                Divider()
                footer(session)
            } else {
                ContentUnavailableView(
                    "공유 세션을 열 수 없습니다",
                    systemImage: "exclamationmark.triangle",
                    description: Text(model.storageError ?? "앱을 다시 실행해 주세요.")
                )
            }
        }
        .frame(minWidth: 420, minHeight: 330)
    }

    private func header(_ session: ShareSession) -> some View {
        HStack(spacing: 12) {
            Text("공유 세션")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text("파일 \(session.files.count)개")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Button(action: add) { Label("파일 추가", systemImage: "plus") }
            Button(action: share) { Label("AirDrop", systemImage: "airdrop") }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canShare)
        }
        .padding(16)
    }

    private func fileList(_ files: [SessionFile]) -> some View {
        let counts = Dictionary(grouping: files, by: \.name).mapValues(\.count)
        return Group {
            if files.isEmpty {
                ContentUnavailableView(
                    "공유할 파일이 없습니다",
                    systemImage: "tray",
                    description: Text("파일을 모아 한 번에 AirDrop할 수 있습니다.")
                )
            } else {
                List(files, selection: $selection) { file in
                    let needsFolder = counts[file.name, default: 0] > 1
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: file.name)
                            if needsFolder {
                                Text(verbatim: file.selectedFolder)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } icon: {
                        Image(systemName: "doc")
                    }
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(needsFolder ? file.selectedFolder : file.name)
                    .tag(file.id)
                }
                .listStyle(.inset)
                .accessibilityLabel("공유할 파일")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func footer(_ session: ShareSession) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let nativeMessage = nativeMessage {
                Text(nativeMessage)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if let outcome = session.lastOutcome, session.phase == .ready || session.phase == .collecting {
                Text("직전 전송: \(resultText(outcome))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if let feedback = model.feedback {
                Label(feedback, systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                if session.phase == .preparing {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityHidden(true)
                }
                Text(status(for: session))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                if session.activityHidden, model.nativeStatus != .unsupported {
                    Button("활동 다시 표시") { model.setActivityHidden(false) }
                }
                Button("선택 제거") {
                    model.remove(selection)
                    selection.removeAll()
                }
                .disabled(selection.isEmpty)
                .keyboardShortcut(.delete, modifiers: [])
                Button("목록 비우기") {
                    model.remove(Set(session.files.map(\.id)))
                    selection.removeAll()
                }
                .disabled(session.files.isEmpty)
            }
        }
        .padding(12)
    }

    private var nativeMessage: String? {
        switch model.nativeStatus {
        case .unsupported:
            if #available(macOS 27.3, *) { return "이 빌드는 Live Activity를 지원하지 않습니다." }
            return "Dynamic Island의 Live Activity는 macOS 27.3부터 지원됩니다."
        case .notAuthorized: return "시스템에서 Live Activity가 허용되지 않았습니다."
        case .startFailed: return "Live Activity를 시작할 수 없습니다."
        case .dismissedOrEnded: return "Live Activity가 종료되었습니다."
        case .idle, .registered: return nil
        }
    }

    private func status(for session: ShareSession) -> String {
        switch session.phase {
        case .collecting: "파일을 추가하세요."
        case .ready: "공유 준비됨"
        case .preparing: "공유할 파일 준비 중"
        case .presentingShareUI: "시스템 AirDrop에서 계속하세요."
        case .serviceWillShare: "AirDrop이 공유를 시작합니다."
        case .serviceCompleted: "AirDrop이 공유를 완료했습니다."
        case .cancelled: "AirDrop이 취소되었습니다."
        case .failed: "AirDrop을 완료할 수 없습니다."
        case .outcomeUnknown: resultText(session.lastOutcome ?? .unknown)
        }
    }

    private func resultText(_ outcome: ShareOutcome) -> String {
        switch outcome {
        case .completed: "AirDrop이 공유를 완료했습니다."
        case .cancelled: "AirDrop이 취소되었습니다."
        case .failed: "AirDrop을 완료할 수 없습니다."
        case .serviceEnded: "AirDrop이 닫혔습니다. 수신 결과는 확인할 수 없습니다."
        case .unknown: "AirDrop 결과를 확인할 수 없습니다."
        }
    }
}
