import AppKit
import IslandCore

@MainActor
final class SystemAirDrop {
    private struct Request {
        let service: NSSharingService
        let delegate: AirDropAttemptDelegate
        let timeout: Task<Void, Never>
    }

    private var requests: [UUID: Request] = [:]
    var willShare: ((UUID) -> Void)?
    var finish: ((UUID, ShareOutcome) -> Bool)?

    func service(for batch: StagedBatch) -> NSSharingService? {
        guard let service = NSSharingService(named: .sendViaAirDrop),
              !requests.values.contains(where: { $0.service === service }),
              service.canPerform(withItems: batch.urls) else { return nil }
        return service
    }

    func present(_ service: NSSharingService, batch: StagedBatch, sourceWindow: NSWindow?) {
        let delegate = AirDropAttemptDelegate(
            attemptID: batch.attemptID,
            sourceWindow: sourceWindow,
            willShare: { [weak self] id in self?.willShare?(id) },
            finish: { [weak self] id, outcome in self?.conclude(id, outcome: outcome) ?? false }
        )
        let timeout = Task { [weak delegate] in
            do {
                try await Task.sleep(for: .seconds(600))
            } catch { return }
            delegate?.timedOut()
        }
        requests[batch.attemptID] = Request(service: service, delegate: delegate, timeout: timeout)
        service.delegate = delegate
        service.perform(withItems: batch.urls)
    }

    private func conclude(_ id: UUID, outcome: ShareOutcome) -> Bool {
        guard finish?(id, outcome) == true else { return false }
        if outcome != .unknown, let request = requests.removeValue(forKey: id) {
            request.timeout.cancel()
            request.service.delegate = nil
        }
        return true
    }
}
