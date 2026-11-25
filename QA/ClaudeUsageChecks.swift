import Darwin
import Foundation

@main
private enum ClaudeUsageChecks {
    static func main() async throws {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.first == "--fixture-cli" {
            try runFixture(started: arguments[1], mode: arguments[2])
            return
        }
        checkPanels()
        try await checkHelper(arguments[0])
    }

    private static func checkPanels() {
        let now = ISO8601DateFormatter().date(from: "2026-12-31T23:50:00Z")!
        let before = [
            "Settings  Status   Config   Usage   Stats", "",
            "Current session", "6% 6% used", "Resets 12:30am (UTC)", "",
            "Current week (all models)", "22% 22% used", "Resets Jan 2 at 5pm (UTC)", "",
            "Current week (Sonnet only)", "100% 100% used", "", "Esc to cancel"
        ]
        // Replace the old session percentage with the terminal's redraw sequence.
        let transcript = before.joined(separator: "\r\n") + "\u{1b}[10A\u{1b}[G\u{1b}[2K17% 17% used"
        let response = ClaudeUsagePanel.read(ClaudeUsageTerminal(transcript).textLines, now: now, refreshConfirmed: true)
        precondition(response?.status == .available)
        let quota = response!.quota!
        precondition(!quota.isPartial && quota.windows.map(\.remainingFraction) == [0.83, 0.78, 0])
        precondition(quota.windowsByRemainingQuota.prefix(2).map(\.remainingFraction) == [0, 0.78])
        let date = ISO8601DateFormatter()
        precondition(quota.windows[0].resetsAt == date.date(from: "2027-01-01T00:30:00Z"))
        precondition(quota.windows[1].resetsAt == date.date(from: "2027-01-02T17:00:00Z"))
        precondition(quota.windows[2].resetsAt == nil && !quota.isStale(at: now) && quota.isStale(at: now.addingTimeInterval(301)))
        precondition(ClaudeUsagePanel.read(before + ["Refreshing…"], now: now) == nil)
        precondition(ClaudeUsagePanel.read(before + ["Error: Failed to load usage data"], now: now)?.status == .unavailable)
        precondition(ClaudeUsagePanel.read(Array(before.prefix(6)) + ["Esc to cancel"], now: now)?.quota?.isPartial == true)
        let invalid = [before[0], "Current session", "112% used", "Esc to cancel"]
        precondition(ClaudeUsagePanel.read(invalid, now: now) == nil)
        precondition(!response!.isValid(at: now.addingTimeInterval(61)))
        print("Claude terminal redraws, quota windows, UTC resets, partial results, and usage errors passed")
    }

    private static func checkHelper(_ helper: String) async throws {
        let files = FileManager.default
        let work = files.temporaryDirectory.appendingPathComponent("dc-claude-check-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: work) }
        for mode in ["confirmed", "unconfirmed", "cancel"] {
            let marker = work.appendingPathComponent(mode)
            let executable = work.appendingPathComponent("fixture-cli")
            let wrapper = work.appendingPathComponent("helper")
            try makeScript(executable, [CommandLine.arguments[0], "--fixture-cli", marker.path, mode])
            try makeScript(wrapper, [helper, executable.path])
            let query = Task {
                try await UsageUserScript.read(using: wrapper, maximumBytes: 4_096,
                                              lifetimeMarker: ClaudeUsageResponse.managedLifetimeMarker)
            }
            if mode != "cancel" {
                let bytes = try await query.value
                let data = try JSONDecoder().decode(ClaudeUsageResponse.self, from: bytes)
                precondition(data.status == .available && data.quota?.windows.map(\.remainingFraction) == [0.17])
                precondition(data.quota?.isStale(at: .now) == (mode == "unconfirmed"))
                continue
            }
            for _ in 0..<100 where !files.fileExists(atPath: marker.path) { try await Task.sleep(for: .milliseconds(20)) }
            let child = pid_t(try String(contentsOf: marker, encoding: .utf8))!
            query.cancel()
            do {
                _ = try await query.value
                preconditionFailure("Query completed after cancellation")
            } catch is CancellationError {}
            for _ in 0..<100 where kill(child, 0) == 0 { try await Task.sleep(for: .milliseconds(10)) }
            precondition(kill(child, 0) == -1 && errno == ESRCH)
        }
        print("Claude delayed refresh, unconfirmed usage, workspace approval, command handshake, and cancellation passed")
    }

    private static func makeScript(_ url: URL, _ arguments: [String]) throws {
        let quoted = arguments.map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        try Data(("#!/bin/sh\nexec " + quoted.joined(separator: " ") + "\n").utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }

    private static func runFixture(started: String, mode: String) throws {
        var settings = termios()
        precondition(tcgetattr(STDIN_FILENO, &settings) == 0)
        cfmakeraw(&settings)
        precondition(tcsetattr(STDIN_FILENO, TCSANOW, &settings) == 0)
        try String(getpid()).write(toFile: started, atomically: true, encoding: .utf8)
        if mode == "cancel" { Thread.sleep(forTimeInterval: 8); return }

        func send(_ lines: String...) throws {
            try FileHandle.standardOutput.write(contentsOf: Data(lines.joined(separator: "\r\n").utf8))
        }
        func expect(_ keys: String) throws {
            let bytes = try FileHandle.standardInput.read(upToCount: keys.utf8.count)
            precondition(bytes == Data(keys.utf8))
        }
        try send(FileManager.default.currentDirectoryPath, "Quick safety check: The fixture checks the requested path.",
                 "y. Yes, I trust this folder", "Enter y/n:")
        try expect("y\r")
        try send("\u{1b}[2J\u{1b}[HClaude Code v2.1", "plan mode on (shift+tab to cycle)")
        try expect("/usage")
        try send("\r\n/usage    Show session cost, plan usage, and activity stats")
        try expect("\r")
        try send("\u{1b}[2J\u{1b}[HSettings  Status   Config   Usage   Stats",
                 "Current session", "2% 2% used", "Esc to cancel")
        Thread.sleep(forTimeInterval: 1)
        if mode == "confirmed" {
            try send("\u{1b}[2J\u{1b}[HSettings  Status   Config   Usage   Stats",
                     "Current session", "2% 2% used", "Refreshing…", "Esc to cancel")
        }
        if mode == "confirmed" {
            Thread.sleep(forTimeInterval: 0.25)
            try send("\u{1b}[2J\u{1b}[HSettings  Status   Config   Usage   Stats",
                     "Current session", "2% 2% used", "Esc to cancel")
        }
        Thread.sleep(forTimeInterval: 1.45)
        try send("\u{1b}[2J\u{1b}[HSettings  Status   Config   Usage   Stats",
                 "Current session", "83% 83% used", "Esc to cancel")
        if mode == "confirmed" { Thread.sleep(forTimeInterval: 1) }
    }
}
