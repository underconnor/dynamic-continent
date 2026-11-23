import Foundation
import IslandCore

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
        if link.action == .share, session.phase != .ready || session.attempt != nil {
            throw NativeSessionActionError.shareUnavailable
        }
    }
}
