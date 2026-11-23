import Foundation
import IslandCore

@MainActor
enum HostSessionActionRouting {
    static func externalOpen(_ url: URL, session: ShareSession?) -> SessionLink? {
        guard let session, let link = SessionLink(url), link.action == .open, link.matches(session) else {
            return nil
        }
        return link
    }

    static func nativeAction(_ url: URL, session: ShareSession?) throws -> SessionLink {
        guard let link = SessionLink(url), link.action != .open else {
            throw NativeSessionActionError.invalidRequest
        }
        try requireCurrent(link, session: session)
        return link
    }

    static func requireCurrent(_ link: SessionLink, session: ShareSession?) throws {
        guard let session, link.matches(session) else { throw NativeSessionActionError.staleRequest }
        guard link.action == .share else { return }

        let phase = ShareSessionActivityPhase(phaseName: session.phase.rawValue)
        let isStale = NativeActivityBridge.isStale(sessionID: session.id, revision: session.revision)
        guard phase.shareAction(fileCount: session.activityFileCount, isStale: isStale,
                                hasAttempt: session.attempt != nil) != nil else {
            throw NativeSessionActionError.shareUnavailable
        }
    }
}
