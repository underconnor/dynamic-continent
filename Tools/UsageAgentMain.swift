import Darwin
import Foundation
import Security

@main
private enum UsageAgentMain {
    static func main() {
        let listener = NSXPCListener(machServiceName: UsageAgent.serviceName)
        let delegate = UsageListener()
        listener.delegate = delegate
        listener.setConnectionCodeSigningRequirement(UsageAgent.clientRequirement)
        listener.resume()
        withExtendedLifetime(delegate) { dispatchMain() }
    }
}

private final class UsageListener: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard connection.effectiveUserIdentifier == geteuid() else { return false }
        let request = UsageRequest()
        connection.exportedInterface = NSXPCInterface(with: UsageAgentProtocol.self)
        connection.exportedObject = request
        connection.invalidationHandler = { [weak request] in request?.cancel() }
        connection.interruptionHandler = { [weak request] in request?.cancel() }
        connection.resume()
        return true
    }
}

private final class UsageRequest: NSObject, UsageAgentProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var active: Task<Void, Never>?
    private var closed = false

    func serviceVersion(reply: @escaping @Sendable (Int) -> Void) {
        reply(UsageAgent.protocolVersion)
    }

    func readQuota(for name: String, reply: @escaping @Sendable (Data?) -> Void) {
        guard let provider = UsageAgent.Provider(rawValue: name) else { reply(nil); return }
        #if USAGE_AGENT_BUNDLED
        var executableLength = UInt32(MAXPATHLEN)
        var executableBytes = [UInt8](repeating: 0, count: Int(executableLength))
        let result = executableBytes.withUnsafeMutableBytes { buffer in
            _NSGetExecutablePath(buffer.baseAddress?.assumingMemoryBound(to: CChar.self), &executableLength)
        }
        guard result == 0 else { reply(nil); return }
        let executablePath = String(decoding: executableBytes.prefix { $0 != 0 }, as: UTF8.self)
        #else
        let executablePath = CommandLine.arguments[0]
        #endif
        let executable = URL(fileURLWithPath: executablePath).deletingLastPathComponent()
            .appendingPathComponent(provider.rawValue, isDirectory: false)
        guard Self.validWorker(at: executable, for: provider) else { reply(nil); return }
        let accepted = lock.withLock {
            guard !closed, active == nil else { return false }
            active = Task {
                let report = try? await UsageWorker.read(executable: executable, maximumBytes: provider.maximumBytes,
                                                         lifetimeMarker: provider.lifetimeMarker)
                if !Task.isCancelled { reply(report) }
            }
            return true
        }
        if !accepted { reply(nil) }
    }

    private static func validWorker(at url: URL, for provider: UsageAgent.Provider) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink == false else { return false }
        #if USAGE_AGENT_BUNDLED
        return UsageAgent.isSigned(url, as: provider.signingIdentifier)
        #else
        guard let pin = UsageWorkerPins.hashes[provider.rawValue] else { return false }
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let rule = "identifier \"\(provider.signingIdentifier)\" and cdhash H\"\(pin)\""
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement
        else { return false }
        return SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess
        #endif
    }

    func cancel() {
        lock.withLock {
            closed = true
            active?.cancel()
            active = nil
        }
    }
}
