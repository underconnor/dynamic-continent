import AppKit
import Darwin
import Foundation
import Security

@main
private enum AppUpdaterMain {
    @MainActor
    static func main() async {
        guard Bundle.main.bundleIdentifier == UpdateControl.helperIdentifier, let directory = UpdateControl.directory else { return }
        let lock = open(directory.appendingPathComponent(UpdateControl.lockFilename).path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard lock >= 0 else { return }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0, let request = claimRequest(in: directory) else {
            close(lock)
            return
        }
        let notice = await update(request, in: directory)
        // The notice waits for the user, so finish the update first.
        close(lock)
        notice?.present(in: directory)
    }

    /// Returns a notice when the helper itself has to tell the user: no verified app was left
    /// running that could show the failure.
    @MainActor
    private static func update(_ request: UpdateControl.Request, in directory: URL) async -> Notice? {
        let consent = UpdateControl.Consent(directory: directory, requestID: request.id)
        defer { consent.finish() }
        let trace = Trace(directory: directory)

        func publish(_ phase: UpdateControl.Status.Phase, failure: UpdateFailure? = nil, build: Int? = nil) {
            let result = UpdateControl.Status(id: request.id, phase: phase, failure: failure, build: build)
            let url = directory.appendingPathComponent(UpdateControl.statusFilename)
            try? JSONEncoder().encode(result).write(to: url, options: .atomic)
        }

        do {
            guard consent.isPending else { throw UpdateFailure.interrupted }
            trace("binding the live host")
            let helper = Bundle.main.bundleURL
            let target = helper.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            guard target.pathExtension == "app", target.appendingPathComponent(UpdateControl.helperPath).path == helper.path else {
                throw UpdateFailure.location
            }
            if let failure = UpdateControl.locationFailure(target) { throw failure }
            try UpdateValidation.verifyCode(at: helper, identifier: UpdateControl.helperIdentifier)
            let originalCode = try UpdateValidation.codeIdentity(at: target, identifier: UpdateControl.hostIdentifier)
            // Read the notice text from the app just verified, before anything is moved.
            let text = NoticeText(host: target, language: request.language)
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: UpdateControl.hostIdentifier).filter { !$0.isTerminated }
            guard running.count == 1, let old = running.first,
                  old.bundleURL?.resolvingSymlinksInPath().path == target.resolvingSymlinksInPath().path else { throw UpdateFailure.busy }
            let host = try RunningHost(old)
            let current = try UpdateValidation.Version(bundle: target)
            let release = try UpdateValidation.release(request.envelope, newerThan: current)
            let stage = try UpdateStaging(target: target)
            trace("preparing the candidate")

            publish(.downloading)
            let archive: Data
            do { archive = try await AppDistributionAPI.download(release) }
            catch DistributionError.authentication { throw UpdateFailure.authentication }
            catch { throw UpdateFailure.download }
            publish(.verifying)
            let candidate: UpdateArchive.Extraction
            do { candidate = try UpdateArchive.extractSealed(archive, into: stage.url, stageDescriptor: stage.extractionDirectory) }
            catch { throw UpdateFailure.archive }
            #if UPDATE_FIXTURE
            let assess = UpdateFixtureConfiguration.assessCandidates
            #else
            let assess = true
            #endif
            try stage.bindCandidate(candidate)
            let candidateCode = try UpdateValidation.codeIdentity(at: candidate.url, identifier: UpdateControl.hostIdentifier, assess: assess)
            try stage.verifyCandidate(candidate, at: candidate.url, code: candidateCode, release: release)
            try stage.verifyOriginal(code: originalCode, version: current)
            // The code of the original's own Usage supervisors, read from the held original just
            // verified (and verified again before the exchange). Only that code is asked to quit.
            guard let originalNow = stage.originalLocation() else { throw UpdateFailure.authentication }
            let usageCode = UsageSupervisors(original: originalNow)

            #if UPDATE_FIXTURE
            if FileManager.default.fileExists(atPath: directory.appendingPathComponent("qa-pause-before-swap").path) {
                publish(.installing)
                try await Task.sleep(for: .seconds(60))
            }
            #endif
            // Atomically claim the user's approval after the slow work, before quitting.
            try consent.commit()
            publish(.installing)
            trace("requesting host termination")
            // The quit request goes to the instance verified above, still the same process.
            guard host.isCurrent, old.terminate() else { throw UpdateFailure.busy }
            var exchanged = false
            var exchangedAt: UInt64 = 0
            do {
                for _ in 0..<100 {
                    if exited(old) { break }
                    try await Task.sleep(for: .milliseconds(100))
                }
                guard exited(old) else { throw UpdateFailure.busy }
                trace("stopping bundled Usage processes")
                guard let held = stage.originalLocation() else { throw UpdateFailure.busy }
                try await stopBundledUsage(inside: held.path, code: usageCode)
                guard NSRunningApplication.runningApplications(withBundleIdentifier: UpdateControl.hostIdentifier)
                    .allSatisfy(exited) else { throw UpdateFailure.busy }
                trace("exchanging verified bundles")
                try stage.verifyOriginal(code: originalCode, version: current)
                try stage.verifyCandidate(candidate, at: candidate.url, code: candidateCode, release: release)
                guard consent.isCommitted else { throw UpdateFailure.interrupted }
                exchangedAt = mach_absolute_time()
                try stage.exchange(candidate)
                exchanged = true
                trace("exchanged")

                // The exchanged name alone is not proof of what the system moved.
                // Verify the installed name right before Launch Services can use it.
                #if UPDATE_FIXTURE
                if FileManager.default.fileExists(atPath: directory.appendingPathComponent("fixture-reject-installed").path) {
                    throw UpdateFailure.authentication
                }
                #endif
                try stage.verifyCandidate(candidate, at: target, code: candidateCode, release: release)
                try stage.checkInstalledCandidate()
                trace("relaunching")
                // Launch Services opens a path, which can change after the check above.
                // Check the code that actually runs, then the installed bundle once more.
                try await launchVerified(target, code: candidateCode, trace: trace, held: stage.heldBundles,
                                         runsFrom: { stage.runsInstalled($0, original: false) }) {
                    try stage.verifyCandidate(candidate, at: target, code: candidateCode, release: release)
                    try stage.checkInstalledCandidate()
                }
                trace("verified the running update")
                publish(.completed, build: release.build)
                return nil
            } catch {
                let failure = error as? UpdateFailure ?? .install
                trace("recovering from \(failure.rawValue)")
                // A host that has not quit is still running and shows the failure itself.
                guard exchanged || exited(old) else {
                    publish(.failed, failure: failure)
                    return nil
                }
                // launchVerified has already stopped what it launched. Nothing this update
                // started from the bundles it holds survives a rollback.
                if exchanged { await terminateProcesses(in: stage.heldBundles(), startedAfter: exchangedAt) }
                let restored = exchanged ? stage.restoreOriginal(code: originalCode, version: current)
                    : (try? stage.verifyOriginal(code: originalCode, version: current)) != nil
                publish(.failed, failure: failure)
                guard restored else {
                    let previous = exchanged ? stage.setAsidePrevious(version: current) : stage.originalLocation()
                    trace("no verified app at the install path")
                    return Notice(text, previous: previous)
                }
                // The same launch check, with the original's identity. No retry.
                do {
                    try await launchVerified(target, code: originalCode, trace: trace, held: stage.heldBundles,
                                             runsFrom: { stage.runsInstalled($0, original: true) }) {
                        try stage.verifyOriginal(code: originalCode, version: current)
                    }
                    trace("relaunched the previous version")
                    return nil
                } catch {
                    trace("the previous version failed its launch check")
                    return Notice(text, previous: stage.originalLocation())
                }
            }
        } catch {
            publish(.failed, failure: error as? UpdateFailure ?? .install)
            return nil
        }
    }

