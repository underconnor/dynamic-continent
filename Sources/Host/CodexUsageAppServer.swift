import Darwin
import Foundation

enum CodexUsageAppServer {
    private struct Payload: Decodable {
        let observedAt: Int64
        let requiresSignIn: Bool?
        let fiveHour: CodexUsageMeasurement.ReportedWindow?
        let weekly: CodexUsageMeasurement.ReportedWindow?
    }

    enum ReadError: Error { case invalidResponse, timeout, requiresSignIn }

    static var installedHelper: URL? {
        let manager = FileManager.default
        guard let directory = try? manager.url(for: .applicationScriptsDirectory, in: .userDomainMask,
            appropriateFor: nil, create: false) else { return nil }
        let url = directory.appendingPathComponent("codex-usage", isDirectory: false)
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isExecutableKey, .isSymbolicLinkKey]
        guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true,
              values.isExecutable == true, values.isSymbolicLink == false else { return nil }
        return url
    }

    static func read(using helper: URL) async throws -> CodexUsageMeasurement {
        let task = try NSUserUnixTask(url: helper)
        let run = try OutputCapture()
        let nullDevice = URL(fileURLWithPath: "/dev/null")
        task.standardInput = try FileHandle(forReadingFrom: nullDevice)
        task.standardError = try FileHandle(forWritingTo: nullDevice)
        task.standardOutput = run.pipe.fileHandleForWriting

        let data: Data = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard run.start(continuation) else { return }
                task.execute(withArguments: []) { error in
                    run.finish(error)
                }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 12) { [weak run] in
                    run?.finish(ReadError.timeout)
                }
            }
        } onCancel: {
            run.finish(CancellationError())
        }

        return try decodeResponse(data)
    }

    static func decodeResponse(_ data: Data, now: Date = .now) throws -> CodexUsageMeasurement {
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        let observedAt = Date(timeIntervalSince1970: Double(payload.observedAt))
        guard abs(observedAt.timeIntervalSince(now)) <= 60 else { throw ReadError.invalidResponse }
        if payload.requiresSignIn == true { throw ReadError.requiresSignIn }
        return CodexUsageMeasurement(observedAt: observedAt, fiveHour: payload.fiveHour, weekly: payload.weekly)
    }

    private final class OutputCapture: @unchecked Sendable {
        let pipe = Pipe()
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Data, Error>?
        private var finished = false

        init() throws {
            let output = pipe.fileHandleForReading.fileDescriptor
            let flags = fcntl(output, F_GETFL)
            guard flags >= 0, fcntl(output, F_SETFL, flags | O_NONBLOCK) >= 0 else { throw ReadError.invalidResponse }
        }

        func start(_ continuation: CheckedContinuation<Data, Error>) -> Bool {
            let started = lock.withLock {
                guard !finished else { return false }
                self.continuation = continuation
                return true
            }
            if !started { continuation.resume(throwing: CancellationError()) }
            return started
        }

        func finish(_ error: (any Error)?) {
            let continuation = lock.withLock { () -> CheckedContinuation<Data, Error>? in
                guard !finished else { return nil }
                finished = true
                defer { self.continuation = nil }
                return self.continuation
            }
            guard let continuation else { return }
            try? pipe.fileHandleForWriting.close()
            defer { try? pipe.fileHandleForReading.close() }
            if let error {
                continuation.resume(throwing: error)
                return
            }
            let result = Result { () throws -> Data in
                guard let bytes = try pipe.fileHandleForReading.read(upToCount: 4_097),
                      !bytes.isEmpty, bytes.count <= 4_096 else { throw ReadError.invalidResponse }
                return bytes
            }
            continuation.resume(with: result)
        }
    }
}
