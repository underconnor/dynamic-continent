import Darwin
import Foundation

public enum SessionStoreError: LocalizedError {
    case alreadyOpen, invalidState, unsupportedSchema

    public var errorDescription: String? {
        switch self {
        case .alreadyOpen: "다른 앱 인스턴스가 공유 세션을 사용하고 있습니다."
        case .invalidState: "저장된 공유 세션을 읽을 수 없습니다."
        case .unsupportedSchema: "이 버전에서 열 수 없는 공유 세션입니다."
        }
    }
}

public enum DroppedShareError: LocalizedError, Equatable {
    case empty, alreadySharing, duplicateFile

    public var errorDescription: String? {
        switch self {
        case .empty: "드롭한 파일이 없습니다."
        case .alreadySharing: "진행 중인 AirDrop이 끝난 뒤 다시 시도하세요."
        case .duplicateFile: "이번 드롭에 같은 파일이 여러 번 들어 있습니다. 한 번씩 선택해 다시 시도하세요."
        }
    }
}

public enum ShelfShareError: Error, Equatable {
    case invalidSelection
}

public struct ImportReport: Sendable {
    public let added: Int
    public let duplicates: Int
    public let rejected: [FileVaultError]
}

@MainActor
public final class SessionStore {
    private static let stageRetentionInterval: TimeInterval = 7 * 24 * 60 * 60

    private struct PendingDrop: Codable {
        let id: UUID
        var phase: SharePhase = .preparing
    }

    private struct State: Codable {
        var schemaVersion = 1
        var session = ShareSession()
        var pendingDrop: PendingDrop?
        var lastDropOutcome: ShareOutcome?
        var retainedStages: Set<UUID> = []
        var retentionDates: [UUID: Date]?

        mutating func retain(_ id: UUID, since date: Date) {
            retainedStages.insert(id)
            var dates = retentionDates ?? [:]
            dates[id] = date
            retentionDates = dates
        }

        mutating func release(_ id: UUID) {
            retainedStages.remove(id)
            retentionDates?[id] = nil
        }
    }

    public let vault: FileVault
    private let stateURL: URL
    private let lock: StoreLock
    private var state: State
    private var inheritedStages: Set<UUID> = []
    private let clock: () -> Date

    public var session: ShareSession { state.session }
    public var droppedAttemptID: UUID? { state.pendingDrop?.id }
    public var lastDropOutcome: ShareOutcome? { state.lastDropOutcome }
    public private(set) var recoveredInterruptedDrop = false
    public var isSharing: Bool { session.attempt != nil || droppedAttemptID != nil }

    public var canPurgePreviousStages: Bool { !inheritedStages.isEmpty && !isSharing }

    public convenience init(directory: URL) throws {
        try self.init(directory: directory, clock: { .now })
    }

    init(directory: URL, clock: @escaping () -> Date) throws {
        self.clock = clock
        let directory = directory.deletingLastPathComponent().resolvingSymlinksInPath()
            .appendingPathComponent(directory.lastPathComponent, isDirectory: true)
        try FileVault.createPrivateDirectory(directory, withIntermediateDirectories: true)
        lock = try StoreLock(url: directory.appendingPathComponent("session.lock"))
        stateURL = directory.appendingPathComponent("session.json")
        vault = try FileVault(root: directory.appendingPathComponent("Staging", isDirectory: true))

        if try FileVault.exists(stateURL) {
            guard try FileVault.metadata(stateURL).isRegular else { throw SessionStoreError.invalidState }
            let data = try Data(contentsOf: stateURL)
            let decoder = JSONDecoder()
            struct Header: Decodable { let schemaVersion: Int }
            guard try decoder.decode(Header.self, from: data).schemaVersion == 1 else {
                throw SessionStoreError.unsupportedSchema
            }
            state = try decoder.decode(State.self, from: data)
            try Self.validate(state)
        } else {
            state = State()
            try save(state)
        }

        if let interrupted = state.session.attempt {
            try update { next in
                if next.session.phase != .preparing {
                    next.retain(interrupted.id, since: clock())
                }
                next.session.end(.unknown)
            }
        }
        if let interrupted = state.pendingDrop {
            try updateDrop { next in
                if interrupted.phase != .preparing {
                    next.retain(interrupted.id, since: clock())
                }
                next.pendingDrop = nil
                next.lastDropOutcome = .unknown
            }
            recoveredInterruptedDrop = true
        }
        let now = clock()
        var recovered = state
        for id in state.retainedStages {
            if let date = state.retentionDates?[id] {
                if now.timeIntervalSince(date) >= Self.stageRetentionInterval { recovered.release(id) }
            } else {
                recovered.retain(id, since: now)
            }
        }
        if recovered.retainedStages != state.retainedStages || recovered.retentionDates != state.retentionDates {
            try save(recovered)
            state = recovered
        }
        inheritedStages = state.retainedStages
        vault.reconcile(keeping: inheritedStages)
    }

