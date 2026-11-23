import Darwin
import Foundation

public enum FileVaultError: LocalizedError, Equatable, Sendable {
    case unsupportedFile, unavailable, replacedFile, cloudFileNotDownloaded, changedDuringCopy
    case tooManyFiles, stagingFull, stagingUnavailable

    public var errorDescription: String? {
        switch self {
        case .unsupportedFile: "로컬 일반 파일을 선택하세요. 폴더와 심볼릭 링크는 지원하지 않습니다."
        case .unavailable: "파일을 열 수 없습니다. 파일 위치와 접근 권한을 확인한 뒤 다시 추가하세요."
        case .replacedFile: "선택한 파일이 다른 파일로 교체되었습니다. 목록에서 항목을 제거하고 공유할 파일을 다시 추가하세요."
        case .cloudFileNotDownloaded: "클라우드 파일을 먼저 다운로드하세요."
        case .changedDuringCopy: "준비 중 파일이 변경되었습니다. 편집을 마친 뒤 다시 시도하세요."
        case .tooManyFiles: "목록에는 파일을 최대 \(FileVault.maximumFiles)개까지 추가할 수 있습니다."
        case .stagingFull: "AirDrop에 사용할 임시 공간이 부족합니다. 더 작은 파일 묶음으로 다시 시도하세요."
        case .stagingUnavailable: "AirDrop에 사용할 임시 사본을 준비할 수 없습니다."
        }
    }
}

struct FileIdentity: Codable, Equatable, Hashable, Sendable {
    let device: Int32
    let inode: UInt64
}

struct FileBookmark: Codable, Equatable, Sendable {
    let data: Data
    let scoped: Bool
}

public struct StagedBatch: Sendable {
    public let attemptID: UUID
    public let urls: [URL]
    let refreshedBookmarks: [UUID: FileBookmark]
}

public struct DroppedSharePreparation: Sendable {
    public var id: UUID { attempt.id }
    let attempt: ShareAttempt
    let selection: DropFileSelection
}

final class DropFileSelection: Sendable {
    let urls: [URL]
    private let scopedURLs: [URL]

    init(_ urls: [URL]) {
        self.urls = urls
        // Acquire the Finder URLs' access while the drop handler is still running.
        scopedURLs = urls.filter { $0.isFileURL && $0.startAccessingSecurityScopedResource() }
    }

    deinit {
        for url in scopedURLs { url.stopAccessingSecurityScopedResource() }
    }
}

public struct FileVault: Sendable {
    public static let maximumFiles = 500
    private static let defaultByteLimit: Int64 = 8 * 1024 * 1024 * 1024
    private static let maximumStages = 32

    let root: URL
    private let byteLimit: Int64
    private let filesystemLock = NSLock()

    init(root: URL, byteLimit: Int64 = Self.defaultByteLimit) throws {
        self.root = root
        self.byteLimit = byteLimit
        try Self.createPrivateDirectory(root)
    }

    static func reference(to selectedURL: URL, recordBookmark: Bool = true) throws -> SessionFile {
        guard selectedURL.isFileURL,
              selectedURL.host?.isEmpty != false || selectedURL.host?.lowercased() == "localhost",
              selectedURL.query == nil, selectedURL.fragment == nil else { throw FileVaultError.unsupportedFile }
        let hasScope = selectedURL.startAccessingSecurityScopedResource()
        defer { if hasScope { selectedURL.stopAccessingSecurityScopedResource() } }

        let url = selectedURL.standardizedFileURL
        let info = try inspect(url)
        let bookmark = recordBookmark ? makeBookmark(for: selectedURL) ?? makeBookmark(for: url) : nil
        let volume = try? url.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
        return SessionFile(
            url: URL(fileURLWithPath: url.path, isDirectory: false),
            identity: FileIdentity(device: info.st_dev, inode: info.st_ino),
            volumeID: volume.flatMap(UUID.init(uuidString:)),
            bookmark: bookmark
        )
    }

    /// Each attempt owns a separate, immutable set of copies until AppKit releases it.
    public func stage(_ attempt: ShareAttempt) throws -> StagedBatch {
        try stage(attempt, selectionURLs: nil)
    }

    public func stage(_ drop: DroppedSharePreparation) throws -> StagedBatch {
        try withExtendedLifetime(drop.selection) {
            try stage(drop.attempt, selectionURLs: drop.selection.urls)
        }
    }