    private static func claimRequest(in directory: URL) -> UpdateControl.Request? {
        let request = directory.appendingPathComponent(UpdateControl.requestFilename)
        let claimed = directory.appendingPathComponent("app-update-\(UUID().uuidString).request")
        guard rename(request.path, claimed.path) == 0 else { return nil }
        defer { try? FileManager.default.removeItem(at: claimed) }
        let descriptor = open(claimed.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var details = stat()
        guard fstat(descriptor, &details) == 0, (details.st_mode & S_IFMT) == S_IFREG,
              details.st_size <= UpdateControl.maximumRequestBytes,
              let data = try? file.read(upToCount: UpdateControl.maximumRequestBytes + 1),
              data.count <= UpdateControl.maximumRequestBytes,
              let command = try? JSONDecoder().decode(UpdateControl.Request.self, from: data),
              abs(command.time.timeIntervalSinceNow) < 45 else { return nil }
        return command
    }

    /// Launches the app at `target` and checks the process Launch Services started: its running
    /// code must be the pinned `code`, run from the held bundle at the install path, and still be
    /// so once it has finished launching. `installed` then checks the bundle at the install path.
    /// Any failure terminates the launched process, but only a process this request started:
    /// Launch Services can hand back an app that was already running, which is left alone.
    @MainActor
    private static func launchVerified(_ target: URL, code: Data, trace: Trace, held: () -> [String],
                                       runsFrom: (String) -> Bool, installed: () throws -> Void) async throws {
        let config = NSWorkspace.OpenConfiguration()
        config.addsToRecentItems = false
        config.promptsUserIfNeeded = false
        #if UPDATE_FIXTURE
        let byToken = !FileManager.default.fileExists(atPath: trace.directory.appendingPathComponent("fixture-no-audit-token").path)
        #else
        let byToken = true
        #endif
        let process: LaunchedProcess
        let requested = mach_absolute_time()
        do {
            let launched = try await NSWorkspace.shared.openApplication(at: target, configuration: config)
            process = LaunchedProcess(pid: launched.processIdentifier, byToken: byToken, notBefore: requested)
        } catch {
            // Launch Services may have started something it could not report.
            await terminateProcesses(in: held(), startedAfter: requested)
            throw UpdateFailure.install
        }
        guard process.isOurs else {
            trace("launch returned a process that was already running")
            throw UpdateFailure.install
        }
        trace(process.hasAuditToken ? "launched, checked by audit token" : "launched, checked by pid")
        do {
            try process.verify(code: code, runsFrom: runsFrom)
            trace("running code verified")
            trace(await process.waitUntilFinishedLaunching() ? "finished launching" : "stopped waiting for launch")
            try process.verify(code: code, runsFrom: runsFrom)
            try installed()
        } catch {
            await process.terminate()
            throw error as? UpdateFailure ?? .authentication
        }
    }

    private static func exited(_ app: NSRunningApplication) -> Bool {
        app.isTerminated || (kill(app.processIdentifier, 0) != 0 && errno == ESRCH)
    }

    /// Asks the original's own Usage agent and setup to quit before the exchange. A process is
    /// signalled only if it runs as this user from the held original's Usage folder and the code
    /// it runs, checked through its audit token, is the verified code of that file (cdhash,
    /// identifier, team). The signal goes through the same token. Anything else is left alone,
    /// and a process that stays at those paths makes the update give up as busy.
    private static func stopBundledUsage(inside original: String, code: UsageSupervisors) async throws {
        let usage = URL(fileURLWithPath: original, isDirectory: true).appendingPathComponent(UsageSupervisors.folder)
        // The registration and approval are intentionally kept. Its demand-launched
        // process will load the replacement executable on the next XPC connection.
        let paths = Set(["usage-agent", "usage-setup", "codex-usage", "claude-usage", "agy-usage"].map {
            usage.appendingPathComponent($0).path
        })
        var supervisors: [String: UpdateCode] = [:]
        for (name, identity) in code.identities { supervisors[usage.appendingPathComponent(name).path] = identity }
        // The agent owns the workers' lifetime pipes. Its exit lets each worker
        // reap its CLI descendants before we consider the bundle stopped.
        for pid in runningProcesses(where: { supervisors[$0] != nil }) {
            guard var token = ProcessFacts.auditToken(of: pid), let path = ProcessFacts.executable(of: &token),
                  let expected = supervisors[path], ProcessFacts(pid: pid)?.user == getuid() else { continue }
            let guest = Data(bytes: &token, count: MemoryLayout<audit_token_t>.size)
            guard (try? UpdateValidation.verifyRunningCode([kSecGuestAttributeAudit as String: guest], code: expected.code,
                                                           identifier: expected.identifier)) != nil else { continue }
            _ = proc_signal_with_audittoken(&token, SIGTERM)
        }
        for _ in 0..<50 {
            let pids = runningProcesses(where: paths.contains)
            if pids.isEmpty { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw UpdateFailure.busy
    }

    /// Stops the processes this update started from the bundles the helper holds: same user,
    /// started after `since`, executable inside the held candidate or original. `bundles` are
    /// the held descriptors' own paths, never the install path, so a link placed there reaches
    /// nothing. Each process is checked and signalled through its audit token.
    private static func terminateProcesses(in bundles: [String], startedAfter since: UInt64) async {
        let prefixes = bundles.map { $0 + "/" }
        let helper = getpid()
        func ours(_ pid: pid_t) -> audit_token_t? {
            guard pid != helper, var token = ProcessFacts.auditToken(of: pid),
                  let path = ProcessFacts.executable(of: &token), prefixes.contains(where: { path.hasPrefix($0) }),
                  let facts = ProcessFacts(pid: pid), facts.user == getuid(), facts.started >= since else { return nil }
            return token
        }
        func matching() -> [audit_token_t] {
            guard !prefixes.isEmpty else { return [] }
            return runningProcesses { path in prefixes.contains { path.hasPrefix($0) } }.compactMap(ours)
        }
        for var token in matching() { _ = proc_signal_with_audittoken(&token, SIGKILL) }
        for _ in 0..<50 {
            if matching().isEmpty { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private static func runningProcesses(where matches: (String) -> Bool) -> [pid_t] {
        let capacity = max(0, Int(proc_listallpids(nil, 0))) + 128
        var pids = [pid_t](repeating: 0, count: capacity)
        let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        var name = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        return pids.prefix(max(0, Int(count))).filter { pid in
            let length = name.withUnsafeMutableBytes { proc_pidpath(pid, $0.baseAddress, UInt32($0.count)) }
            guard length > 0 else { return false }
            // The kernel's path for the executable; links are never resolved here.
            return matches(String(decoding: name.prefix { $0 != 0 }, as: UTF8.self))
        }
    }
}

/// One process the helper launched. It is ours only if it belongs to this user and started at
/// or after the launch request; otherwise it is someone else's app, never checked or signalled.
/// The audit token names that exact process instance, so neither the check nor the termination
/// can reach a later process that reuses its pid. Without a token, the pid is used and its
/// start time is re-checked around every use.
private struct LaunchedProcess {
    let pid: pid_t
    let isOurs: Bool
    private let token: audit_token_t?
    private let started: UInt64?

    var hasAuditToken: Bool { token != nil }

    init(pid: pid_t, byToken: Bool, notBefore request: UInt64) {
        self.pid = pid
        var token = byToken ? ProcessFacts.auditToken(of: pid) : nil
        let facts = ProcessFacts(pid: pid)
        // A token is only useful while its process is the one the facts describe.
        if var held = token, ProcessFacts.executable(of: &held) == nil { token = nil }
        isOurs = pid > 0 && facts.map { $0.user == getuid() && $0.started >= request } == true
        self.token = isOurs ? token : nil
        started = isOurs ? Self.startTime(of: pid) : nil
    }

    func verify(code: Data, runsFrom bundle: (String) -> Bool) throws {
        guard isOurs else { throw UpdateFailure.authentication }
        if var token {
            let guest = Data(bytes: &token, count: MemoryLayout<audit_token_t>.size)
            try UpdateValidation.verifyRunningCode([kSecGuestAttributeAudit as String: guest], code: code,
                                                   identifier: UpdateControl.hostIdentifier)
            var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
            guard proc_pidpath_audittoken(&token, &path, UInt32(path.count)) > 0,
                  bundle(Self.text(path)) else { throw UpdateFailure.authentication }
        } else {
            guard let started else { throw UpdateFailure.authentication }
            try UpdateValidation.verifyRunningCode([kSecGuestAttributePid as String: pid], code: code,
                                                   identifier: UpdateControl.hostIdentifier)
            var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
            guard proc_pidpath(pid, &path, UInt32(path.count)) > 0, bundle(Self.text(path)),
                  Self.startTime(of: pid) == started else { throw UpdateFailure.authentication }
        }
    }

    var isRunning: Bool {
        if var token {
            var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
            return proc_pidpath_audittoken(&token, &path, UInt32(path.count)) > 0
        }
        return started != nil && Self.startTime(of: pid) == started
    }

    /// Bounded: this only orders the last checks after the app's own launch work.
    @MainActor
    func waitUntilFinishedLaunching() async -> Bool {
        for _ in 0..<500 {
            guard isRunning, let app = NSRunningApplication(processIdentifier: pid) else { return false }
            if app.isFinishedLaunching { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return false
    }

    func terminate() async {
        guard isOurs else { return }
        if var token {
            _ = proc_signal_with_audittoken(&token, SIGKILL)
        } else if let started, Self.startTime(of: pid) == started {
            kill(pid, SIGKILL)
        }
        for _ in 0..<100 {
            if !isRunning { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private static func text(_ path: [CChar]) -> String {
        String(decoding: path.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private static func startTime(of pid: pid_t) -> UInt64? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard pid > 0, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
    }
}

/// Owner and start of a process, the start in mach absolute time so that it compares with
/// `mach_absolute_time()` taken by the helper without wall-clock adjustments.
private struct ProcessFacts {
    let user: uid_t
    let started: UInt64

    init?(pid: pid_t) {
        var details = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        var usage = rusage_info_v4()
        guard pid > 0, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &details, size) == size,
              withUnsafeMutablePointer(to: &usage, {
                  $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
              }) == 0 else { return nil }
        user = details.pbi_uid
        started = usage.ri_proc_start_abstime
    }

    static func executable(of token: inout audit_token_t) -> String? {
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath_audittoken(&token, &path, UInt32(path.count)) > 0 else { return nil }
        return String(decoding: path.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    static func auditToken(of pid: pid_t) -> audit_token_t? {
        var name = mach_port_name_t(MACH_PORT_NULL)
        guard pid > 0, task_name_for_pid(mach_task_self_, pid, &name) == KERN_SUCCESS else { return nil }
        defer { mach_port_deallocate(mach_task_self_, name) }
        var token = audit_token_t()
        var count = mach_msg_type_number_t(MemoryLayout<audit_token_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &token) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(name, task_flavor_t(TASK_AUDIT_TOKEN), $0, &count)
            }
        }
        // The sixth word of an audit token is the process ID.
        guard result == KERN_SUCCESS, token.val.5 == UInt32(bitPattern: pid) else { return nil }
        return token
    }

    static func same(_ first: audit_token_t, _ second: audit_token_t) -> Bool {
        withUnsafeBytes(of: first) { one in withUnsafeBytes(of: second) { two in one.elementsEqual(two) } }
    }
}

private typealias UpdateCode = (identifier: String, code: Data)

/// The verified code of the original's Usage agent and setup, by executable name.
private struct UsageSupervisors {
    static let folder = "Contents/Library/LoginItems/Dynamic Continent Usage.app/Contents/MacOS"
    let identities: [String: UpdateCode]

    init(original: URL) {
        var identities: [String: UpdateCode] = [:]
        for name in ["usage-agent", "usage-setup"] {
            let file = original.appendingPathComponent(Self.folder).appendingPathComponent(name)
            if let identity = try? UpdateValidation.teamCode(at: file) { identities[name] = identity }
        }
        self.identities = identities
    }
}

/// The running host the update replaces: one process instance, named by its audit token and
/// checked as the host's code by that token.
private struct RunningHost {
    let pid: pid_t
    private let token: audit_token_t

    init(_ app: NSRunningApplication) throws {
        pid = app.processIdentifier
        guard var token = ProcessFacts.auditToken(of: pid), ProcessFacts(pid: pid)?.user == getuid() else { throw UpdateFailure.busy }
        let guest = Data(bytes: &token, count: MemoryLayout<audit_token_t>.size)
        try UpdateValidation.verifyRunningHost([kSecGuestAttributeAudit as String: guest])
        self.token = token
    }

    /// The pid still names the verified instance.
    var isCurrent: Bool {
        ProcessFacts.auditToken(of: pid).map { ProcessFacts.same($0, token) } == true
    }
}

/// Fixture builds record each step with its time. Release builds record nothing.
private struct Trace {
    let directory: URL
    #if UPDATE_FIXTURE
    private let start = ContinuousClock.now
    #endif

    func callAsFunction(_ step: String) {
        #if UPDATE_FIXTURE
        try? Data(step.utf8).write(to: directory.appendingPathComponent("fixture-updater-step"), options: .atomic)
        let elapsed = start.duration(to: .now).components
        let line = String(format: "%.1f %@\n", Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15, step)
        let file = open(directory.appendingPathComponent("fixture-updater-timeline").path,
                        O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard file >= 0 else { return }
        _ = line.withCString { write(file, $0, strlen($0)) }
        close(file)
        #endif
    }
}

/// Korean source text with the English table from the app's own Localization files,
/// selected by the language the app sent, as DCText does inside the app.
private struct NoticeText {
    private let english: [String: String]?

    init(host: URL, language: String?) {
        // The same choice as DCLanguage: the app's setting, else the first supported system language.
        let supported: Set<String> = ["ko", "en"]
        let system = Locale.preferredLanguages.lazy
            .compactMap { (identifier: String) -> String? in Locale(identifier: identifier).language.languageCode?.identifier }
            .first { supported.contains($0) }
        let code: String = language.flatMap { supported.contains($0) ? $0 : nil } ?? system ?? "en"
        guard code == "en" else {
            english = nil
            return
        }
        let folder = host.appendingPathComponent("Contents/Resources/Localization", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        var table: [String: String] = [:]
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where file.lastPathComponent.hasSuffix("-en.json") {
            guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 262_144,
                  let data = try? Data(contentsOf: file),
                  let strings = try? JSONDecoder().decode([String: String].self, from: data) else { continue }
            table.merge(strings, uniquingKeysWith: { first, _ in first })
        }
        english = table
    }

    func callAsFunction(_ korean: String, _ arguments: CVarArg...) -> String {
        String(format: english?[korean] ?? korean, arguments: arguments)
    }
}

/// The helper's own alert, for when no verified app is left running to show the failure.
private struct Notice {
    let title: String
    let message: String
    let open: String
    let close: String

    init(_ text: NoticeText, previous: URL?) {
        title = text("업데이트를 완료하지 못했습니다.")
        message = previous.map { text("이전 버전은 %@에 있습니다. 업데이트하려면 다운로드 페이지에서 새 버전을 설치하세요.", $0.path) }
            ?? text("이전 버전을 찾을 수 없습니다. 다운로드 페이지에서 앱을 다시 설치하세요.")
        open = text("다운로드 페이지 열기")
        close = text("닫기")
    }

    /// A background-only helper has no windows, so the system shows the alert.
    @MainActor
    func present(in directory: URL) {
        var timeout: CFTimeInterval = 0
        #if UPDATE_FIXTURE
        let record = directory.appendingPathComponent("fixture-helper-notice")
        try? JSONEncoder().encode(["title": title, "message": message, "open": open, "close": close])
            .write(to: record, options: .atomic)
        guard FileManager.default.fileExists(atPath: directory.appendingPathComponent("fixture-display-notice").path) else { return }
        timeout = 3
        #endif
        let fields = [kCFUserNotificationAlertHeaderKey as String: title, kCFUserNotificationAlertMessageKey as String: message,
                      kCFUserNotificationDefaultButtonTitleKey as String: open,
                      kCFUserNotificationAlternateButtonTitleKey as String: close] as CFDictionary
        var error: Int32 = 0
        guard let alert = CFUserNotificationCreate(kCFAllocatorDefault, timeout, kCFUserNotificationCautionAlertLevel, &error, fields) else {
            return
        }
        var response: CFOptionFlags = 0
        let received = CFUserNotificationReceiveResponse(alert, timeout, &response)
        #if UPDATE_FIXTURE
        try? Data("created \(error) received \(received) response \(response)".utf8)
            .write(to: directory.appendingPathComponent("fixture-helper-notice-shown"), options: .atomic)
        return
        #else
        if received == 0, response & 0x3 == kCFUserNotificationDefaultResponse {
            NSWorkspace.shared.open(UpdateControl.downloadPage)
        }
        #endif
    }
}

/// The install folder and a private stage beside it, both held open for the whole update.
/// Every move, creation and removal is relative to these descriptors: a path is used only to
/// check, to read and to hand Launch Services, never to change anything.
private final class UpdateStaging {
    private static let prefix = ".dynamic-continent-update-"
    private static let markerName = ".target"
    let url: URL
    private let name: String
    private let parent: Int32
    private let stage: Int32
    var extractionDirectory: Int32 { stage }
    private let target: URL
    private let original: Int32
    private var candidateDescriptor: Int32 = -1
    private var keepBackup = false

    init(target: URL) throws {
        let location = target.deletingLastPathComponent()
        guard access(location.path, W_OK | X_OK) == 0, access(target.path, W_OK) == 0 else { throw UpdateFailure.location }
        let parent = open(location.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard parent >= 0 else { throw UpdateFailure.location }
        let original = openat(parent, target.lastPathComponent, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        var originalDetails = stat()
        guard original >= 0, fstat(original, &originalDetails) == 0 else {
            if original >= 0 { close(original) }
            close(parent)
            throw UpdateFailure.location
        }
        Self.removeAbandonedStages(in: parent, for: target)

        var template = Array((Self.prefix + "XXXXXX").utf8CString)
        guard mkdtempat_np(parent, &template) != nil else {
            close(original)
            close(parent)
            throw UpdateFailure.location
        }
        let name = String(decoding: template.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        let stage = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        var details = stat()
        guard stage >= 0, fstat(stage, &details) == 0, details.st_dev == originalDetails.st_dev,
              details.st_uid == geteuid(), details.st_mode & 0o7777 == 0o700, Self.writeMarker(target, in: stage) else {
            if stage >= 0 {
                Self.remove(name, in: parent, descriptor: stage)
                close(stage)
            }
            close(original)
            close(parent)
            throw UpdateFailure.location
        }
        self.url = location.appendingPathComponent(name, isDirectory: true)
        self.name = name
        self.stage = stage
        self.parent = parent
        self.target = target
        self.original = original
    }

    func preserveBackup() {
        keepBackup = true
        _ = unlinkat(stage, Self.markerName, 0)
    }

    deinit {
        if !keepBackup { Self.remove(name, in: parent, descriptor: stage) }
        if candidateDescriptor >= 0 { close(candidateDescriptor) }
        close(original)
        close(stage)
        close(parent)
    }

    /// The tag that marks a stage as this helper's, for this install path.
    private static func writeMarker(_ target: URL, in stage: Int32) -> Bool {
        let file = openat(stage, markerName, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard file >= 0 else { return false }
        defer { close(file) }
        let bytes = Array(target.path.utf8)
        return bytes.withUnsafeBytes { write(file, $0.baseAddress, $0.count) } == bytes.count
    }

    private static func marker(in folder: Int32) -> [UInt8]? {
        let file = openat(folder, markerName, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard file >= 0 else { return nil }
        defer { close(file) }
        var details = stat()
        guard fstat(file, &details) == 0, details.st_mode & S_IFMT == S_IFREG, details.st_uid == geteuid(),
              details.st_size <= 4096 else { return nil }
        var bytes = [UInt8](repeating: 0, count: Int(details.st_size))
        return read(file, &bytes, bytes.count) == bytes.count ? bytes : nil
    }

    /// Stages an earlier helper left for this install path. Each is opened by name in the held
    /// install folder without following a link, must be this user's private folder on the same
    /// volume and carry this install path's tag, and is removed through its descriptor.
    private static func removeAbandonedStages(in parent: Int32, for target: URL) {
        var folder = stat()
        guard fstat(parent, &folder) == 0 else { return }
        let tag = Array(target.path.utf8)
        for name in entries(of: parent) where name.hasPrefix(prefix) {
            let stage = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard stage >= 0 else { continue }
            defer { close(stage) }
            var details = stat()
            guard fstat(stage, &details) == 0, details.st_dev == folder.st_dev, details.st_uid == geteuid(),
                  details.st_mode & (S_IFMT | 0o777) == (S_IFDIR | 0o700), marker(in: stage) == tag else { continue }
            remove(name, in: parent, descriptor: stage)
        }
    }

    /// Removes the folder `name` in `parent`, which must be the folder `descriptor` holds: its
    /// contents through the descriptor, then the empty folder by name once its identity matches.
    private static func remove(_ name: String, in parent: Int32, descriptor folder: Int32) {
        var details = stat()
        guard fstat(folder, &details) == 0 else { return }
        removeContents(of: folder, device: details.st_dev, depth: 0)
        if sameEntry(name, in: parent, descriptor: folder) { _ = unlinkat(parent, name, AT_REMOVEDIR) }
    }

    /// Deletes what an open folder holds. Each child is reached relative to its open parent and
    /// checked by identity; links are removed, never followed; nothing on another volume is entered.
    private static func removeContents(of folder: Int32, device: dev_t, depth: Int) {
        guard depth < 64 else { return }
        for _ in 0..<3 {
            let names = entries(of: folder)
            if names.isEmpty { return }
            for name in names {
                var entry = stat()
                guard fstatat(folder, name, &entry, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
                guard entry.st_mode & S_IFMT == S_IFDIR else {
                    _ = unlinkat(folder, name, 0)
                    continue
                }
                guard entry.st_dev == device else { continue }
                let child = openat(folder, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard child >= 0 else { continue }
                var opened = stat()
                if fstat(child, &opened) == 0, opened.st_dev == entry.st_dev, opened.st_ino == entry.st_ino {
                    removeContents(of: child, device: device, depth: depth + 1)
                }
                close(child)
                _ = unlinkat(folder, name, AT_REMOVEDIR)
            }
        }
    }

    private static func entries(of folder: Int32) -> [String] {
        let scan = openat(folder, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard scan >= 0 else { return [] }
        guard let list = fdopendir(scan) else {
            close(scan)
            return []
        }
        defer { closedir(list) }
        var names: [String] = []
        while let entry = readdir(list) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(validatingCString: $0) }
            }
            if let name, name != ".", name != ".." { names.append(name) }
        }
        return names
    }

    func bindCandidate(_ candidate: UpdateArchive.Extraction) throws {
        candidateDescriptor = openat(stage, candidate.url.lastPathComponent, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard candidateDescriptor >= 0, isPath(candidate.url, descriptor: candidateDescriptor) else {
            throw UpdateFailure.authentication
        }
    }

    func verifyOriginal(code: Data, version: UpdateValidation.Version, at location: URL? = nil) throws {
        let location = location ?? target
        guard isPath(location, descriptor: original),
              try UpdateValidation.codeIdentity(at: location, identifier: UpdateControl.hostIdentifier) == code,
              try UpdateValidation.Version(bundle: location) == version,
              isPath(location, descriptor: original) else { throw UpdateFailure.authentication }
    }

    func verifyCandidate(_ candidate: UpdateArchive.Extraction, at location: URL, code: Data, release: SignedAppRelease) throws {
        guard isPath(location, descriptor: candidateDescriptor),
              try UpdateValidation.codeIdentity(at: location, identifier: UpdateControl.hostIdentifier) == code,
              try UpdateValidation.Version(bundle: location).matches(release) else { throw UpdateFailure.authentication }
        try candidate.seal.verify(in: candidateDescriptor)
        guard isPath(location, descriptor: candidateDescriptor) else { throw UpdateFailure.authentication }
    }

    func checkInstalledCandidate() throws {
        guard isPath(target, descriptor: candidateDescriptor) else { throw UpdateFailure.authentication }
    }

    /// Whether a process executable is the main executable of the held candidate (or original),
    /// and that bundle is the one at the install path.
    func runsInstalled(_ executable: String, original useOriginal: Bool) -> Bool {
        let held = useOriginal ? original : candidateDescriptor
        let folder = URL(fileURLWithPath: executable).deletingLastPathComponent()
        let bundle = folder.deletingLastPathComponent().deletingLastPathComponent()
        return folder.lastPathComponent == "MacOS" && folder.deletingLastPathComponent().lastPathComponent == "Contents"
            && isPath(bundle, descriptor: held) && isPath(target, descriptor: held)
    }

    func exchange(_ candidate: UpdateArchive.Extraction) throws {
        var stageDetails = stat()
        guard fstat(stage, &stageDetails) == 0, stageDetails.st_uid == geteuid(),
              stageDetails.st_mode & 0o7777 == 0o700,
              isPath(target.deletingLastPathComponent(), descriptor: parent), isPath(url, descriptor: stage),
              isEntry(target.lastPathComponent, in: parent, descriptor: original),
              isEntry(candidate.url.lastPathComponent, in: stage, descriptor: candidateDescriptor) else {
            throw UpdateFailure.authentication
        }
        guard renameatx_np(stage, candidate.url.lastPathComponent, parent, target.lastPathComponent, UInt32(RENAME_SWAP)) == 0 else {
            throw UpdateFailure.install
        }
        // Ask APFS to persist the rename before relinquishing the old bundle.
        _ = fsync(parent)
        _ = fsync(stage)
    }

    /// The held original's current path, for display and for reading it. It comes from the
    /// descriptor and is confirmed without following a link anywhere in it. A rename that races
    /// the lookup only costs another try.
    func originalLocation() -> URL? {
        for _ in 0..<64 {
            guard let path = Self.path(of: original) else { return nil }
            let location = URL(fileURLWithPath: path, isDirectory: true)
            let folder = open(location.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
            guard folder >= 0 else { continue }
            defer { close(folder) }
            if isEntry(location.lastPathComponent, in: folder, descriptor: original) { return location }
        }
        return nil
    }

    /// The held original as an entry of a folder the helper holds open, the install folder or
    /// the stage, confirmed by identity. Renames use this pair, never a path, so a link in a
    /// path cannot redirect them, and nothing outside these two folders is ever moved.
    private func originalEntry() -> (folder: Int32, name: String)? {
        guard let path = Self.path(of: original) else { return nil }
        let name = (path as NSString).lastPathComponent
        return [parent, stage].first { isEntry(name, in: $0, descriptor: original) }.map { ($0, name) }
    }

    /// The current paths of the bundles the helper holds (the candidate once bound, and the
    /// original), from their descriptors. Processes inside them are the ones this update can own.
    func heldBundles() -> [String] {
        [candidateDescriptor, original].filter { $0 >= 0 }.compactMap(Self.path(of:))
    }

    private static func path(of descriptor: Int32) -> String? {
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(descriptor, F_GETPATH, &path) != -1 else { return nil }
        let text = String(decoding: path.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return text.hasPrefix("/") && text.count > 1 ? text : nil
    }

    /// Verifies the held original where its descriptor places it.
    private func originalVerified(code: Data, version: UpdateValidation.Version) -> Bool {
        guard let location = originalLocation() else { return false }
        return (try? verifyOriginal(code: code, version: version, at: location)) != nil
    }

    /// Moves whatever holds the install name in the held install folder, unless it is the held
    /// original, into the stage. Both folders are held, so no path is involved.
    private func rejectInstalled() {
        let name = target.lastPathComponent
        var entry = stat()
        guard fstatat(parent, name, &entry, AT_SYMLINK_NOFOLLOW) == 0, !isEntry(name, in: parent, descriptor: original) else { return }
        _ = renameatx_np(parent, name, stage, "rejected-" + UUID().uuidString, UInt32(RENAME_EXCL))
        _ = fsync(parent)
    }

    /// Puts the held original back under the install name in the held install folder, from
    /// wherever it is in that folder or the stage; whatever held the name goes into the stage.
    /// The original is verified where its descriptor places it, before and after the move.
    /// No step needs the install folder's own path.
    func restoreOriginal(code: Data, version: UpdateValidation.Version) -> Bool {
        let name = target.lastPathComponent
        if !isEntry(name, in: parent, descriptor: original) {
            guard let source = originalEntry(), originalVerified(code: code, version: version) else { return false }
            rejectInstalled()
            guard isEntry(source.name, in: source.folder, descriptor: original),
                  renameatx_np(source.folder, source.name, parent, name, UInt32(RENAME_EXCL)) == 0 else { return false }
            _ = fsync(parent)
        }
        return isEntry(name, in: parent, descriptor: original) && originalVerified(code: code, version: version)
    }

    /// No verified app could be put back. Moves unverified content off the install name into the
    /// stage and leaves the previous copy under a visible name in the held install folder when the
    /// filesystem allows. Returns where the previous copy is, as confirmed by its descriptor.
    func setAsidePrevious(version: UpdateValidation.Version) -> URL? {
        let name = target.lastPathComponent
        rejectInstalled()
        if let source = originalEntry() {
            let base = (name as NSString).deletingPathExtension + " " + version.version
            for index in 1...9 {
                let visible = base + (index == 1 ? "" : " (\(index))") + ".app"
                guard isEntry(source.name, in: source.folder, descriptor: original) else { break }
                guard renameatx_np(source.folder, source.name, parent, visible, UInt32(RENAME_EXCL)) == 0 else {
                    if errno == EEXIST { continue }
                    break
                }
                _ = fsync(parent)
                if !isEntry(visible, in: parent, descriptor: original) {
                    // Something else took the original's name in between: keep it out of sight.
                    _ = renameatx_np(parent, visible, stage, "rejected-" + UUID().uuidString, UInt32(RENAME_EXCL))
                }
                break
            }
        }
        // Keep the stage unless the previous copy is now in the install folder.
        if originalEntry()?.folder != parent { preserveBackup() }
        return originalLocation()
    }

    private func isPath(_ url: URL, descriptor: Int32) -> Bool {
        Self.sameEntry(url.path, in: AT_FDCWD, descriptor: descriptor)
    }

    private func isEntry(_ name: String, in parent: Int32, descriptor: Int32) -> Bool {
        Self.sameEntry(name, in: parent, descriptor: descriptor)
    }

    private static func sameEntry(_ name: String, in parent: Int32, descriptor: Int32) -> Bool {
        var entry = stat(), held = stat()
        return fstatat(parent, name, &entry, AT_SYMLINK_NOFOLLOW) == 0 && fstat(descriptor, &held) == 0
            && entry.st_dev == held.st_dev && entry.st_ino == held.st_ino && (entry.st_mode & S_IFMT) == S_IFDIR
    }
}
