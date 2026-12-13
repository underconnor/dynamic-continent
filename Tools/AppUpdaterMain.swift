import AppKit
import Darwin
import Foundation

@main
private enum AppUpdaterMain {
    @MainActor
    static func main() async {
        guard Bundle.main.bundleIdentifier == UpdateControl.helperIdentifier, let directory = UpdateControl.directory else { return }
        let lock = open(directory.appendingPathComponent(UpdateControl.lockFilename).path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard lock >= 0 else { return }
        defer { close(lock) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0, let request = claimRequest(in: directory) else { return }
        let consent = UpdateControl.Consent(directory: directory, requestID: request.id)
        defer { consent.finish() }

        func trace(_ step: String) {
            #if UPDATE_FIXTURE
            try? Data(step.utf8).write(to: directory.appendingPathComponent("fixture-updater-step"), options: .atomic)
            #endif
        }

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
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: UpdateControl.hostIdentifier).filter { !$0.isTerminated }
            guard running.count == 1, let old = running.first,
                  old.bundleURL?.resolvingSymlinksInPath().path == target.resolvingSymlinksInPath().path else { throw UpdateFailure.busy }
            try UpdateValidation.verifyRunningHost(pid: old.processIdentifier)
            let current = try UpdateValidation.Version(bundle: target)
            let release = try UpdateValidation.release(request.envelope, newerThan: current)
            UpdateStaging.removeAbandonedStages(for: target)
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
            guard old.terminate() else { throw UpdateFailure.busy }
            var exchanged = false
            do {
                for _ in 0..<100 {
                    if exited(old) { break }
                    try await Task.sleep(for: .milliseconds(100))
                }
                guard exited(old) else { throw UpdateFailure.busy }
                trace("stopping bundled Usage processes")
                try await stopBundledUsage(inside: target)
                guard NSRunningApplication.runningApplications(withBundleIdentifier: UpdateControl.hostIdentifier)
                    .allSatisfy(exited) else { throw UpdateFailure.busy }
                trace("exchanging verified bundles")
                try stage.verifyOriginal(code: originalCode, version: current)
                try stage.verifyCandidate(candidate, at: candidate.url, code: candidateCode, release: release)
                guard consent.isCommitted else { throw UpdateFailure.interrupted }
                try stage.exchange(candidate)
                exchanged = true

                // The exchanged name alone is not proof of what the system moved.
                // Verify the installed name before Launch Services can use it.
                #if UPDATE_FIXTURE
                if FileManager.default.fileExists(atPath: directory.appendingPathComponent("fixture-reject-installed").path) {
                    throw UpdateFailure.authentication
                }
                #endif
                try stage.verifyCandidate(candidate, at: target, code: candidateCode, release: release)
                try stage.checkInstalledCandidate()
                trace("relaunching")
                try await launch(target)
                publish(.completed, build: release.build)
            } catch {
                let failure = error as? UpdateFailure ?? .install
                do {
                    if exchanged { try stage.rollback(candidate) }
                    try stage.verifyOriginal(code: originalCode, version: current)
                } catch {
                    if exchanged { stage.isolateAfterFailedRollback() }
                    stage.preserveBackup()
                    publish(.failed, failure: failure)
                    return
                }
                publish(.failed, failure: failure)
                if exited(old) { try? await launch(target) }
            }
        } catch {
            publish(.failed, failure: error as? UpdateFailure ?? .install)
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

    @MainActor
    private static func launch(_ target: URL) async throws {
        let config = NSWorkspace.OpenConfiguration()
        config.addsToRecentItems = false
        config.promptsUserIfNeeded = false
        let launched = try await NSWorkspace.shared.openApplication(at: target, configuration: config)
        guard launched.bundleURL?.resolvingSymlinksInPath().path == target.resolvingSymlinksInPath().path else {
            throw UpdateFailure.install
        }
    }

    private static func exited(_ app: NSRunningApplication) -> Bool {
        app.isTerminated || (kill(app.processIdentifier, 0) != 0 && errno == ESRCH)
    }

    private static func stopBundledUsage(inside target: URL) async throws {
        let usage = target.appendingPathComponent("Contents/Library/LoginItems/Dynamic Continent Usage.app/Contents/MacOS")
        // The registration and approval are intentionally kept. Its demand-launched
        // process will load the replacement executable on the next XPC connection.
        let paths = Set(["usage-agent", "usage-setup", "codex-usage", "claude-usage", "agy-usage"].map {
            usage.appendingPathComponent($0).path
        })
        let supervisors = Set(["usage-agent", "usage-setup"].map { usage.appendingPathComponent($0).path })
        // The agent owns the workers' lifetime pipes. Its exit lets each worker
        // reap its CLI descendants before we consider the bundle stopped.
        for pid in runningProcesses(in: supervisors) { kill(pid, SIGTERM) }
        for _ in 0..<50 {
            let pids = runningProcesses(in: paths)
            if pids.isEmpty { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw UpdateFailure.busy
    }

    private static func runningProcesses(in paths: Set<String>) -> [pid_t] {
        let capacity = max(0, Int(proc_listallpids(nil, 0))) + 128
        var pids = [pid_t](repeating: 0, count: capacity)
        let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        var name = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        return pids.prefix(max(0, Int(count))).filter { pid in
            let length = name.withUnsafeMutableBytes { proc_pidpath(pid, $0.baseAddress, UInt32($0.count)) }
            guard length > 0 else { return false }
            let path = String(decoding: name.prefix { $0 != 0 }, as: UTF8.self)
            return paths.contains(path) || paths.contains(URL(fileURLWithPath: path).resolvingSymlinksInPath().path)
        }
    }
}

private final class UpdateStaging {
    private static let prefix = ".dynamic-continent-update-"
    private static let markerName = ".target"
    let url: URL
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

        var template = Array(location.appendingPathComponent(Self.prefix + "XXXXXX").path.utf8CString)
        guard let path = mkdtemp(&template) else {
            close(original)
            close(parent)
            throw UpdateFailure.location
        }
        let created = URL(fileURLWithPath: String(cString: path))
        let stage = open(created.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        var details = stat()
        guard stage >= 0, fstat(stage, &details) == 0, details.st_dev == originalDetails.st_dev,
              details.st_mode & 0o777 == 0o700 else {
            if stage >= 0 { close(stage) }
            close(original)
            close(parent)
            try? FileManager.default.removeItem(at: created)
            throw UpdateFailure.location
        }
        do {
            try Data(target.path.utf8).write(to: created.appendingPathComponent(Self.markerName), options: .withoutOverwriting)
        } catch {
            close(stage)
            close(original)
            close(parent)
            try? FileManager.default.removeItem(at: created)
            throw UpdateFailure.location
        }
        self.url = created
        self.stage = stage
        self.parent = parent
        self.target = target
        self.original = original
    }

    func preserveBackup() {
        keepBackup = true
        try? FileManager.default.removeItem(at: url.appendingPathComponent(Self.markerName))
    }

    static func removeAbandonedStages(for target: URL) {
        let files = FileManager.default
        let parent = target.deletingLastPathComponent()
        guard let entries = try? files.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil) else { return }
        for entry in entries where entry.lastPathComponent.hasPrefix(prefix) {
            var details = stat()
            let marker = entry.appendingPathComponent(markerName)
            var markerDetails = stat()
            guard lstat(entry.path, &details) == 0, details.st_uid == geteuid(),
                  details.st_mode & (S_IFMT | 0o777) == (S_IFDIR | 0o700),
                  lstat(marker.path, &markerDetails) == 0, markerDetails.st_uid == geteuid(),
                  markerDetails.st_mode & S_IFMT == S_IFREG, markerDetails.st_size == target.path.utf8.count,
                  (try? Data(contentsOf: marker)) == Data(target.path.utf8) else { continue }
            try? files.removeItem(at: entry)
        }
    }

    deinit {
        if !keepBackup, isPath(url, descriptor: stage) { try? FileManager.default.removeItem(at: url) }
        if candidateDescriptor >= 0 { close(candidateDescriptor) }
        close(original)
        close(stage)
        close(parent)
    }

    func bindCandidate(_ candidate: UpdateArchive.Extraction) throws {
        candidateDescriptor = openat(stage, candidate.url.lastPathComponent, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard candidateDescriptor >= 0, isPath(candidate.url, descriptor: candidateDescriptor) else {
            throw UpdateFailure.authentication
        }
    }

    func verifyOriginal(code: Data, version: UpdateValidation.Version) throws {
        guard isPath(target, descriptor: original),
              try UpdateValidation.codeIdentity(at: target, identifier: UpdateControl.hostIdentifier) == code,
              try UpdateValidation.Version(bundle: target) == version,
              isPath(target, descriptor: original) else { throw UpdateFailure.authentication }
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

    func exchange(_ candidate: UpdateArchive.Extraction) throws {
        var stageDetails = stat()
        guard fstat(stage, &stageDetails) == 0, stageDetails.st_uid == geteuid(),
              stageDetails.st_mode & 0o7777 == 0o700,
              isPath(target.deletingLastPathComponent(), descriptor: parent), isPath(url, descriptor: stage),
              isEntry(target.lastPathComponent, in: parent, descriptor: original),
              isEntry(candidate.url.lastPathComponent, in: stage, descriptor: candidateDescriptor) else {
            throw UpdateFailure.authentication
        }
        try swap(candidate.url.lastPathComponent)
    }

    func rollback(_ candidate: UpdateArchive.Extraction) throws {
        // The held stage can still restore the original if the stage name moved.
        guard isPath(target.deletingLastPathComponent(), descriptor: parent),
              isEntry(candidate.url.lastPathComponent, in: stage, descriptor: original) else {
            throw UpdateFailure.install
        }
        try swap(candidate.url.lastPathComponent)
    }

    func isolateAfterFailedRollback() {
        guard isPath(target.deletingLastPathComponent(), descriptor: parent) else { return }
        // Leave the original held for recovery and remove the unverified name
        // from the launch path if the filesystem still allows that operation.
        _ = renameatx_np(parent, target.lastPathComponent, stage, "rejected-candidate", UInt32(RENAME_EXCL))
    }

    private func swap(_ name: String) throws {
        guard renameatx_np(stage, name, parent, target.lastPathComponent, UInt32(RENAME_SWAP)) == 0 else {
            throw UpdateFailure.install
        }
        // Ask APFS to persist the rename before relinquishing the old bundle.
        _ = fsync(parent)
        _ = fsync(stage)
    }

    private func isPath(_ url: URL, descriptor: Int32) -> Bool {
        isEntry(url.path, in: AT_FDCWD, descriptor: descriptor)
    }

    private func isEntry(_ name: String, in parent: Int32, descriptor: Int32) -> Bool {
        var entry = stat(), held = stat()
        return fstatat(parent, name, &entry, AT_SYMLINK_NOFOLLOW) == 0 && fstat(descriptor, &held) == 0
            && entry.st_dev == held.st_dev && entry.st_ino == held.st_ino && (entry.st_mode & S_IFMT) == S_IFDIR
    }
}
