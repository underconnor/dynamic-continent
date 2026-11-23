#if os(macOS) && NATIVE_ACTIVITY
import AppIntents
import Foundation

@available(macOS 27.3, *)
struct ShareNativeSessionIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "AirDrop"
    static let isDiscoverable = false
    static let supportedModes: IntentModes = .foreground(.immediate)

    @Parameter(title: "세션 ID")
    var sessionID: String

    @Parameter(title: "목록 버전")
    var revision: Int

    init() {}

    init(sessionID: UUID, revision: Int) {
        self.sessionID = sessionID.uuidString
        self.revision = revision
    }

    func perform() async throws -> some IntentResult {
        try await NativeSessionActionDispatcher.shared.dispatch(
            sessionID: sessionID, revision: revision, action: .share
        )
        return .result()
    }
}

@available(macOS 27.3, *)
struct CloseNativeSessionIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "활동 닫기"
    static let isDiscoverable = false
    static let supportedModes: IntentModes = .background

    @Parameter(title: "세션 ID")
    var sessionID: String

    @Parameter(title: "목록 버전")
    var revision: Int

    init() {}

    init(sessionID: UUID, revision: Int) {
        self.sessionID = sessionID.uuidString
        self.revision = revision
    }

    func perform() async throws -> some IntentResult {
        try await NativeSessionActionDispatcher.shared.dispatch(
            sessionID: sessionID, revision: revision, action: .close
        )
        return .result()
    }
}
#endif