    private func stage(_ attempt: ShareAttempt, selectionURLs: [URL]?) throws -> StagedBatch {
        let directory = stageDirectory(attempt.id)
        var available = try filesystemLock.withLock {
            let entries = try ownStages()
            guard entries.count < Self.maximumStages else { throw FileVaultError.stagingFull }
            let capacity = try remainingCapacity(in: entries)
            // mkdir fails if this attempt already has a stage and preserves the existing batch.
            guard mkdir(directory.path, 0o700) == 0 else { throw Self.stagingError(errno) }
            return capacity
        }

        do {
            var bookmarks: [UUID: FileBookmark] = [:]
            var urls: [URL] = []
            for (index, file) in attempt.files.enumerated() {
                try Task.checkCancellation()
                let resolved = if let selectionURLs {
                    (url: selectionURLs[index], isStale: false)
                } else {
                    try resolve(file)
                }
                let hasScope = resolved.url.startAccessingSecurityScopedResource()
                defer { if hasScope { resolved.url.stopAccessingSecurityScopedResource() } }

                let fileDirectory = directory.appendingPathComponent(file.id.uuidString, isDirectory: true)
                guard mkdir(fileDirectory.path, 0o700) == 0 else { throw Self.stagingError(errno) }
                let name = resolved.url.lastPathComponent
                guard !name.isEmpty, name != ".", name != "..", !name.contains("/") else {
                    throw FileVaultError.unsupportedFile
                }
                let output = fileDirectory.appendingPathComponent(name, isDirectory: false)
                try copy(resolved.url, selection: file, to: output, available: &available)
                urls.append(output)
                if resolved.isStale {
                    guard let fresh = Self.makeBookmark(for: resolved.url),
                          file.bookmark?.scoped != true || fresh.scoped
                    else { throw FileVaultError.unavailable }
                    bookmarks[file.id] = fresh
                }
            }
            return StagedBatch(attemptID: attempt.id, urls: urls, refreshedBookmarks: bookmarks)
        } catch {
            discard(attempt.id)
            throw error
        }
    }

    func reconcile(keeping ids: Set<UUID>) {
        guard let stages = try? ownStages() else { return }
        for (id, _) in stages where !ids.contains(id) {
            discard(id)
        }
    }

