import Foundation
import Synchronization

@main
enum UsageAgentChecks {
    static func main() async throws {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments == ["transport"] {
            try checkInstalledEndpoint()
            return
        }
        guard arguments.count == 2 else { fatalError("Expected a pinned signature and a test case") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let pin = arguments[1] == "bad-pin" ? String(repeating: "0", count: 40) : arguments[0]
        try pin.write(to: directory.appendingPathComponent(UsageAgent.pinFile), atomically: true, encoding: .utf8)
        func helper(_ provider: UsageAgent.Provider) -> URL {
            directory.appendingPathComponent("\(provider.rawValue).\(UsageAgent.markerSuffix)")
        }
        switch arguments[1] {
        case "query":
            let data = try await UsageAgent.read(using: helper(.codex), maximumBytes: 4_096)
            precondition(String(decoding: data, as: UTF8.self) == "{\"quota\":42}\n")
            print("PASS sandboxed host gets bounded quota from the pinned per-user XPC agent")
        case "cancel":
            let url = helper(.antigravity)
            let query = Task { try await UsageAgent.read(using: url, maximumBytes: 8_192) }
            try await Task.sleep(for: .milliseconds(500))
            query.cancel()
            do {
                _ = try await query.value
                fatalError("Cancelled request produced a value")
            } catch is CancellationError {
                print("PASS host cancellation invalidates the XPC connection")
            }
        case "bad-client", "bad-pin", "bad-worker":
            do {
                _ = try await UsageAgent.read(using: helper(.codex), maximumBytes: 4_096)
                fatalError("Untrusted peer received quota")
            } catch {
                print("PASS XPC rejects \(arguments[1])")
            }
        default:
            fatalError("Unexpected check")
        }
    }

    private static func checkInstalledEndpoint() throws {
        let directory = try FileManager.default.url(for: .applicationScriptsDirectory, in: .userDomainMask,
                                                    appropriateFor: nil, create: false)
        let signature = try String(contentsOf: directory.appendingPathComponent(UsageAgent.pinFile), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        precondition(signature.utf8.count == 40 && signature.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) })
        let connection = NSXPCConnection(machServiceName: UsageAgent.serviceName)
        defer { connection.invalidate() }
        connection.remoteObjectInterface = NSXPCInterface(with: UsageAgentProtocol.self)
        connection.setCodeSigningRequirement("identifier \"\(UsageAgent.signingIdentifier)\" and cdhash H\"\(signature)\"")
        let replyStatus = Mutex<Int?>(nil)
        let received = DispatchSemaphore(value: 0)
        let failure: @Sendable (Error) -> Void = { _ in
            replyStatus.withLock { if $0 == nil { $0 = 1 } }
            received.signal()
        }
        connection.resume()
        let proxy = connection.remoteObjectProxyWithErrorHandler(failure) as! UsageAgentProtocol
        proxy.serviceVersion { version in
            guard version == UsageAgent.protocolVersion else {
                replyStatus.withLock { if $0 == nil { $0 = 2 } }
                received.signal()
                return
            }
            received.signal()
        }
        precondition(received.wait(timeout: .now() + 6) == .success, "Installed service did not reply")
        precondition(replyStatus.withLock { $0 } == nil, "Installed service did not authenticate")
        proxy.readQuota(for: "invalid-fixture-provider") { quota in
            replyStatus.withLock { if $0 == nil { $0 = quota == nil ? 0 : 3 } }
            received.signal()
        }
        precondition(received.wait(timeout: .now() + 6) == .success, "Installed service did not reply")
        precondition(replyStatus.withLock { $0 } == 0, "Installed service did not reject the invalid provider")
        print("PASS production team-signed sandbox client reached the pinned installed endpoint; invalid provider was rejected")
    }

}
