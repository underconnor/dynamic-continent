import Foundation

enum NativeSessionActionError: LocalizedError {
    case invalidRequest
    case hostUnavailable
    case staleRequest
    case shareUnavailable
    case operationFailed

    var errorDescription: String? {
        switch self {
        case .invalidRequest: NSLocalizedString("공유 세션 요청을 읽을 수 없습니다.", comment: "")
        case .hostUnavailable: NSLocalizedString("공유 세션을 아직 열 수 없습니다. 잠시 후 다시 시도해 주세요.", comment: "")
        case .staleRequest: NSLocalizedString("공유 세션이 변경되었습니다. 현재 목록을 확인해 주세요.", comment: "")
        case .shareUnavailable: NSLocalizedString("지금은 이 세션에서 AirDrop을 시작할 수 없습니다.", comment: "")
        case .operationFailed: NSLocalizedString("공유 세션을 저장할 수 없습니다.", comment: "")
        }
    }
}

@MainActor
final class NativeSessionActionDispatcher {
    static let shared = NativeSessionActionDispatcher()

    private let startupTimeout: Duration
    private var handler: (@MainActor (URL) throws -> Void)?
    private var startupWaiters: [UUID: CheckedContinuation<Void, any Error>] = [:]

    init(startupTimeout: Duration = .seconds(8)) {
        self.startupTimeout = startupTimeout
    }

    func register(_ handler: @escaping @MainActor (URL) throws -> Void) {
        self.handler = handler
        let ready = startupWaiters.values
        startupWaiters.removeAll()
        for waiter in ready {
            waiter.resume()
        }
    }

    func dispatch(sessionID: String, revision: Int, action: NativeActivityActionURL.Action) async throws {
        guard let id = UUID(uuidString: sessionID), revision >= 0, action != .open else {
            throw NativeSessionActionError.invalidRequest
        }
        try await waitForHost()
        try Task.checkCancellation()
        guard let handler else { throw NativeSessionActionError.hostUnavailable }
        try handler(NativeActivityActionURL.make(sessionID: id, revision: revision, action: action))
    }

    private func waitForHost() async throws {
        guard handler == nil else { return }
        let id = UUID()
        let timeout = Task {
            try await Task.sleep(for: startupTimeout)
            startupWaiters.removeValue(forKey: id)?.resume(throwing: NativeSessionActionError.hostUnavailable)
        }
        defer { timeout.cancel() }

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, any Error>) in
                if Task.isCancelled {
                    waiter.resume(throwing: CancellationError())
                } else if handler != nil {
                    waiter.resume()
                } else {
                    startupWaiters[id] = waiter
                }
            }
        } onCancel: {
            Task { @MainActor in
                self.startupWaiters.removeValue(forKey: id)?.resume(throwing: CancellationError())
            }
        }
    }
}
