#if os(macOS) && NATIVE_ACTIVITY
import ActivityKit
import Foundation

@available(macOS 27.3, *)
struct ShareSessionActivityAttributes: ActivityAttributes {
    let sessionID: UUID

    struct ContentState: Codable, Hashable, Sendable {
        let revision: Int
        let fileCount: Int
        let phase: ShareSessionActivityPhase
        var languageCode: String? = nil
    }
}
#endif