    @discardableResult
    public func add(_ urls: [URL]) throws -> ImportReport {
        var known = Set(session.files.map(\.identity))
        var paths = Set(session.files.map(\.url))
        var added: [SessionFile] = []
        var duplicates = 0
        var rejected: [FileVaultError] = []
        for url in urls {
            do {
                let file = try FileVault.reference(to: url)
                if known.contains(file.identity) || paths.contains(file.url) {
                    duplicates += 1
                } else if session.files.count + added.count >= FileVault.maximumFiles {
                    rejected.append(.tooManyFiles)
                } else {
                    added.append(file)
                    known.insert(file.identity)
                    paths.insert(file.url)
                }
            } catch let error as FileVaultError {
                rejected.append(error)
            }
        }
        if !added.isEmpty { try update { $0.session.add(added) } }
        return ImportReport(added: added.count, duplicates: duplicates, rejected: rejected)
    }

    public func remove(_ ids: Set<UUID>) throws {
        guard !ids.isDisjoint(with: session.files.map(\.id)) else { return }
        try update { next in
            next.session.remove(ids)
            if next.session.files.isEmpty { next.session.setActivityHidden(false) }
        }
    }

    public func setActivityHidden(_ value: Bool) throws {
        guard !session.files.isEmpty, session.activityHidden != value else { return }
        try update { $0.session.setActivityHidden(value) }
    }

    public func beginShare(selectedFileIDs: Set<UUID>? = nil) throws -> ShareAttempt? {
        guard !isSharing else { return nil }
        let selection = try selectedFileIDs.map { ids in
            let selected = session.files.filter { ids.contains($0.id) }
            guard !ids.isEmpty, selected.count == ids.count else { throw ShelfShareError.invalidSelection }
            return selected
        }
        guard !session.files.isEmpty else { return nil }
        var next = state
        let attempt = next.session.start(selection: selection)
        try commit(next)
        return attempt
    }

    public func beginDrop(_ urls: [URL]) throws -> DroppedSharePreparation {
        guard !isSharing else { throw DroppedShareError.alreadySharing }
        guard !urls.isEmpty else { throw DroppedShareError.empty }
        guard urls.count <= FileVault.maximumFiles else { throw FileVaultError.tooManyFiles }
        let selection = DropFileSelection(urls)
        var paths: Set<URL> = []
        var identities: Set<FileIdentity> = []
        let files = try selection.urls.map { url in
            let file = try FileVault.reference(to: url, recordBookmark: false)
            guard paths.insert(file.url).inserted, identities.insert(file.identity).inserted else {
                throw DroppedShareError.duplicateFile
            }
            return file
        }
        let attempt = ShareAttempt(id: UUID(), files: files)
        try updateDrop { next in
            next.pendingDrop = PendingDrop(id: attempt.id)
            next.lastDropOutcome = nil
        }
        return DroppedSharePreparation(attempt: attempt, selection: selection)
    }

    @discardableResult
    public func markPresenting(_ batch: StagedBatch) throws -> Bool {
        if droppedAttemptID == batch.attemptID, state.pendingDrop?.phase == .preparing {
            try updateDrop { $0.pendingDrop?.phase = .presentingShareUI }
            return true
        }
        guard let attempt = session.attempt, attempt.id == batch.attemptID, session.phase == .preparing else {
            return false
        }
        if attempt.requiresShelfSelection == true {
            let currentIDs = Set(session.files.map(\.id))
            guard attempt.files.allSatisfy({ currentIDs.contains($0.id) }) else {
                throw ShelfShareError.invalidSelection
            }
        }
        try update { $0.session.present(bookmarks: batch.refreshedBookmarks) }
        return true
    }

