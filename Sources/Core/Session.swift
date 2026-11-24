import Foundation

public struct SessionFile: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let name: String
    public var selectedFolder: String { url.deletingLastPathComponent().path }
    let url: URL
    let identity: FileIdentity
    let volumeID: UUID?
    var bookmark: FileBookmark?

    init(url: URL, identity: FileIdentity, volumeID: UUID?, bookmark: FileBookmark?) {
        id = UUID()
        name = url.lastPathComponent
        self.url = url
        self.identity = identity
        self.volumeID = volumeID
        self.bookmark = bookmark
    }
}

public enum SharePhase: String, Codable, Sendable {
    case collecting, preparing, ready, presentingShareUI, serviceWillShare
    case serviceCompleted, cancelled, failed, outcomeUnknown
}

public enum ShareOutcome: String, Codable, Sendable {
    case completed, cancelled, failed, serviceEnded, unknown

    var phase: SharePhase {
        switch self {
        case .completed: .serviceCompleted
        case .cancelled: .cancelled
        case .failed: .failed
        case .serviceEnded, .unknown: .outcomeUnknown
        }
    }
}

public struct ShareAttempt: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let files: [SessionFile]
    // Absent in older sessions and in attempts that share the whole tray.
    let requiresShelfSelection: Bool?

    init(id: UUID, files: [SessionFile], requiresShelfSelection: Bool? = nil) {
        self.id = id
        self.files = files
        self.requiresShelfSelection = requiresShelfSelection
    }
}

public struct ShareSession: Codable, Equatable, Sendable {
    public fileprivate(set) var id = UUID()
    public fileprivate(set) var revision = 0
    public fileprivate(set) var files: [SessionFile] = []
    public fileprivate(set) var phase: SharePhase = .collecting
    public fileprivate(set) var activityHidden = false
    public fileprivate(set) var attempt: ShareAttempt?
    public fileprivate(set) var lastOutcome: ShareOutcome?

    public var activityFileCount: Int { activityHidden ? 0 : files.count }

    mutating func add(_ newFiles: [SessionFile]) {
        if files.isEmpty { id = UUID() }
        files.append(contentsOf: newFiles)
        if attempt == nil { phase = .ready }
    }

    mutating func remove(_ ids: Set<UUID>) {
        files.removeAll { ids.contains($0.id) }
        if attempt == nil { phase = files.isEmpty ? .collecting : .ready }
    }

    mutating func setActivityHidden(_ value: Bool) {
        if activityHidden && !value && !files.isEmpty { id = UUID() }
        activityHidden = value
    }

    mutating func start(selection: [SessionFile]?) -> ShareAttempt {
        let newAttempt = ShareAttempt(id: UUID(), files: selection ?? files,
                                      requiresShelfSelection: selection == nil ? nil : true)
        attempt = newAttempt
        lastOutcome = nil
        phase = .preparing
        return newAttempt
    }

    mutating func present(bookmarks: [UUID: FileBookmark]) {
        for index in files.indices {
            if let bookmark = bookmarks[files[index].id] {
                files[index].bookmark = bookmark
            }
        }
        phase = .presentingShareUI
    }

    mutating func willShare() {
        phase = .serviceWillShare
    }

    mutating func end(_ outcome: ShareOutcome) {
        if attempt?.files.map(\.id) == files.map(\.id) {
            phase = outcome.phase
        } else {
            phase = files.isEmpty ? .collecting : .ready
        }
        lastOutcome = outcome
        attempt = nil
    }

    mutating func advanceRevision() throws {
        guard revision >= 0, revision < Int.max else { throw SessionStoreError.invalidState }
        revision += 1
    }
}

public enum SessionAction: String, Hashable, Sendable {
    case open, share, close
}

public struct SessionLink: Equatable, Sendable {
    public let sessionID: UUID
    public let revision: Int
    public let action: SessionAction

    public init?(_ url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "dynamiccontinent",
              parts.host?.lowercased() == "session",
              parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil,
              parts.percentEncodedPath.count == 37, parts.percentEncodedPath.hasPrefix("/"),
              let id = UUID(uuidString: String(parts.percentEncodedPath.dropFirst())),
              let query = parts.queryItems, query.count == 2,
              let actionValue = query.first(where: { $0.name == "action" })?.value,
              let action = SessionAction(rawValue: actionValue),
              let revisionValue = query.first(where: { $0.name == "revision" })?.value,
              let revision = Int(revisionValue), revision >= 0, String(revision) == revisionValue
        else { return nil }
        sessionID = id
        self.revision = revision
        self.action = action
    }

    public func matches(_ session: ShareSession) -> Bool {
        sessionID == session.id && revision == session.revision && session.activityFileCount > 0
    }
}
