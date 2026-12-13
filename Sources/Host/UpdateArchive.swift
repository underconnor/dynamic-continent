import Darwin
import Foundation
import zlib

/// Extracts the package format produced by the release builder. All writes are
/// to ordinary files in a new private directory, with no archive-supplied links.
enum UpdateArchive {
    private static let bundleName = "Dynamic Continent.app"
    private static let maximumExpandedSize = 256 * 1024 * 1024

    struct FileSeal: Equatable {
        let size: Int
        let sha256: String
        let mode: Int
    }

    struct Seal {
        fileprivate var files: [String: FileSeal] = [:]
        fileprivate var directories: Set<String> = []

        /// Verify the entire open tree against the extracted, authenticated ZIP.
        /// Each child is opened relative to its already-open parent without links.
        func verify(in descriptor: Int32) throws {
            var root = stat()
            guard fstat(descriptor, &root) == 0, root.st_mode & 0o7777 == 0o755 else {
                throw UpdateFailure.authentication
            }
            var remaining = self
            try remaining.checkDirectory(descriptor, prefix: "", device: root.st_dev)
            guard remaining.files.isEmpty, remaining.directories.isEmpty else { throw UpdateFailure.authentication }
        }

        private mutating func checkDirectory(_ parent: Int32, prefix: String, device: dev_t) throws {
            let scan = openat(parent, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
            guard scan >= 0 else { throw UpdateFailure.authentication }
            guard let entries = fdopendir(scan) else {
                close(scan)
                throw UpdateFailure.authentication
            }
            defer { closedir(entries) }
            while true {
                errno = 0
                guard let entry = readdir(entries) else {
                    guard errno == 0 else { throw UpdateFailure.authentication }
                    return
                }
                guard let name = withUnsafePointer(to: &entry.pointee.d_name, {
                    $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) {
                        String(validatingCString: $0)
                    }
                }) else { throw UpdateFailure.authentication }
                if name == "." || name == ".." { continue }
                let child = prefix + name
                let descriptor = openat(parent, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
                guard descriptor >= 0 else { throw UpdateFailure.authentication }
                defer { close(descriptor) }
                var current = stat()
                guard fstat(descriptor, &current) == 0, current.st_dev == device else { throw UpdateFailure.authentication }
                if current.st_mode & S_IFMT == S_IFDIR {
                    guard current.st_mode & 0o7777 == 0o755,
                          directories.remove(child) != nil else { throw UpdateFailure.authentication }
                    try checkDirectory(descriptor, prefix: child + "/", device: device)
                } else {
                    guard let expected = files.removeValue(forKey: child),
                          current.st_mode & S_IFMT == S_IFREG, current.st_nlink == 1,
                          current.st_size == expected.size, Int(current.st_mode & 0o7777) == expected.mode else {
                        throw UpdateFailure.authentication
                    }
                    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
                    let actual = try handle.read(upToCount: expected.size + 1) ?? Data()
                    guard actual.count == expected.size, AppDistributionAPI.digest(actual) == expected.sha256 else {
                        throw UpdateFailure.authentication
                    }
                }
            }
        }
    }

    struct Extraction {
        let url: URL
        let seal: Seal
    }

    static func extract(_ archive: Data, into directory: URL) throws -> URL {
        try extractSealed(archive, into: directory).url
    }

