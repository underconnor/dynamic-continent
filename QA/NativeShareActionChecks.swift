import Foundation
import IslandCore

@main
@MainActor
enum NativeShareActionChecks {
    private struct CheckFailure: LocalizedError {
        let errorDescription: String?

        init(_ message: String) {
            errorDescription = message
        }
    }

    static func main() async throws {
        try checkEligibility()
        try checkActivityStatus()
        let workspace = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        for (outcome, expectedPhase): (ShareOutcome, SharePhase) in [
            (.cancelled, .cancelled), (.failed, .failed),
            (.unknown, .outcomeUnknown), (.serviceEnded, .outcomeUnknown),
        ] {
            try await checkRetry(outcome, expectedPhase: expectedPhase, workspace: workspace)
            print("Passed retry and replay checks for \(outcome.rawValue)")
        }
    }

    private static func checkActivityStatus() throws {
        for phase: ShareSessionActivityPhase in [
            .collecting, .ready, .presentingShareUI, .serviceWillShare, .serviceCompleted, .cancelled, .outcomeUnknown, .unknown,
        ] {
            try expect(phase.inlineStatus(isStale: false) == nil, "\(phase) should not announce a routine AirDrop state")
        }
        try expect(ShareSessionActivityPhase.preparing.inlineStatus(isStale: false) == .preparing,
                   "An active preparation remains visible in the Activity")
        try expect(ShareSessionActivityPhase.failed.inlineStatus(isStale: false) == .failed,
                   "An actual failure remains visible in the Activity")
        try expect(ShareSessionActivityPhase.preparing.inlineStatus(isStale: true) == nil,
                   "A stale snapshot should not announce an unconfirmed result")
        print("Passed Activity status suppression and actionable failure checks")
    }

    private static func checkEligibility() throws {
        try expect(ShareSessionActivityPhase.ready.shareAction(fileCount: 1, isStale: false) == .share,
                   "A ready session should offer AirDrop")
        for phase: ShareSessionActivityPhase in [.cancelled, .failed, .outcomeUnknown] {
            try expect(phase.shareAction(fileCount: 1, isStale: false) == .retry,
                       "\(phase) should offer retry")
            try expect(phase.shareAction(fileCount: 1, isStale: true) == nil,
                       "A stale \(phase) snapshot should block retry")
            try expect(phase.shareAction(fileCount: 0, isStale: false) == nil,
                       "An empty or hidden \(phase) snapshot should block retry")
            try expect(phase.shareAction(fileCount: 1, isStale: false, hasAttempt: true) == nil,
                       "An existing attempt should block retry")
        }
        for phase: ShareSessionActivityPhase in [
            .collecting, .preparing, .presentingShareUI, .serviceWillShare, .serviceCompleted,
            .init(phaseName: "unrecognized"),
        ] {
            try expect(phase.shareAction(fileCount: 1, isStale: false) == nil,
                       "\(phase) should block sharing")
        }
    }

    private static func checkRetry(_ outcome: ShareOutcome, expectedPhase: SharePhase, workspace: URL) async throws {
        let directory = workspace.appendingPathComponent(outcome.rawValue, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fixture = directory.appendingPathComponent("share.txt")
        try Data("Synthetic share fixture".utf8).write(to: fixture)
        let storeDirectory = directory.appendingPathComponent("store", isDirectory: true)
        let previousAttempt = try prepareTerminal(outcome, file: fixture, storeDirectory: storeDirectory)

        let store = try SessionStore(directory: storeDirectory)
        let terminal = store.session
        try expect(terminal.phase == expectedPhase && terminal.lastOutcome == outcome && terminal.attempt == nil,
                   "Reopening should preserve the terminal result without starting a new attempt")
        let url = shareURL(terminal)
        try expect(HostSessionActionRouting.externalOpen(url, session: terminal) == nil,
                   "An external share URL should be rejected even when a retry is available")
        let wrongSessionURL = NativeActivityActionURL.make(sessionID: UUID(), revision: terminal.revision, action: .share)
        do {
            _ = try HostSessionActionRouting.nativeAction(wrongSessionURL, session: terminal)
            throw CheckFailure("A different session ID should block retry")
        } catch NativeSessionActionError.staleRequest {
        }

        let dispatcher = NativeSessionActionDispatcher()
        dispatcher.register { url in
            let link = try HostSessionActionRouting.nativeAction(url, session: store.session)
            try HostSessionActionRouting.requireCurrent(link, session: store.session)
            guard try store.beginShare() != nil else { throw NativeSessionActionError.operationFailed }
        }
        try expect(store.session == terminal, "Registration should leave the terminal session unchanged")

        try await dispatcher.dispatch(sessionID: terminal.id.uuidString, revision: terminal.revision, action: .share)
        let retry = try require(store.session.attempt, "The explicit click should start a new attempt")
        try expect(retry.id != previousAttempt.id && retry.files.map(\.id) == previousAttempt.files.map(\.id),
                   "The retry should use a new attempt ID and the same file selection")
        try expect(store.session.revision == terminal.revision + 1, "Exactly one attempt should be committed")

        do {
            try await dispatcher.dispatch(sessionID: terminal.id.uuidString, revision: terminal.revision, action: .share)
            throw CheckFailure("Replaying the original revision should fail")
        } catch NativeSessionActionError.staleRequest {
            try expect(store.session.attempt?.id == retry.id && store.session.revision == terminal.revision + 1,
                       "A replay should leave the active attempt intact")
        }

        try expectShareBlocked(store.session)
        let stagedRetry = try store.vault.stage(retry)
        try expect(store.markPresenting(stagedRetry), "The retry should enter the presenting phase")
        try expectShareBlocked(store.session)
        try expect(store.markWillShare(retry.id), "The retry should enter the will-share phase")
        try expectShareBlocked(store.session)
        try expect(store.finish(retry.id, as: .completed), "The retry should finish")
        try expectShareBlocked(store.session)
    }

    private static func prepareTerminal(_ outcome: ShareOutcome, file: URL, storeDirectory: URL) throws -> ShareAttempt {
        let store = try SessionStore(directory: storeDirectory)
        try store.add([file])
        let attempt = try require(store.beginShare(), "The original attempt should begin")
        let batch = try store.vault.stage(attempt)
        try expect(store.markPresenting(batch), "The original attempt should enter the presenting phase")
        try expect(store.finish(attempt.id, as: outcome), "The original attempt should record its terminal result")
        return attempt
    }

    private static func expectShareBlocked(_ session: ShareSession) throws {
        do {
            _ = try HostSessionActionRouting.nativeAction(shareURL(session), session: session)
            throw CheckFailure("The current \(session.phase) revision should block sharing")
        } catch NativeSessionActionError.shareUnavailable {
        }
    }

    private static func shareURL(_ session: ShareSession) -> URL {
        NativeActivityActionURL.make(sessionID: session.id, revision: session.revision, action: .share)
    }

    private static func expect(_ condition: Bool, _ message: String) throws {
        guard condition else { throw CheckFailure(message) }
    }

    private static func require<Value>(_ value: Value?, _ message: String) throws -> Value {
        guard let value else { throw CheckFailure(message) }
        return value
    }
}
