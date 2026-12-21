import AppKit
import Foundation
import ServiceManagement

@objc protocol FixtureUsageProtocol {
    func build(reply: @escaping (Int) -> Void)
}

private final class FixtureUsage: NSObject, NSXPCListenerDelegate, FixtureUsageProtocol {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: FixtureUsageProtocol.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }
    func build(reply: @escaping (Int) -> Void) { reply(fixtureUsageBuild) }
}

@MainActor
private final class FixtureHost: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        precondition(Bundle.main.bundleIdentifier == UpdateControl.hostIdentifier)
        let build = Int(Bundle.main.infoDictionary!["CFBundleVersion"] as! String)!
        let directory = UpdateControl.directory!
        func write(_ name: String, _ value: String) {
            try! Data(value.utf8).write(to: directory.appendingPathComponent(name), options: .atomic)
        }
        if CommandLine.arguments.contains("--fixture-login-on") || CommandLine.arguments.contains("--fixture-login-off") {
            let service = SMAppService.mainApp
            do {
                if CommandLine.arguments.contains("--fixture-login-on") { try service.register() }
                else { try service.unregister() }
                write("fixture-main-login", String(service.status.rawValue))
            } catch {
                write("fixture-main-login", "error: \(error)")
            }
            NSApp.terminate(nil)
            return
        }
        let defaults = UserDefaults.standard
        if build == 25 {
            defaults.set("kept", forKey: "fixture-persistence")
            defaults.synchronize()
        }
        write("fixture-started", "\(build) \(ProcessInfo.processInfo.processIdentifier) \(defaults.string(forKey: "fixture-persistence") ?? "-")")
        if build > 25, FileManager.default.fileExists(atPath: directory.appendingPathComponent("fixture-test-login").path) {
            write("fixture-main-login", String(SMAppService.mainApp.status.rawValue))
        }
        probeUsage()
        // The suite can ask the host to quit as a user does, instead of by signal.
        let quit = directory.appendingPathComponent("fixture-quit")
        Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in
            if FileManager.default.fileExists(atPath: quit.path) { MainActor.assumeIsolated { NSApp.terminate(nil) } }
        }
        let cancelling = CommandLine.arguments.contains("--fixture-cancel")
        // A second update in the same login session: the host the helper relaunched starts it
        // itself, as a user would from the relaunched app.
        let chained = (try? String(contentsOf: directory.appendingPathComponent("fixture-chain"), encoding: .utf8)) == String(build)
        guard chained || (build == 25 && (cancelling || CommandLine.arguments.contains("--fixture-click"))) else { return }
        if let failure = UpdateControl.locationFailure(Bundle.main.bundleURL) {
            write("fixture-refusal", failure.rawValue)
            return
        }
        Task {
            do {
                if chained {
                    // The app refuses while the previous helper holds the lock (busy); a user clicks
                    // after that helper has finished and exited.
                    for _ in 0..<600 where UpdateControl.helperHoldsLock(in: directory) {
                        try await Task.sleep(for: .milliseconds(100))
                    }
                    try await Task.sleep(for: .seconds(2))
                }
                let signedEnvelope = try Data(contentsOf: directory.appendingPathComponent(
                    chained ? "fixture-envelope-\(build).json" : "fixture-envelope.json"))
                let language = try? String(contentsOf: directory.appendingPathComponent("fixture-language"), encoding: .utf8)
                let request = UpdateControl.Request(id: UUID(), time: .now, envelope: signedEnvelope, language: language)
                let consent = UpdateControl.Consent(directory: directory, requestID: request.id)
                try consent.grant()
                if cancelling { precondition(consent.cancel()) }
                write("fixture-request-id", request.id.uuidString)
                try JSONEncoder().encode(request).write(to: directory.appendingPathComponent(UpdateControl.requestFilename), options: .atomic)
                // The app's own launch configuration for its updater.
                _ = try await NSWorkspace.shared.openApplication(
                    at: Bundle.main.bundleURL.appendingPathComponent(UpdateControl.helperPath),
                    configuration: AppDistribution.updaterLaunchConfiguration()
                )
            } catch {
                write("fixture-error", String(describing: error))
            }
        }
    }

    private func probeUsage() {
        guard FileManager.default.fileExists(atPath: UpdateControl.directory!.appendingPathComponent("fixture-test-usage").path) else {
            return
        }
        let connection = NSXPCConnection(machServiceName: fixtureService)
        connection.remoteObjectInterface = NSXPCInterface(with: FixtureUsageProtocol.self)
        connection.resume()
        let result = UpdateControl.directory!.appendingPathComponent("fixture-usage-build")
        let client = connection.remoteObjectProxyWithErrorHandler { _ in connection.invalidate() } as? FixtureUsageProtocol
        client?.build { build in
            try? Data(String(build).utf8).write(to: result, options: .atomic)
            connection.invalidate()
        }
    }
}

@main
private enum FixtureEntry {
    @MainActor static func main() throws {
        let id = Bundle.main.bundleIdentifier
        if CommandLine.arguments[0].hasSuffix("/usage-agent") {
            let listener = NSXPCListener(machServiceName: fixtureService)
            let delegate = FixtureUsage()
            listener.delegate = delegate
            listener.resume()
            withExtendedLifetime(delegate) { dispatchMain() }
        }
        if id == UpdateControl.hostIdentifier + ".UsageSetup" {
            let service = SMAppService.agent(plistName: fixtureService + ".plist")
            if CommandLine.arguments.contains("--fixture-unregister") {
                try service.unregister()
            } else if service.status == .notRegistered || service.status == .notFound {
                try service.register()
            }
            let status = UpdateControl.directory!.appendingPathComponent("fixture-usage-registration")
            try Data(String(service.status.rawValue).utf8).write(to: status, options: .atomic)
            return
        }

        let app = NSApplication.shared
        let host = FixtureHost()
        app.delegate = host
        withExtendedLifetime(host) { app.run() }
    }
}

private let fixtureService = UpdateControl.hostIdentifier + ".UsageSetup.UsageQueries"
