#if os(macOS) && NATIVE_ACTIVITY
import ActivityKit
import Foundation

@available(macOS 27.3, *)
struct ShareSessionActivityAttributes: ActivityAttributes {
    let sessionID: UUID

    struct ContentState: Codable, Hashable, Sendable {
        let revision: Int
        let fileCount: Int
        let phase: Phase
    }

    enum Phase: String, Codable, Hashable, Sendable {
        case collecting
        case preparing
        case ready
        case presentingShareUI
        case serviceWillShare
        case serviceCompleted
        case cancelled
        case failed
        case outcomeUnknown
        case unknown

        var isTransient: Bool {
            switch self {
            case .preparing, .presentingShareUI, .serviceWillShare: true
            default: false
            }
        }
    }
}
#endif
