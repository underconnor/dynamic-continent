import Foundation

@main
@MainActor
private enum CodexUsageStoreChecks {
    static func main() async throws {
        let fileManager = FileManager.default
        let work = fileManager.temporaryDirectory.appendingPathComponent("dc-codex-check-\(UUID())", isDirectory: true)
        try fileManager.createDirectory(at: work, withIntermediateDirectories: false)
        defer { try? fileManager.removeItem(at: work) }
        let suite = "kr.flyjung.DynamicContinent.QA.Codex.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let fixture = work.appendingPathComponent("helper")
        let now = Date()
        let epoch = Int(now.timeIntervalSince1970)
        func quota(_ used: Int) -> String {
            #"{"observedAt":\#(epoch),"weekly":{"usedPercent":\#(used),"resetsAt":\#(epoch + 86_400)}}"#
        }
        let empty = #"{"observedAt":\#(epoch)}"#
        let signedOut = #"{"observedAt":\#(epoch),"requiresSignIn":true,"weekly":{"usedPercent":"invalid"}}"#

        var installed: URL?
        let store = CodexUsageStore(defaults: defaults, findHelper: { installed })
        precondition(!store.isConnected && store.state == .disconnected)
        store.refreshIfNeeded()
        try helper(fixture, payload: quota(27))
        installed = fixture
        precondition(!store.isLiveEnabled && !store.isConnected, "Live usage must wait for an explicit opt-in")
        store.setLiveEnabled(true)
        let first = await check(store, remaining: 73, previous: false)
        precondition(store.hasLiveHelper && store.sourceDescription == "Codex App Server")
        print("PASS explicit opt-in bypasses cooldown and returns a weekly-only limit")

        let absentCLI = #"{"observedAt":\#(epoch),"cliUnavailable":true}"#
        do {
            _ = try CodexUsageAppServer.decodeResponse(Data(absentCLI.utf8), now: now)
            preconditionFailure("A missing CLI must have its own status")
        } catch CodexUsageAppServer.ReadError.cliUnavailable {
            print("PASS missing CLI is distinct from no quota and sign-out")
        }

        try helper(fixture, payload: quota(35))
        store.refreshIfNeeded()
        precondition(store.state == .available(first))
        store.refresh()
        let refreshed = await check(store, remaining: 65, previous: false)
        try helper(fixture, payload: empty)
        store.refresh()
        let cached = await check(store, remaining: 65, previous: true)
        precondition(cached.observedAt == refreshed.observedAt && cached.warning != nil)
        print("PASS manual refresh bypasses cooldown and an empty response keeps the prior reading stale")

        installed = nil
        store.refreshIfNeeded()
        _ = await check(store, remaining: 65, previous: true)
        installed = fixture
        try helper(fixture, payload: quota(32))
        store.refreshIfNeeded()
        _ = await check(store, remaining: 68, previous: false)
        print("PASS temporary helper removal preserves the reading and its return resumes refresh")

        let sessions = work.appendingPathComponent("sessions", isDirectory: true)
        let day = sessions.appendingPathComponent("2026/11/24", isDirectory: true)
        try fileManager.createDirectory(at: day, withIntermediateDirectories: true)
        let session = day.appendingPathComponent("rollout-fixture.jsonl")
        let sessionTime = ISO8601DateFormatter().string(from: now.addingTimeInterval(-120))
        let record = #"""
        {"type":"event_msg","timestamp":"\#(sessionTime)","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":62,"window_minutes":10080,"resets_at":\#(epoch + 3_600)}}}}
        """#
        try (record + "\n").write(to: session, atomically: true, encoding: .utf8)
        defaults.set(try CodexUsageReader.makeBookmark(for: sessions), forKey: "codexUsageSessionsBookmark")
        let linked = CodexUsageStore(defaults: defaults, findHelper: { fixture })

        try helper(fixture, payload: empty)
        linked.refresh()
        _ = await check(linked, remaining: 38, previous: false)
        precondition(linked.sourceDescription == "Codex 세션 기록")
        try helper(fixture, payload: nil)
        linked.refresh()
        _ = await check(linked, remaining: 38, previous: false)
        precondition(linked.sourceDescription == "Codex 세션 기록")
        print("PASS empty live quota and transport failures use the read-only session bookmark")

        try helper(fixture, payload: quota(21))
        linked.refresh()
        let live = await check(linked, remaining: 79, previous: false)
        try helper(fixture, payload: nil)
        linked.refresh()
        let afterFailure = await check(linked, remaining: 79, previous: true)
        precondition(afterFailure.observedAt == live.observedAt && linked.sourceDescription == "Codex App Server")
        print("PASS older session data cannot replace a newer live observation during an outage")

        try helper(fixture, payload: signedOut)
        linked.refresh()
        await signedOutState(linked)
        try helper(fixture, payload: nil)
        linked.refresh()
        await signedOutState(linked)
        try helper(fixture, payload: quota(24))
        linked.refresh()
        _ = await check(linked, remaining: 76, previous: false)
        print("PASS explicit sign-out clears earlier values, blocks fallback and recovers on successful refresh")
    }

    private static func helper(_ url: URL, payload: String?) throws {
        let script = payload.map { "#!/bin/sh\nprintf '%s\\n' '\($0)'\n" } ?? "#!/bin/sh\nexit 1\n"
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }

    private static func waitForResult(_ store: CodexUsageStore) async {
        for _ in 0..<130 where store.isRefreshing { try? await Task.sleep(for: .milliseconds(100)) }
        precondition(!store.isRefreshing, "Fixture refresh timed out")
    }

    private static func check(_ store: CodexUsageStore, remaining: Double, previous: Bool) async -> CodexUsageSnapshot {
        await waitForResult(store)
        guard case .available(let quota) = store.state else { preconditionFailure("Missing fixture quota") }
        precondition(quota.fiveHour == nil && quota.weekly?.remainingPercent == remaining && quota.isStale == previous)
        return quota
    }

    private static func signedOutState(_ store: CodexUsageStore) async {
        await waitForResult(store)
        guard case .unavailable(let message) = store.state, message.contains("로그인") else {
            preconditionFailure("Sign-out exposed another source")
        }
    }
}
