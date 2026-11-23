#if os(macOS) && NATIVE_ACTIVITY
import Foundation
import SwiftUI
import WidgetKit

@main
@available(macOS 27.3, *)
struct DynamicContinentWidgetBundle: WidgetBundle {
    var body: some Widget {
        ShareSessionLiveActivity()
    }
}

@available(macOS 27.3, *)
private struct ShareSessionLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ShareSessionActivityAttributes.self) { context in
            let presentation = SessionPresentation(context: context)
            VStack(alignment: .leading, spacing: 10) {
                presentation.summary
                presentation.actions
            }
            .padding()
            .widgetURL(presentation.openURL)
        } dynamicIsland: { context in
            let presentation = SessionPresentation(context: context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    presentation.statusIcon
                }
                DynamicIslandExpandedRegion(.trailing) {
                    presentation.count
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        presentation.status
                        presentation.actions
                    }
                }
            } compactLeading: {
                presentation.statusIcon
            } compactTrailing: {
                presentation.count
            } minimal: {
                presentation.statusIcon
            }
            .widgetURL(presentation.openURL)
        }
    }
}

@available(macOS 27.3, *)
@MainActor
private struct SessionPresentation {
    let context: ActivityViewContext<ShareSessionActivityAttributes>

    private var sessionID: UUID { context.attributes.sessionID }
    private var state: ShareSessionActivityAttributes.ContentState { context.state }

    var openURL: URL {
        NativeActivityActionURL.make(sessionID: sessionID, revision: state.revision, action: .open)
    }

    private var statusLabel: LocalizedStringKey {
        if context.isStale { return "상태 확인 필요" }
        switch state.phase {
        case .collecting: return "공유할 파일 모으는 중"
        case .preparing: return "파일 준비 중"
        case .ready: return "AirDrop 준비됨"
        case .presentingShareUI, .serviceWillShare: return "시스템 AirDrop에서 계속"
        case .serviceCompleted: return "공유 완료"
        case .cancelled: return "공유 취소됨"
        case .failed: return "공유 실패"
        case .outcomeUnknown: return "AirDrop 결과 미확인"
        case .unknown: return "상태 확인 필요"
        }
    }

    var statusIcon: some View {
        Image(systemName: context.isStale ? "clock" : "tray.full")
            .accessibilityLabel(Text(statusLabel))
    }

    var count: some View {
        Text("\(state.fileCount)개")
            .monospacedDigit()
            .accessibilityLabel(Text("파일 \(state.fileCount)개"))
    }

    var status: some View {
        Text(statusLabel)
            .font(.subheadline)
    }

    var summary: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("공유할 파일 \(state.fileCount)개")
                .font(.headline)
            status
        }
    }

    var actions: some View {
        HStack(spacing: 8) {
            if let action = state.phase.shareAction(fileCount: state.fileCount, isStale: context.isStale) {
                let title: LocalizedStringKey = action == .retry ? "다시 시도" : "AirDrop"
                Button(intent: ShareNativeSessionIntent(sessionID: sessionID, revision: state.revision)) {
                    Text(title)
                }
            }
            Link("보관함 열기", destination: openURL)
            Button(intent: CloseNativeSessionIntent(sessionID: sessionID, revision: state.revision)) {
                Text("활동 닫기")
            }
        }
    }
}
#endif