    func discard(_ id: UUID) {
        filesystemLock.withLock {
            let url = stageDirectory(id)
            guard (try? Self.requirePrivateDirectory(root)) != nil,
                  (try? Self.requirePrivateDirectory(url)) != nil else { return }
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func stageDirectory(_ id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    private func ownStages() throws -> [(UUID, URL)] {
        try Self.requirePrivateDirectory(root)
        return try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .compactMap { url in
                let name = url.lastPathComponent
                guard let id = UUID(uuidString: name), id.uuidString == name,
                      (try? Self.requirePrivateDirectory(url)) != nil else { return nil }
                return (id, url)
            }
    }

    private func remainingCapacity(in entries: [(UUID, URL)]) throws -> Int64 {
        var remaining = byteLimit
        for (_, directory) in entries {
            var enumerationFailed = false
            guard let files = FileManager.default.enumerator(
                at: directory, includingPropertiesForKeys: nil,
                errorHandler: { _, _ in
                    enumerationFailed = true
                    return false
                }
            ) else { throw FileVaultError.stagingUnavailable }
            for case let url as URL in files {
                let file = try Self.metadata(url)
                if file.isRegular {
                    try consume(file, from: &remaining)
                }
            }
            guard !enumerationFailed else { throw FileVaultError.stagingUnavailable }
        }
        return remaining
    }

    private func consume(_ file: stat, from available: inout Int64) throws {
        // Allocated blocks also account for resource forks where the file system reports them.
        let used = max(file.st_size, file.st_blocks * 512)
        guard used >= 0, used <= available else { throw FileVaultError.stagingFull }
        available -= used
    }

    /// Resolve the current original while its bookmark and verified descriptor are held.
    public func withOriginalURL<T>(of file: SessionFile, _ action: (URL) throws -> T) throws -> T {
        let url = try resolve(file).url
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try withOriginalDescriptor(url, selection: file) { _, _ in try action(url) }
    }

    private func withOriginalDescriptor<T>(_ source: URL, selection: SessionFile,
                                           _ action: (Int32, stat) throws -> T) throws -> T {
        _ = try Self.inspect(source)
        let input = open(source.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard input >= 0 else { throw FileVaultError.unavailable }
        defer { close(input) }
        var info = stat()
        guard fstat(input, &info) == 0, info.isRegular else { throw FileVaultError.unavailable }
        guard info.st_ino == selection.identity.inode else { throw FileVaultError.replacedFile }
        // A mount's device number can change on restart. Read its persistent ID
        // from the opened descriptor so path replacement cannot redirect this check.
        if let expected = selection.volumeID, let actual = Self.volumeID(of: input) {
            guard expected == actual else { throw FileVaultError.replacedFile }
        } else if info.st_dev != selection.identity.device {
            throw FileVaultError.replacedFile
        }
        return try action(input, info)
    }

    private func copy(_ source: URL, selection: SessionFile, to output: URL, available: inout Int64) throws {
        try withOriginalDescriptor(source, selection: selection) { input, info in
            try copyContents(input, metadata: info, to: output, available: &available)
        }
    }

    private func copyContents(_ input: Int32, metadata: stat, to output: URL, available: inout Int64) throws {
        var info = metadata
        var preflight = available
        try consume(info, from: &preflight)

        let target = open(output.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard target >= 0 else { throw Self.stagingError(errno) }
        defer { close(target) }
        guard fcopyfile(input, target, nil, copyfile_flags_t(COPYFILE_DATA | COPYFILE_XATTR)) == 0 else {
            throw Self.stagingError(errno)
        }
        var after = stat()
        guard fstat(input, &after) == 0 else { throw FileVaultError.unavailable }
        guard after.st_size == info.st_size,
              after.st_mtimespec.tv_sec == info.st_mtimespec.tv_sec,
              after.st_mtimespec.tv_nsec == info.st_mtimespec.tv_nsec,
              after.st_ctimespec.tv_sec == info.st_ctimespec.tv_sec,
              after.st_ctimespec.tv_nsec == info.st_ctimespec.tv_nsec
        else { throw FileVaultError.changedDuringCopy }
        guard fstat(target, &info) == 0 else { throw FileVaultError.stagingUnavailable }
        try consume(info, from: &available)
    }

    private static func volumeID(of descriptor: Int32) -> UUID? {
        var attributes = attrlist()
        attributes.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        attributes.volattr = UInt32(ATTR_VOL_INFO) | UInt32(ATTR_VOL_UUID)
        // getattrlist packs a UInt32 byte count followed by the requested UUID.
        let headerSize = MemoryLayout<UInt32>.size
        let size = headerSize + MemoryLayout<uuid_t>.size
        return withUnsafeTemporaryAllocation(byteCount: size, alignment: MemoryLayout<UInt32>.alignment) { buffer in
            guard fgetattrlist(descriptor, &attributes, buffer.baseAddress, size, 0) == 0,
                  buffer.load(as: UInt32.self) == size else { return nil }
            return UUID(uuid: buffer.loadUnaligned(fromByteOffset: headerSize, as: uuid_t.self))
        }
    }

    private func resolve(_ file: SessionFile) throws -> (url: URL, isStale: Bool) {
        guard let bookmark = file.bookmark else { return (file.url, false) }
        var isStale = false
        var options: URL.BookmarkResolutionOptions = [.withoutUI, .withoutMounting]
        if bookmark.scoped { options.insert(.withSecurityScope) }
        do {
            let url = try URL(
                resolvingBookmarkData: bookmark.data, options: options,
                relativeTo: nil, bookmarkDataIsStale: &isStale
            )
            return (url, isStale)
        } catch {
            throw FileVaultError.unavailable
        }
    }

    private static func makeBookmark(for url: URL) -> FileBookmark? {
        if let data = try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess]) {
            return FileBookmark(data: data, scoped: true)
        }
        return (try? url.bookmarkData(options: [.minimalBookmark])).map { FileBookmark(data: $0, scoped: false) }
    }

    private static func inspect(_ url: URL) throws -> stat {
        guard url.isFileURL, url.host?.isEmpty != false || url.host?.lowercased() == "localhost" else {
            throw FileVaultError.unsupportedFile
        }
        let values = try? url.resourceValues(forKeys: [
            .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey, .volumeIsLocalKey, .isAliasFileKey
        ])
        if values?.isUbiquitousItem == true {
            let status = values?.ubiquitousItemDownloadingStatus
            guard status == .current || status == .downloaded else { throw FileVaultError.cloudFileNotDownloaded }
        }
        guard values?.volumeIsLocal != false, values?.isAliasFile != true else { throw FileVaultError.unsupportedFile }
        guard let info = try? metadata(url) else { throw FileVaultError.unavailable }
        guard info.isRegular else { throw FileVaultError.unsupportedFile }
        guard access(url.path, R_OK) == 0 else { throw FileVaultError.unavailable }
        return info
    }

    static func createPrivateDirectory(_ url: URL, withIntermediateDirectories: Bool = false) throws {
        if try !exists(url) {
            do {
                try FileManager.default.createDirectory(
                    at: url, withIntermediateDirectories: withIntermediateDirectories,
                    attributes: [.posixPermissions: 0o700]
                )
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                // A concurrent launch may have created the directory first.
            }
        }
        try requirePrivateDirectory(url)
    }

    private static func requirePrivateDirectory(_ url: URL) throws {
        let info = try metadata(url)
        guard (info.st_mode & S_IFMT) == S_IFDIR, info.st_uid == geteuid(), (info.st_mode & 0o077) == 0 else {
            throw FileVaultError.stagingUnavailable
        }
    }

    static func exists(_ url: URL) throws -> Bool {
        do {
            _ = try metadata(url)
            return true
        } catch let error as POSIXError where error.code == .ENOENT {
            return false
        }
    }

    static func metadata(_ url: URL) throws -> stat {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        return info
    }

    private static func stagingError(_ code: Int32) -> FileVaultError {
        code == ENOSPC || code == EDQUOT ? .stagingFull : .stagingUnavailable
    }
}

extension stat {
    var isRegular: Bool { (st_mode & S_IFMT) == S_IFREG }
}
