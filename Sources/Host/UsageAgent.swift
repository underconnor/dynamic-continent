import Darwin
import Foundation
import Security

enum UsageControl {
    enum Operation: String, Codable { case enable, disable }
    enum Status: String, Codable { case disabled, enabled, approval, failed }

    struct Request: Codable {
        let id: UUID
        let operation: Operation
        let issuedAt: Date
    }

    struct Response: Codable {
        let id: UUID
        let status: Status
    }

    static var directory: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: UsageAgent.groupIdentifier)
    }

    static let requestName = "usage-request.json"
    static let responseName = "usage-response.json"
}

@objc protocol UsageAgentProtocol {
    func serviceVersion(reply: @escaping @Sendable (Int) -> Void)
    func readQuota(for provider: String, reply: @escaping @Sendable (Data?) -> Void)
}

enum UsageAgent {
    enum ReadError: Error { case invalidResponse, timeout }

    enum Provider: String {
        case codex = "codex-usage"
        case claude = "claude-usage"
        case antigravity = "agy-usage"

        var signingIdentifier: String {
            #if USAGE_AGENT_QA || (USAGE_AGENT_SERVICE && !USAGE_AGENT_BUNDLED)
            let suffix = self == .codex ? "usage" : rawValue
            return "\(UsageAgent.hostIdentifier).\(suffix)"
            #else
            return "\(UsageAgent.setupIdentifier).\(rawValue)"
            #endif
        }

        var maximumBytes: Int { self == .antigravity ? 8_192 : 4_096 }

        var lifetimeMarker: Data { Data("dynamic-continent-usage-v1\n".utf8) }
    }

    static let hostIdentifier = "kr.flyjung.DynamicContinent"
    static let setupIdentifier = hostIdentifier + ".UsageSetup"
    static let groupIdentifier = "W5CNT3DMCU." + hostIdentifier + ".UsageControl"
    static let setupPath = "Contents/Library/LoginItems/Dynamic Continent Usage.app"
    #if USAGE_AGENT_QA || (USAGE_AGENT_SERVICE && !USAGE_AGENT_BUNDLED)
    static let signingIdentifier = hostIdentifier + ".UsageQueries"
    #else
    static let signingIdentifier = setupIdentifier + ".UsageQueries"
    #endif
    static let markerSuffix = "usage-agent"
    static let pinFile = "usage-agent-signature"
    static let protocolVersion = 1

    #if USAGE_AGENT_QA
    static var serviceName: String {
        ProcessInfo.processInfo.environment["DC_USAGE_QA_SERVICE"] ?? signingIdentifier
    }

    static var clientRequirement: String {
        let identifier = ProcessInfo.processInfo.environment["DC_USAGE_QA_CLIENT"] ?? hostIdentifier
        return "identifier \"\(identifier)\" and entitlement[\"com.apple.security.app-sandbox\"] exists"
    }
    #else
    static let serviceName = signingIdentifier
    static let clientRequirement = """
        anchor apple generic and certificate leaf[subject.OU] = "W5CNT3DMCU"
        and identifier "kr.flyjung.DynamicContinent" and entitlement["com.apple.security.app-sandbox"] exists
        """
    #endif

    static func signingRequirement(for identifier: String) -> String {
        "anchor apple generic and certificate leaf[subject.OU] = \"W5CNT3DMCU\" and identifier \"\(identifier)\""
    }

    static func isSigned(_ url: URL, as identifier: String) -> Bool {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(signingRequirement(for: identifier) as CFString, [], &requirement) == errSecSuccess,
              let requirement else { return false }
        return SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess
    }

    static var setupApp: URL { Bundle.main.bundleURL.appendingPathComponent(setupPath, isDirectory: true) }

    static var hasLegacyInstallation: Bool {
        installedItem(pinFile, executable: false) != nil || ["codex-usage", "claude-usage", "agy-usage"].contains {
            installedItem($0, executable: true) != nil
        }
    }

    static func installed(named name: String) -> URL? {
        #if USAGE_AGENT_QA || (USAGE_AGENT_SERVICE && !USAGE_AGENT_BUNDLED)
        guard installedItem(pinFile, executable: false) != nil else { return nil }
        return installedItem("\(name).\(markerSuffix)", executable: false)
        #else
        guard Provider(rawValue: name) != nil else { return nil }
        let url = setupApp.appendingPathComponent("Contents/MacOS/\(name)")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
        #endif
    }

