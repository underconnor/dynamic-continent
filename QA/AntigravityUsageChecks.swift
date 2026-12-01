import Darwin
import Foundation

@main
private enum AntigravityUsageChecks {
    static func main() async throws {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.count == 3, ["--fixture-child", "--fixture-descendant"].contains(arguments[0]) {
            try runFixtureCLI(started: arguments[1], completed: arguments[2], emitsResult: arguments[0] == "--fixture-child")
            return
        }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let fixture = #"""
        {
          "conversation_id":"fixture-private-id", "status":"SUCCESS", "response":"fixture-private-text",
          "num_turns":0, "usage":{"input_tokens":0,"output_tokens":0,"total_tokens":0},
          "command":{"name":"usage","data":{"description":"fixture-private-description","groups":[
            {"name":"Gemini Models","description":"fixture-private-extra","buckets":[
              {"id":"fixture-private-bucket","name":"Weekly Limit Remaining","window":"weekly",
               "remaining_fraction":0,"reset_time":"2027-01-16T12:00:00Z"},
              {"id":"unused","name":"Five Hour Limit Remaining","window":"five_hour",
               "remaining_fraction":0.375,"reset_time":"2027-01-15T09:15:00.125Z"}
            ]},
            {"name":"Gemini 4 Argon","buckets":[
              {"id":"unused","name":"Model-specific limit","window":"other",
               "remaining_fraction":1,"reset_time":"2027-01-16T12:00:00Z"}
            ]}
          ]}}
        }
        """#
        func result(_ raw: String, diagnostics: String = "", exitCode: Int32 = 0) -> AntigravityUsageResponse {
            AntigravityUsageResponse.fromCLI(stdout: Data(raw.utf8), stderr: Data(diagnostics.utf8), exitCode: exitCode, now: now)
        }
        let response = result(fixture)
        precondition(response.status == .available)
        let quota = try required(response.quota)
        precondition(quota.observedAt == now && quota.groups.map(\.name) == ["Gemini 모델", "Gemini 4 Argon"])
        precondition(quota.groups[0].windows.map(\.name) == ["주간", "5시간"])
        precondition(quota.groups[0].windows.map(\.remainingFraction) == [0, 0.375])
        precondition(quota.groups[1].windows[0].remainingFraction == 1)
        precondition(quota.groups[1].windows[0].name == "Model-specific limit")
        precondition(quota.groups[0].windows[1].resetsAt.timeIntervalSince1970.truncatingRemainder(dividingBy: 1) == 0.125)
        precondition(quota.isStale(at: quota.groups[0].windows[0].resetsAt))
        let serialized = try JSONEncoder().encode(response)
        precondition(!String(decoding: serialized, as: UTF8.self).contains("fixture-private"))
        let decoded = try JSONDecoder().decode(AntigravityUsageResponse.self, from: serialized)
        precondition(decoded == response)

        let signedOut = result("", diagnostics: "authentication required", exitCode: 1)
        precondition(signedOut == .statusOnly(.signedOut))
        precondition(result("{}") == .statusOnly(.unavailable))
        precondition(result(fixture, exitCode: 3) == .statusOnly(.unavailable))
        for changed in [
            fixture.replacingOccurrences(of: #""num_turns":0"#, with: #""num_turns":1"#),
            fixture.replacingOccurrences(of: #""input_tokens":0"#, with: #""input_tokens":24"#),
            fixture.replacingOccurrences(of: #""name":"usage"#, with: #""name":"other"#),
            fixture.replacingOccurrences(of: ":0.375", with: ":1.375"),
            fixture.replacingOccurrences(of: "2027-01-16T12:00:00Z", with: "invalid")
        ] {
            precondition(result(changed) == .statusOnly(.unavailable))
        }
        let noQuota = #"{"status":"SUCCESS","num_turns":0,"usage":{"total_tokens":0},"command":{"name":"usage","data":{"groups":[]}}}"#
        precondition(result(noQuota) == .statusOnly(.noQuota))
        let laterReportedReset = fixture.replacingOccurrences(of: "2027-01-15T09:15:00.125Z", with: "2027-01-15T15:15:00.125Z")
        let laterDate = try required(result(laterReportedReset).quota?.groups[0].windows[1].resetsAt)
        precondition(laterDate == ISO8601DateFormatter().date(from: "2027-01-15T15:15:00Z")?.addingTimeInterval(0.125))
        precondition(laterDate.timeIntervalSince(now) > 5 * 3_600)
        print("Antigravity quota schema, rejection paths, and redaction passed")

        try await checkCancellation(managedHelper: nil)
        var livePaths = arguments
        if arguments.count >= 2, arguments[0] == "--fixture-helper" {
            try await checkHeadlessUsage(helper: arguments[1], expectedReport: noQuota)
            try await checkCancellation(managedHelper: arguments[1])
            livePaths.removeFirst(2)
        }

        if let livePath = livePaths.first {
            let helper = URL(fileURLWithPath: livePath)
            let bytes = try await UsageAgent.read(using: helper, maximumBytes: 8_192,
                                                      lifetimeMarker: AntigravityUsageResponse.managedLifetimeMarker)
            let live = try JSONDecoder().decode(AntigravityUsageResponse.self, from: bytes)
            let groups = live.quota?.groups.count ?? 0
            let windows = live.quota?.groups.reduce(0) { $0 + $1.windows.count } ?? 0
            print("Live user script: \(live.status.rawValue), \(groups) groups, \(windows) windows")
            precondition(live.status == .available && groups > 0 && windows > 0)
        }
    }

    private static func checkHeadlessUsage(helper: String, expectedReport: String) async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("dc-agy-headless-\(UUID().uuidString)", isDirectory: true)
        let settingsDirectory = directory.appendingPathComponent(".gemini/antigravity-cli")
        try FileManager.default.createDirectory(at: settingsDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let settings = settingsDirectory.appendingPathComponent("settings.json")
        let invoked = directory.appendingPathComponent("invoked")
        let output = directory.appendingPathComponent("output")
        let fixture = directory.appendingPathComponent("fixture-cli")
        try makeScript(at: fixture, contents: """
        : > \(command([invoked.path]))
        test "$#" -eq 10 && test "$1" = '-p' && test "$2" = '/usage' &&
        test "$3" = '--output-format' && test "$4" = 'json' &&
        test "$5" = '--mode' && test "$6" = 'plan' &&
        test "$7" = '--print-timeout' && test "$8" = '8s' &&
        test "$9" = '--log-file' && test "${10##*/}" = 'cli.log' &&
        test "${10%/*}" -ef . || exit 9
        exec /bin/cat \(command([output.path]))
        """)
        let script = directory.appendingPathComponent("run-helper")
        try makeScript(at: script, contents: "HOME=\(command([directory.path])) exec \(command([helper, fixture.path]))")
        func status() async throws -> AntigravityUsageResponse.Status {
            let bytes = try await UsageAgent.read(using: script, maximumBytes: 8_192)
            return try JSONDecoder().decode(AntigravityUsageResponse.self, from: bytes).status
        }

        try Data(expectedReport.utf8).write(to: output)
        let supported = try await status()
        guard supported == .noQuota, FileManager.default.fileExists(atPath: invoked.path) else {
            throw CheckError.documentedInvocationRejected
        }
        print("PASS Antigravity usage invokes only documented headless flags")

        try FileManager.default.removeItem(at: invoked)
        let disabled = Data(#"{"disableSlashCommands":true}"#.utf8)
        try disabled.write(to: settings)
        let disabledStatus = try await status()
        guard disabledStatus == .unavailable, !FileManager.default.fileExists(atPath: invoked.path),
              try Data(contentsOf: settings) == disabled else { throw CheckError.disabledCommandsInvoked }
        print("PASS Antigravity usage respects disabled slash commands without launching the CLI")

        try Data(#"{"disableSlashCommands":false}"#.utf8).write(to: settings)
        try Data(#"{"response":"fixture message","num_turns":1}"#.utf8).write(to: output)
        let unexpected = try await status()
        guard unexpected == .unavailable, FileManager.default.fileExists(atPath: invoked.path) else {
            throw CheckError.unexpectedReportAccepted
        }
        print("PASS Antigravity usage reports unexpected headless output as unavailable")
    }

    private static func checkCancellation(managedHelper: String?) async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("dc-agy-cancel-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let started = directory.appendingPathComponent("started")
        let completed = directory.appendingPathComponent("completed")
        let descendantStarted = directory.appendingPathComponent("descendant-started")
        let descendantCompleted = directory.appendingPathComponent("descendant-completed")
        let fixture = directory.appendingPathComponent("fixture-cli")
        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).path
        let childCommand = command([executable, "--fixture-child", started.path, completed.path])
        let script: URL
        if let managedHelper {
            let descendantCommand = command([executable, "--fixture-descendant", descendantStarted.path, descendantCompleted.path])
            try makeScript(at: fixture, contents: "\(descendantCommand) &\nexec \(childCommand)")
            script = directory.appendingPathComponent("run-helper")
            try makeScript(at: script, contents: "HOME=\(command([directory.path])) exec \(command([managedHelper, fixture.path]))")
        } else {
            try makeScript(at: fixture, contents: "exec \(childCommand)")
            script = fixture
        }
        let query = Task {
            try await UsageAgent.read(using: script, maximumBytes: 8_192,
                                          lifetimeMarker: AntigravityUsageResponse.managedLifetimeMarker)
        }
        try await waitForFile(started)
        let (pid, group) = try fixtureProcess(at: started)
        if managedHelper != nil {
            try await waitForFile(descendantStarted)
            let (_, descendantGroup) = try fixtureProcess(at: descendantStarted)
            precondition(pid == group && group == descendantGroup && group != getpgrp())
        }
        let start = ContinuousClock.now
        query.cancel()
        do {
            _ = try await query.value
            throw CheckError.notCancelled
        } catch is CancellationError {
            precondition(start.duration(to: .now) < .milliseconds(500))
        }
        if managedHelper != nil {
            for _ in 0..<50 where kill(pid, 0) == 0 { try await Task.sleep(for: .milliseconds(10)) }
            precondition(kill(pid, 0) == -1 && errno == ESRCH)
            precondition(!FileManager.default.fileExists(atPath: completed.path))
            let (descendantPID, _) = try fixtureProcess(at: descendantStarted)
            for _ in 0..<50 where kill(descendantPID, 0) == 0 { try await Task.sleep(for: .milliseconds(10)) }
            guard kill(descendantPID, 0) == -1 && errno == ESRCH else { throw CheckError.descendantSurvived }
            precondition(!FileManager.default.fileExists(atPath: descendantCompleted.path))
            print("Managed helper terminated its isolated CLI group without late completion")
            let unmanaged = try await UsageAgent.read(using: script, maximumBytes: 8_192)
            let response = try JSONDecoder().decode(AntigravityUsageResponse.self, from: unmanaged)
            precondition(response.status == .noQuota && FileManager.default.fileExists(atPath: completed.path))
            print("The same helper completed a standalone invocation without a lifetime marker")
        } else {
            try await waitForFile(completed)
            print("Legacy helper can still finish after cancellation; the host discarded its result")
        }
    }

    private static func waitForFile(_ url: URL) async throws {
        for _ in 0..<200 {
            if FileManager.default.fileExists(atPath: url.path) { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw CheckError.missing
    }

    private static func command(_ arguments: [String]) -> String {
        arguments.map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }.joined(separator: " ")
    }

    private static func makeScript(at url: URL, contents: String) throws {
        try Data("#!/bin/sh\n\(contents)\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }

    private static func fixtureProcess(at path: URL) throws -> (pid_t, pid_t) {
        let ids = try String(contentsOf: path, encoding: .utf8).split(separator: " ").compactMap { pid_t($0) }
        guard ids.count == 2 else { throw CheckError.missing }
        return (ids[0], ids[1])
    }

    private static func runFixtureCLI(started: String, completed: String, emitsResult: Bool) throws {
        if !emitsResult { signal(SIGTERM, SIG_IGN) }
        try Data("\(getpid()) \(getpgrp())".utf8).write(to: URL(fileURLWithPath: started), options: .atomic)
        Thread.sleep(forTimeInterval: 0.8)
        try Data().write(to: URL(fileURLWithPath: completed))
        if emitsResult {
            print(#"{"status":"SUCCESS","num_turns":0,"usage":{"total_tokens":0},"command":{"name":"usage","data":{"groups":[]}}}"#)
        }
    }

    private enum CheckError: Error {
        case missing, notCancelled, descendantSurvived
        case documentedInvocationRejected, disabledCommandsInvoked, unexpectedReportAccepted
    }

    private static func required<T>(_ value: T?) throws -> T {
        guard let value else { throw CheckError.missing }
        return value
    }
}
