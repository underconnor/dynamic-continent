import Foundation

@main
struct CodexUsageChecks {
    static func main() async throws {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.count == 2, arguments[0] == "--sessions" {
            let folder = URL(fileURLWithPath: arguments[1], isDirectory: true)
            let usage = try await CodexUsageReader().readSessions(in: folder)?.snapshot(at: .now)
            precondition(usage != nil, "The selected sessions folder contained no measured quota")
            print("Local session read: 5-hour \(usage?.fiveHour != nil), weekly \(usage?.weekly != nil)")
            return
        }
        if arguments.count == 2, arguments[0] == "--helper" {
            let helper = URL(fileURLWithPath: arguments[1], isDirectory: false)
            let usage = try await CodexUsageAppServer.read(using: helper).snapshot(at: .now)
            precondition(usage != nil, "The App Server returned no measured quota")
            print("App Server read: 5-hour \(usage?.fiveHour != nil), weekly \(usage?.weekly != nil)")
            return
        }

        let now = ISO8601DateFormatter().date(from: "2026-11-24T03:00:00Z")!
        let epoch = Int(now.timeIntervalSince1970)
        let signedOut = Data("""
        {"observedAt":\(epoch),"requiresSignIn":true,"weekly":{"usedPercent":54}}
        """.utf8)
        do {
            _ = try CodexUsageAppServer.decodeResponse(signedOut, now: now)
            preconditionFailure("Signed-out response exposed a previous reading")
        } catch CodexUsageAppServer.ReadError.requiresSignIn {
            // Sign-out takes precedence over usage values.
        }
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let day = folder.appending(path: "2026/11/24")
        try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let file = day.appending(path: "rollout-fixture.jsonl")
        let old = record("02:58:00Z", primary: window(26.5, minutes: 300, reset: epoch + 60),
                         secondary: window(14, minutes: 10080, reset: epoch + 3_600))
        let empty = record("02:59:00Z", primary: "null", secondary: "null")
        let other = record("02:59:20Z", primary: window(95, minutes: 300), id: "codex_other")
        let future = record("07:59:00Z", primary: window(95, minutes: 300))
        let partialLine = record("02:59:59Z", primary: window(95, minutes: 300))
        let ignoredEvent = old.replacingOccurrences(of: "event_msg", with: "response_item")
        try ("\(old)\n\(ignoredEvent)\n\(other)\n\(empty)\n\(future)\n\(partialLine)")
            .write(to: file, atomically: true, encoding: .utf8)

        let reader = CodexUsageReader()
        let both = try await reader.readSessions(in: folder, now: now)
        precondition(both?.observedAt == now.addingTimeInterval(-120))
        precondition(both?.snapshot(at: now)?.fiveHour?.remainingPercent == 73.5)
        precondition(both?.snapshot(at: now)?.weekly?.usedPercent == 14)
        let afterReset = both?.snapshot(at: now.addingTimeInterval(120))
        precondition(afterReset?.fiveHour?.isStale == true && afterReset?.weekly?.isStale == false)
        precondition(both?.snapshot(at: now.addingTimeInterval(1_800))?.weekly?.isStale == true)
        let failedRefresh = both?.snapshot(at: now, warning: "Temporary read failure")
        precondition(failedRefresh?.observedAt == both?.observedAt)
        precondition(failedRefresh?.warning == "Temporary read failure")
        precondition(failedRefresh?.isStale == true && failedRefresh?.weekly?.isStale == true)
        precondition(failedRefresh?.weekly?.remainingPercent == 86)

        let weeklyOnly = record("02:59:50.123Z", primary: window(54, minutes: 10080, reset: epoch * 1000),
                                secondary: window(120, minutes: 300))
        try ("\(old)\n\(weeklyOnly)\n").write(to: file, atomically: true, encoding: .utf8)
        let weekly = try await reader.readSessions(in: folder, now: now)?.snapshot(at: now)
        precondition(weekly?.fiveHour == nil)
        precondition(weekly?.weekly?.remainingPercent == 46 && weekly?.weekly?.resetsAt == nil)

        let alias = day.appending(path: "rollout-symlink.jsonl")
        let outside = folder.appending(path: "outside.jsonl")
        try ("\(partialLine)\n").write(to: outside, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: outside)
        let withLink = try await reader.readSessions(in: folder, now: now)?.snapshot(at: now)
        precondition(withLink == weekly)

        try (ignoredEvent + "\n").write(to: file, atomically: true, encoding: .utf8)
        let withoutUsage = try await reader.readSessions(in: folder, now: now)
        precondition(withoutUsage == nil)
        print("Codex usage checks passed")
    }

    private static func record(_ time: String, primary: String, secondary: String = "null", id: String = "codex") -> String {
        """
        {"timestamp":"2026-11-24T\(time)","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"\(id)","primary":\(primary),"secondary":\(secondary)}}}
        """
    }

    private static func window(_ usage: Double, minutes: Int, reset: Int? = nil) -> String {
        """
        {"used_percent":\(usage),"window_minutes":\(minutes),"resets_at":\(reset.map(String.init) ?? "null")}
        """
    }
}
