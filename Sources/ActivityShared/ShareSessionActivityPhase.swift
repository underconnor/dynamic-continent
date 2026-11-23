enum ShareSessionActivityPhase: String, Codable, Hashable, Sendable {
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

    enum ShareAction {
        case share
        case retry
    }

    init(phaseName: String) {
        self = Self(rawValue: phaseName) ?? .unknown
    }

    var isTransient: Bool {
        switch self {
        case .preparing, .presentingShareUI, .serviceWillShare: true
        default: false
        }
    }

    func shareAction(fileCount: Int, isStale: Bool, hasAttempt: Bool = false) -> ShareAction? {
        guard fileCount > 0, !isStale, !hasAttempt else { return nil }
        switch self {
        case .ready: return .share
        case .cancelled, .failed, .outcomeUnknown: return .retry
        default: return nil
        }
    }
}