    static func extractSealed(_ archive: Data, into directory: URL, stageDescriptor: Int32? = nil) throws -> Extraction {
        guard archive.count >= 22 else { throw UpdateFailure.archive }
        let end = archive.count - 22
        let entries = archive.word(at: end + 10)
        let central = archive.dword(at: end + 16)
        guard archive.dword(at: end) == 0x06054b50, archive.word(at: end + 4) == 0,
              archive.word(at: end + 6) == 0, archive.word(at: end + 8) == entries,
              archive.word(at: end + 20) == 0, (1...4096).contains(entries),
              central <= end, archive.dword(at: end + 12) == end - central else {
            throw UpdateFailure.archive
        }

        var index = central
        var names = Set<String>()
        var localRecords: [Range<Int>] = []
        var totalSize = 0
        var seal = Seal()
        let root = stageDescriptor.map { openat($0, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC) }
            ?? open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard root >= 0 else { throw UpdateFailure.archive }
        defer { close(root) }
        var created: [String: DirectoryIdentity] = [:]
        for _ in 0..<entries {
            guard end - index >= 46, archive.dword(at: index) == 0x02014b50 else { throw UpdateFailure.archive }
            let flags = archive.word(at: index + 8)
            let method = archive.word(at: index + 10)
            let expectedCRC = archive.dword(at: index + 16)
            let compressed = archive.dword(at: index + 20)
            let expanded = archive.dword(at: index + 24)
            let nameSize = archive.word(at: index + 28)
            let extraSize = archive.word(at: index + 30)
            let commentSize = archive.word(at: index + 32)
            let mode = archive.dword(at: index + 38) >> 16
            let local = archive.dword(at: index + 42)
            let next = index + 46 + nameSize + extraSize + commentSize
            guard next <= end, archive.bytesMatchLimit(at: local, count: 30, limit: central),
                  (flags & ~0x080e) == 0, (method == 0 || method == 8),
                  archive.word(at: index + 34) == 0,
                  archive.dword(at: local) == 0x04034b50,
                  archive.word(at: local + 6) == flags, archive.word(at: local + 8) == method,
                  archive.word(at: local + 26) == nameSize, nameSize > 0 else {
                throw UpdateFailure.archive
            }

            let start = local + 30 + nameSize + archive.word(at: local + 28)
            guard archive.bytesMatchLimit(at: start, count: compressed, limit: central),
                  expanded <= maximumExpandedSize - totalSize else { throw UpdateFailure.archive }
            let nameBytes = archive[(index + 46)..<(index + 46 + nameSize)]
            guard nameBytes == archive[(local + 30)..<(local + 30 + nameSize)],
                  let name = String(bytes: nameBytes, encoding: .utf8) else { throw UpdateFailure.archive }
            let isDirectory = name.hasSuffix("/")
            let path = isDirectory ? String(name.dropLast()) : name
            let parts = path.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.first.map(String.init) == bundleName, isDirectory || parts.count > 1,
                  parts.allSatisfy(isSafeComponent),
                  names.insert(path.precomposedStringWithCanonicalMapping.lowercased()).inserted else {
                throw UpdateFailure.archive
            }

            let record = local..<(start + compressed)
            guard !localRecords.contains(where: { $0.overlaps(record) }) else { throw UpdateFailure.archive }
            localRecords.append(record)
            totalSize += expanded
            index = next

            let type = mode & 0o170000
            let levels = parts.dropFirst()
            for end in 1..<(levels.count + 1) where isDirectory || end < levels.count {
                seal.directories.insert(levels.prefix(end).joined(separator: "/"))
            }
            if isDirectory {
                guard type == 0o040000, expanded == 0, compressed == 0 else { throw UpdateFailure.archive }
                let descriptor = try openDirectories(parts[...], from: root, created: &created)
                close(descriptor)
            } else {
                guard type == 0o100000 else { throw UpdateFailure.archive }
                let data = try decode(archive[start..<(start + compressed)], method: method, expanded: expanded)
                let checksum = data.withUnsafeBytes { crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt($0.count)) }
                guard checksum == expectedCRC else { throw UpdateFailure.archive }
                let mode = mode & 0o111 == 0 ? 0o644 : 0o755
                let parent = try openDirectories(parts.dropLast(), from: root, created: &created)
                defer { close(parent) }
                let descriptor = openat(parent, String(parts.last!), O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
                guard descriptor >= 0 else { throw UpdateFailure.archive }
                defer { close(descriptor) }
                let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
                try handle.write(contentsOf: data)
                guard fchmod(descriptor, mode_t(mode)) == 0 else { throw UpdateFailure.archive }
                let relative = levels.joined(separator: "/")
                seal.files[relative] = FileSeal(size: data.count, sha256: AppDistributionAPI.digest(data), mode: mode)
            }
        }
        guard index == end, names.contains("\(bundleName.lowercased())/contents/info.plist") else {
            throw UpdateFailure.archive
        }
        return Extraction(url: directory.appendingPathComponent(bundleName, isDirectory: true), seal: seal)
    }

    private struct DirectoryIdentity: Equatable {
        let device: dev_t
        let inode: ino_t
    }

    private static func openDirectories(_ components: ArraySlice<Substring>, from root: Int32,
                                        created: inout [String: DirectoryIdentity]) throws -> Int32 {
        var parent = dup(root)
        guard parent >= 0 else { throw UpdateFailure.archive }
        var path = ""
        do {
            for component in components {
                let name = String(component)
                path += "/" + name
                let expected = created[path]
                if expected == nil, mkdirat(parent, name, 0o755) != 0 { throw UpdateFailure.archive }
                let child = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard child >= 0 else { throw UpdateFailure.archive }
                close(parent)
                parent = child
                var details = stat()
                guard fstat(child, &details) == 0 else { throw UpdateFailure.archive }
                let identity = DirectoryIdentity(device: details.st_dev, inode: details.st_ino)
                if let expected {
                    guard identity == expected else { throw UpdateFailure.archive }
                } else {
                    guard fchmod(child, 0o755) == 0 else { throw UpdateFailure.archive }
                    created[path] = identity
                }
            }
            return parent
        } catch {
            close(parent)
            throw error
        }
    }

    private static func isSafeComponent(_ name: Substring) -> Bool {
        !name.isEmpty && name != "." && name != ".." && name != "__MACOSX"
            && !name.hasPrefix("._") && !name.contains("\\") && !name.contains(":")
            && name.utf8.allSatisfy { $0 >= 32 && $0 != 127 }
    }

    private static func decode(_ input: Data, method: Int, expanded: Int) throws -> Data {
        if method == 0 {
            guard input.count == expanded else { throw UpdateFailure.archive }
            return input
        }
        var stream = z_stream()
        guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw UpdateFailure.archive
        }
        defer { inflateEnd(&stream) }

        // Keep one output byte available for a deflated empty entry.
        var output = Data(count: max(expanded, 1))
        let result = input.withUnsafeBytes { source in
            output.withUnsafeMutableBytes { destination in
                stream.next_in = UnsafeMutablePointer(mutating: source.bindMemory(to: Bytef.self).baseAddress)
                stream.avail_in = uInt(source.count)
                stream.next_out = destination.bindMemory(to: Bytef.self).baseAddress
                stream.avail_out = uInt(destination.count)
                return inflate(&stream, Z_FINISH)
            }
        }
        guard result == Z_STREAM_END, stream.total_in == input.count, stream.total_out == expanded else {
            throw UpdateFailure.archive
        }
        return expanded == 0 ? Data() : output
    }
}

private extension Data {
    func word(at offset: Int) -> Int {
        Int(self[offset]) | Int(self[offset + 1]) << 8
    }
    func dword(at offset: Int) -> Int {
        word(at: offset) | word(at: offset + 2) << 16
    }
    func bytesMatchLimit(at offset: Int, count: Int, limit: Int) -> Bool {
        offset <= limit && count <= limit - offset
    }
}