    @discardableResult
    public func markWillShare(_ id: UUID) throws -> Bool {
        if droppedAttemptID == id, state.pendingDrop?.phase == .presentingShareUI {
            try updateDrop { $0.pendingDrop?.phase = .serviceWillShare }
            return true
        }
        guard session.attempt?.id == id, session.phase == .presentingShareUI else { return false }
        try update { $0.session.willShare() }
        return true
    }

    @discardableResult
    public func preparationFailed(_ id: UUID) throws -> Bool {
        if droppedAttemptID == id, state.pendingDrop?.phase == .preparing {
            try finishDrop(id, as: .failed)
            vault.discard(id)
            return true
        }
        guard session.attempt?.id == id, session.phase == .preparing else { return false }
        try update { $0.session.end(.failed) }
        vault.discard(id)
        return true
    }

    @discardableResult
    public func finish(_ id: UUID, as outcome: ShareOutcome) throws -> Bool {
        if droppedAttemptID == id,
           state.pendingDrop?.phase == .presentingShareUI || state.pendingDrop?.phase == .serviceWillShare {
            try finishDrop(id, as: outcome)
        } else if session.attempt?.id == id, session.phase == .presentingShareUI || session.phase == .serviceWillShare {
            try update { next in
                if outcome == .unknown { next.retain(id, since: clock()) }
                next.session.end(outcome)
            }
        } else if outcome != .unknown, state.retainedStages.contains(id) {
            // A late terminal callback can release its own stage. Keep any newer result intact.
            var next = state
            next.release(id)
            try save(next)
            state = next
            inheritedStages.remove(id)
        } else {
            return false
        }
        if outcome != .unknown { vault.discard(id) }
        return true
    }

    public func purgePreviousStages() throws {
        guard canPurgePreviousStages else { return }
        let ids = inheritedStages
        var next = state
        for id in ids { next.release(id) }
        try save(next)
        state = next
        inheritedStages = []
        for id in ids { vault.discard(id) }
    }

    private func finishDrop(_ id: UUID, as outcome: ShareOutcome) throws {
        try updateDrop { next in
            if outcome == .unknown { next.retain(id, since: clock()) }
            next.pendingDrop = nil
            next.lastDropOutcome = outcome
        }
    }

    private func updateDrop(_ change: (inout State) -> Void) throws {
        var next = state
        change(&next)
        try save(next)
        state = next
    }

    private func update(_ change: (inout State) -> Void) throws {
        var next = state
        change(&next)
        try commit(next)
    }

    private func commit(_ next: State) throws {
        var next = next
        try next.session.advanceRevision()
        try save(next)
        state = next
    }

    private func save(_ next: State) throws {
        try JSONEncoder().encode(next).write(to: stateURL, options: .atomic)
    }

    private static func validate(_ state: State) throws {
        let session = state.session
        guard session.revision >= 0, session.revision < Int.max,
              session.files.count <= FileVault.maximumFiles,
              Set(session.files.map(\.id)).count == session.files.count,
              Set(session.files.map(\.url)).count == session.files.count,
              !session.activityHidden || !session.files.isEmpty
        else { throw SessionStoreError.invalidState }
        if let pending = state.pendingDrop {
            guard session.attempt == nil,
                  [.preparing, .presentingShareUI, .serviceWillShare].contains(pending.phase),
                  !state.retainedStages.contains(pending.id)
            else { throw SessionStoreError.invalidState }
        }
        switch session.phase {
        case .preparing, .presentingShareUI, .serviceWillShare:
            guard let attempt = session.attempt,
                  !attempt.files.isEmpty, attempt.files.count <= FileVault.maximumFiles,
                  Set(attempt.files.map(\.id)).count == attempt.files.count,
                  !state.retainedStages.contains(attempt.id)
            else { throw SessionStoreError.invalidState }
        default:
            guard session.attempt == nil else { throw SessionStoreError.invalidState }
        }
    }
}

private final class StoreLock {
    private let descriptor: Int32

    init(url: URL) throws {
        let fd = open(url.path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK, 0o600)
        guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_uid == geteuid() else {
            close(fd)
            throw SessionStoreError.invalidState
        }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            let code = errno
            close(fd)
            if code == EWOULDBLOCK { throw SessionStoreError.alreadyOpen }
            throw POSIXError(.init(rawValue: code) ?? .EIO)
        }
        descriptor = fd
    }

    deinit { close(descriptor) }
}
