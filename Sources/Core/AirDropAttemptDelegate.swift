import AppKit

/// AppKit may call this delegate with a different service object and transformed share items.
/// Installing a separate delegate on each request binds its callbacks to the attempt.
@MainActor
public final class AirDropAttemptDelegate: NSObject, NSSharingServiceDelegate {
    private let attemptID: UUID
    private weak var sourceWindow: NSWindow?
    private let willShare: (UUID) -> Void
    private let finish: (UUID, ShareOutcome) -> Bool
    private var terminalOutcome: ShareOutcome?
    private var terminalCommitted = false

    public init(
        attemptID: UUID,
        sourceWindow: NSWindow?,
        willShare: @escaping (UUID) -> Void,
        finish: @escaping (UUID, ShareOutcome) -> Bool
    ) {
        self.attemptID = attemptID
        self.sourceWindow = sourceWindow
        self.willShare = willShare
        self.finish = finish
    }

    public func sharingService(_ service: NSSharingService, willShareItems items: [Any]) {
        guard terminalOutcome == nil else { return }
        willShare(attemptID)
    }

    public func sharingService(_ service: NSSharingService, didShareItems items: [Any]) {
        // On macOS 27.2 the recipient panel can report didShareItems after Cancel.
        conclude(.serviceEnded)
    }

    public func sharingService(_ service: NSSharingService, didFailToShareItems items: [Any], error: any Error) {
        let error = error as NSError
        let cancelled = (error.domain == NSCocoaErrorDomain && error.code == NSUserCancelledError)
            || (error.domain == NSOSStatusErrorDomain && error.code == Int(userCanceledErr))
        conclude(cancelled ? .cancelled : .failed)
    }

    public func sharingService(
        _ service: NSSharingService,
        sourceWindowForShareItems items: [Any],
        sharingContentScope: UnsafeMutablePointer<NSSharingService.SharingContentScope>
    ) -> NSWindow? {
        sourceWindow
    }

    public func timedOut() {
        if let terminalOutcome {
            conclude(terminalOutcome)
        } else {
            // Keep this delegate alive to accept a possible late terminal callback.
            _ = finish(attemptID, .unknown)
        }
    }

    private func conclude(_ outcome: ShareOutcome) {
        guard !terminalCommitted else { return }
        let result = terminalOutcome ?? outcome
        terminalOutcome = result
        terminalCommitted = finish(attemptID, result)
    }
}