    private static func installedItem(_ name: String, executable: Bool) -> URL? {
        let manager = FileManager.default
        guard let directory = try? manager.url(for: .applicationScriptsDirectory, in: .userDomainMask,
                                                appropriateFor: nil, create: false) else { return nil }
        let url = directory.appendingPathComponent(name, isDirectory: false)
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isExecutableKey, .isSymbolicLinkKey]
        guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true,
              values.isSymbolicLink == false, !executable || values.isExecutable == true else { return nil }
        return url
    }

    static func read(using helper: URL, maximumBytes: Int, lifetimeMarker: Data? = nil) async throws -> Data {
        #if USAGE_AGENT_QA
        if helper.pathExtension != markerSuffix {
            return try await UsageWorker.read(executable: helper, maximumBytes: maximumBytes, lifetimeMarker: lifetimeMarker)
        }
        #endif
        #if USAGE_AGENT_QA || (USAGE_AGENT_SERVICE && !USAGE_AGENT_BUNDLED)
        guard helper.pathExtension == markerSuffix,
              let provider = Provider(rawValue: helper.deletingPathExtension().lastPathComponent)
        else { throw ReadError.invalidResponse }
        let pinURL = helper.deletingLastPathComponent().appendingPathComponent(pinFile)
        guard let pin = try? String(contentsOf: pinURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
              pin.utf8.count == 40, pin.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        else { throw ReadError.invalidResponse }
        let rule = "identifier \"\(signingIdentifier)\" and cdhash H\"\(pin)\""
        #else
        guard let provider = Provider(rawValue: helper.lastPathComponent), installed(named: provider.rawValue) == helper
        else { throw ReadError.invalidResponse }
        let rule = signingRequirement(for: signingIdentifier)
        #endif
        return try await query(provider: provider, maximumBytes: maximumBytes, requirement: rule)
    }

    static func probe() async -> Bool {
        (try? await query(provider: nil, maximumBytes: 1, requirement: signingRequirement(for: signingIdentifier))) != nil
    }

    private static func query(provider: Provider?, maximumBytes: Int, requirement: String) async throws -> Data {
        let query = Query()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                query.start(provider: provider, maximumBytes: maximumBytes, requirement: requirement, continuation: continuation)
            }
        } onCancel: {
            query.finish(.failure(CancellationError()))
        }
    }

    private final class Query: @unchecked Sendable {
        private let connection = NSXPCConnection(machServiceName: serviceName)
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Data, Error>?
        private var finished = false

        func start(provider: Provider?, maximumBytes: Int, requirement: String, continuation: CheckedContinuation<Data, Error>) {
            let ready = lock.withLock {
                guard !finished else { return false }
                self.continuation = continuation
                return true
            }
            guard ready else { continuation.resume(throwing: CancellationError()); return }

            connection.remoteObjectInterface = NSXPCInterface(with: UsageAgentProtocol.self)
            connection.setCodeSigningRequirement(requirement)
            connection.invalidationHandler = { [weak self] in self?.finish(.failure(ReadError.invalidResponse)) }
            connection.interruptionHandler = { [weak self] in self?.finish(.failure(ReadError.invalidResponse)) }
            connection.resume()
            guard let proxy = connection.remoteObjectProxyWithErrorHandler({ [weak self] error in
                self?.finish(.failure(error))
            }) as? UsageAgentProtocol else {
                finish(.failure(ReadError.invalidResponse))
                return
            }
            // Confirm the signed peer with a reply before requesting any provider operation.
            proxy.serviceVersion { [weak self] version in
                guard version == protocolVersion else {
                    self?.finish(.failure(ReadError.invalidResponse))
                    return
                }
                if let provider { self?.read(provider: provider, maximumBytes: maximumBytes) }
                else { self?.finish(.success(Data([1]))) }
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + (provider == nil ? 3 : 12)) { [weak self] in
                self?.finish(.failure(ReadError.timeout))
            }
        }

        private func read(provider: Provider, maximumBytes: Int) {
            guard !lock.withLock({ finished }),
                  let proxy = connection.remoteObjectProxyWithErrorHandler({ [weak self] error in
                      self?.finish(.failure(error))
                  }) as? UsageAgentProtocol else { return }
            proxy.readQuota(for: provider.rawValue) { [weak self] data in
                guard let data, !data.isEmpty, data.count <= maximumBytes else {
                    self?.finish(.failure(ReadError.invalidResponse))
                    return
                }
                self?.finish(.success(data))
            }
        }

        func finish(_ result: Result<Data, Error>) {
            let continuation = lock.withLock { () -> CheckedContinuation<Data, Error>? in
                guard !finished else { return nil }
                finished = true
                defer { self.continuation = nil }
                return self.continuation
            }
            guard let continuation else { return }
            connection.invalidate()
            continuation.resume(with: result)
        }
    }
}

#if USAGE_AGENT_SERVICE || USAGE_AGENT_QA
enum UsageWorker {
    static func read(executable: URL, maximumBytes: Int, lifetimeMarker: Data?) async throws -> Data {
        let run = try OutputCapture(maximumBytes: maximumBytes, lifetimeMarker: lifetimeMarker)
        let process = Process()
        process.executableURL = executable
        process.standardOutput = run.pipe
        process.standardError = FileHandle.nullDevice
        if let lifetime = run.lifetime {
            process.standardInput = lifetime
        } else {
            process.standardInput = FileHandle.nullDevice
        }
        process.terminationHandler = { exited in
            let error: UsageAgent.ReadError? = exited.terminationStatus == 0 ? nil : .invalidResponse
            run.finish(error)
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard run.launch(process, completing: continuation) else { return }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 12) { [weak run] in
                    run?.finish(UsageAgent.ReadError.timeout)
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
            guard flags >= 0, fcntl(output, F_SETFL, flags | O_NONBLOCK) >= 0 else { throw UsageAgent.ReadError.invalidResponse }
        }

        func launch(_ process: Process, completing continuation: CheckedContinuation<Data, Error>) -> Bool {
            let launched = lock.withLock { () -> Result<Void, Error>? in
                guard !finished else { return nil }
                self.continuation = continuation
                return Result { try process.run() }
            }
            switch launched {
            case .success: return true
            case .failure(let error): finish(error)
            case nil: continuation.resume(throwing: CancellationError())
            }
            return false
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
                      !bytes.isEmpty, bytes.count <= maximumBytes else { throw UsageAgent.ReadError.invalidResponse }
                return bytes
            }
            continuation.resume(with: result)
        }
    }
}
#endif
