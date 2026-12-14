import Darwin
import Foundation

enum UpdateFailure: String, Codable, Error {
    case protectedLocation, location, authentication, archive, incompatible, download, busy, interrupted, install
}

enum UpdateControl {
    #if UPDATE_FIXTURE
    static let hostIdentifier = UpdateFixtureConfiguration.hostIdentifier
    #else
    static let hostIdentifier = "kr.flyjung.DynamicContinent"
    #endif
    static let team = "W5CNT3DMCU"
    static let helperIdentifier = hostIdentifier + ".Updater"
    static let helperPath = "Contents/Helpers/Dynamic Continent Updater.app"
    static let requestFilename = "app-update-request.json"
    static let statusFilename = "app-update-status.json"
    static let lockFilename = "app-update.lock"
    static let downloadPage = URL(string: "https://underconnor.github.io/dynamic-continent/#download")!
    static let maximumRequestBytes = 32_768

    struct Request: Codable {
        let id: UUID
        let time: Date
        let envelope: Data
        /// The app's display language ("ko" or "en") for a notice the helper itself must show.
        var language: String? = nil
    }

    struct Status: Codable, Equatable {
        enum Phase: String, Codable { case downloading, verifying, installing, completed, failed }
        let id: UUID
        let phase: Phase
        var failure: UpdateFailure? = nil
        var build: Int? = nil
    }

    static var directory: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: team + "." + hostIdentifier + ".UsageControl")
    }

    static func locationFailure(_ url: URL) -> UpdateFailure? {
        // Check the installation path before touching a possibly privacy-protected location.
        #if UPDATE_FIXTURE
        let fixtureRoot = UpdateFixtureConfiguration.installRoot
        let roots = [fixtureRoot, fixtureRoot.resolvingSymlinksInPath()]
        #else
        var roots = [URL(fileURLWithPath: "/Applications", isDirectory: true)]
        if let passwd = getpwuid(getuid()), let home = passwd.pointee.pw_dir {
            roots.append(URL(fileURLWithPath: String(cString: home)).appendingPathComponent("Applications", isDirectory: true))
        }
        #endif
        let path = url.pathComponents
        guard !path.contains("AppTranslocation"), !path.contains(".."),
              let root = roots.first(where: { path.count > $0.pathComponents.count && path.starts(with: $0.pathComponents) }) else {
            return .protectedLocation
        }
        var component = root
        guard isDirectoryWithoutLink(component) else { return .protectedLocation }
        for name in path.dropFirst(root.pathComponents.count) {
            component.appendPathComponent(name, isDirectory: true)
            guard isDirectoryWithoutLink(component) else { return .protectedLocation }
        }
        guard let volume = try? url.resourceValues(forKeys: [.volumeIsLocalKey, .volumeIsRemovableKey, .volumeIsReadOnlyKey]),
              volume.volumeIsLocal == true, volume.volumeIsRemovable == false, volume.volumeIsReadOnly == false else {
            return .protectedLocation
        }
        return nil
    }

    static func isDirectoryWithoutLink(_ url: URL) -> Bool {
        var details = stat()
        return lstat(url.path, &details) == 0 && details.st_mode & S_IFMT == S_IFDIR
    }

    static func helperHoldsLock(in directory: URL) -> Bool {
        let descriptor = open(directory.appendingPathComponent(lockFilename).path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        return flock(descriptor, LOCK_SH | LOCK_NB) != 0 && errno == EWOULDBLOCK
    }

    struct Consent {
        private let pending: URL
        private let committed: URL

        init(directory: URL, requestID: UUID) {
            pending = directory.appendingPathComponent("update-\(requestID.uuidString).pending")
            committed = directory.appendingPathComponent("update-\(requestID.uuidString).committed")
        }

        func grant() throws {
            try Data().write(to: pending, options: .withoutOverwriting)
        }

        var isPending: Bool { Self.isRegularFile(pending) }
        var isCommitted: Bool { Self.isRegularFile(committed) }

        /// A cancellation and a commit compete for the same directory entry.
        /// If the host removes it first, a later helper cannot commit.
        func commit() throws {
            guard isPending, renamex_np(pending.path, committed.path, UInt32(RENAME_EXCL)) == 0,
                  isCommitted else { throw UpdateFailure.interrupted }
        }

        func cancel() -> Bool {
            unlink(pending.path) == 0 || !isCommitted
        }

        func finish() {
            unlink(pending.path)
            unlink(committed.path)
        }

        private static func isRegularFile(_ url: URL) -> Bool {
            var details = stat()
            return lstat(url.path, &details) == 0 && details.st_mode & S_IFMT == S_IFREG
                && details.st_uid == geteuid() && details.st_size == 0
        }
    }

    static func status(in directory: URL) -> Status? {
        let url = directory.appendingPathComponent(statusFilename)
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var details = stat()
        guard fstat(descriptor, &details) == 0, (details.st_mode & S_IFMT) == S_IFREG,
              details.st_size <= 1024, let data = try? file.read(upToCount: 1025), data.count <= 1024 else { return nil }
        return try? JSONDecoder().decode(Status.self, from: data)
    }

    static func signatureRequirement(for identifier: String) -> String {
        "identifier \"\(identifier)\" and " + teamRequirement
    }

    /// Developer ID code signed by this team, whatever its identifier.
    static let teamRequirement = """
        anchor apple generic
        and certificate 1[field.1.2.840.113635.100.6.2.6] exists
        and certificate leaf[field.1.2.840.113635.100.6.1.13] exists
        and certificate leaf[subject.OU] = "\(team)"
        """
}
