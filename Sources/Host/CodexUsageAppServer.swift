import Darwin
import Foundation

enum CodexUsageAppServer {
    private struct Payload: Decodable {
        let observedAt: Int64
        let requiresSignIn: Bool?
        let fiveHour: CodexUsageMeasurement.ReportedWindow?
        let weekly: CodexUsageMeasurement.ReportedWindow?

        private enum CodingKeys: String, CodingKey { case observedAt, requiresSignIn, fiveHour, weekly }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            observedAt = try fields.decode(Int64.self, forKey: .observedAt)
            requiresSignIn = try fields.decodeIfPresent(Bool.self, forKey: .requiresSignIn)
            fiveHour = try? fields.decode(CodexUsageMeasurement.ReportedWindow.self, forKey: .fiveHour)
            weekly = try? fields.decode(CodexUsageMeasurement.ReportedWindow.self, forKey: .weekly)
        }
    }

    enum ReadError: Error { case invalidResponse, timeout, requiresSignIn, noQuota }

    static var installedHelper: URL? { UsageUserScript.installed(named: "codex-usage") }

    static func read(using helper: URL) async throws -> CodexUsageMeasurement {
        do {
            let data = try await UsageUserScript.read(using: helper, maximumBytes: 4_096)
            return try decodeResponse(data)
        } catch UsageUserScript.ReadError.invalidResponse {
            throw ReadError.invalidResponse
        } catch UsageUserScript.ReadError.timeout {
            throw ReadError.timeout
        }
    }

    static func decodeResponse(_ data: Data, now: Date = .now) throws -> CodexUsageMeasurement {
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        let observedAt = Date(timeIntervalSince1970: Double(payload.observedAt))
        guard abs(observedAt.timeIntervalSince(now)) <= 60 else { throw ReadError.invalidResponse }
        if payload.requiresSignIn == true { throw ReadError.requiresSignIn }
        let measurement = CodexUsageMeasurement(observedAt: observedAt, fiveHour: payload.fiveHour, weekly: payload.weekly)
        guard measurement.hasWindows else { throw ReadError.noQuota }
        return measurement
    }
}

enum UsageUserScript {
    enum ReadError: Error { case invalidResponse, timeout }

    static func installed(named name: String) -> URL? {
        let manager = FileManager.default
        guard let directory = try? manager.url(for: .applicationScriptsDirectory, in: .userDomainMask,
            appropriateFor: nil, create: false) else { return nil }
        let url = directory.appendingPathComponent(name, isDirectory: false)
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isExecutableKey, .isSymbolicLinkKey]
        guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true,
              values.isExecutable == true, values.isSymbolicLink == false else { return nil }
        return url
    }

    static func read(using helper: URL, maximumBytes: Int, lifetimeMarker: Data? = nil) async throws -> Data {
        let task = try NSUserUnixTask(url: helper)
        let run = try OutputCapture(maximumBytes: maximumBytes, lifetimeMarker: lifetimeMarker)
        let nullDevice = URL(fileURLWithPath: "/dev/null")
        task.standardInput = try run.lifetime?.fileHandleForReading ?? FileHandle(forReadingFrom: nullDevice)
        task.standardError = try FileHandle(forWritingTo: nullDevice)
        task.standardOutput = run.pipe.fileHandleForWriting

        return try await withTaskCancellationHandler {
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

    }

    private final class OutputCapture: @unchecked Sendable {
        let pipe = Pipe()
        let lifetime: Pipe?
        private let maximumBytes: Int
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Data, Error>?
        private var finished = false

        init(maximumBytes: Int, lifetimeMarker: Data?) throws {
            self.maximumBytes = maximumBytes
            if let lifetimeMarker {
                let lifetime = Pipe()
                try lifetime.fileHandleForWriting.write(contentsOf: lifetimeMarker)
                self.lifetime = lifetime
            } else {
                lifetime = nil
            }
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
            try? lifetime?.fileHandleForWriting.close()
            try? pipe.fileHandleForWriting.close()
            defer { try? pipe.fileHandleForReading.close() }
            if let error {
                continuation.resume(throwing: error)
                return
            }
            let result = Result { () throws -> Data in
                guard let bytes = try pipe.fileHandleForReading.read(upToCount: maximumBytes + 1),
                      !bytes.isEmpty, bytes.count <= maximumBytes else { throw ReadError.invalidResponse }
                return bytes
            }
            continuation.resume(with: result)
        }
    }
}
