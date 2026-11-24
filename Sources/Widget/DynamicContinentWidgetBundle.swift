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

    private var statusLabel: LocalizedStringKey? {
        switch state.phase.inlineStatus(isStale: context.isStale) {
        case .preparing: return "파일 준비 중"
        case .failed: return "공유 실패"
        case nil: return nil
        }
    }

    var statusIcon: some View {
        Image(systemName: "tray.full")
            .accessibilityLabel(Text(statusLabel ?? "파일 보관함"))
    }

    var count: some View {
        Text("\(state.fileCount)개")
            .monospacedDigit()
            .accessibilityLabel(Text("파일 \(state.fileCount)개"))
    }

    @ViewBuilder
    var status: some View {
        if let statusLabel { Text(statusLabel).font(.subheadline) }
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
            if state.phase.shareAction(fileCount: state.fileCount, isStale: context.isStale) != nil {
                let title: LocalizedStringKey = state.phase == .failed ? "다시 시도" : "AirDrop"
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
