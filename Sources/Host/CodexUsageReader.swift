import Darwin
import Foundation

struct CodexUsageWindow: Equatable, Sendable {
    let usedPercent: Double
    let resetsAt: Date?
    let isStale: Bool

    var remainingPercent: Double { 100 - usedPercent }
}

struct CodexUsageSnapshot: Equatable, Sendable {
    let fiveHour: CodexUsageWindow?
    let weekly: CodexUsageWindow?
    let observedAt: Date
    let warning: String?

    var isStale: Bool { fiveHour?.isStale == true || weekly?.isStale == true }

    func isStale(at now: Date) -> Bool {
        isStale || now.timeIntervalSince(observedAt) >= 1_800
            || [fiveHour, weekly].compactMap { $0?.resetsAt }.contains { $0 <= now }
    }
}

struct CodexUsageMeasurement: Equatable, Sendable {
    struct ReportedWindow: Decodable, Sendable {
        let usedPercent: Double
        let resetsAt: Int64?
    }

    private enum Duration: Int {
        case fiveHour = 300
        case weekly = 10_080
    }

    fileprivate struct Event: Decodable {
        struct Limits: Decodable {
            struct Window: Decodable {
                let usedPercent: Double
                let windowMinutes: Int
                let resetsAt: Int64?

                private enum CodingKeys: String, CodingKey {
                    case usedPercent = "used_percent"
                    case windowMinutes = "window_minutes"
                    case resetsAt = "resets_at"
                }

                init(from decoder: Decoder) throws {
                    let values = try decoder.container(keyedBy: CodingKeys.self)
                    usedPercent = try values.decode(Double.self, forKey: .usedPercent)
                    windowMinutes = try values.decode(Int.self, forKey: .windowMinutes)
                    resetsAt = try? values.decode(Int64.self, forKey: .resetsAt)
                }
            }

            let id: String?
            let primary: Window?
            let secondary: Window?

            private enum CodingKeys: String, CodingKey {
                case id = "limit_id"
                case primary, secondary
            }

            init(from decoder: Decoder) throws {
                let values = try decoder.container(keyedBy: CodingKeys.self)
                id = try values.decodeIfPresent(String.self, forKey: .id)
                primary = try? values.decode(Window.self, forKey: .primary)
                secondary = try? values.decode(Window.self, forKey: .secondary)
            }
        }

        let timestamp: String
        let limits: Limits

        private enum CodingKeys: String, CodingKey { case type, timestamp, payload }
        private enum PayloadKeys: String, CodingKey { case type, rateLimits = "rate_limits" }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            guard try values.decode(String.self, forKey: .type) == "event_msg" else { throw IgnoredEvent() }
            let payload = try values.nestedContainer(keyedBy: PayloadKeys.self, forKey: .payload)
            guard try payload.decode(String.self, forKey: .type) == "token_count" else { throw IgnoredEvent() }
            limits = try payload.decode(Limits.self, forKey: .rateLimits)
            timestamp = try values.decode(String.self, forKey: .timestamp)
        }

        private struct IgnoredEvent: Error {}
    }

    let observedAt: Date
    private let windows: [Duration: Window]
    fileprivate var hasWindows: Bool { !windows.isEmpty }

    private struct Window: Equatable, Sendable {
        let usedPercent: Double
        let resetsAt: Date?
    }

    fileprivate init(event: Event, observedAt: Date) {
        let windows = [event.limits.primary, event.limits.secondary].compactMap { $0 }
        func reportedWindow(for duration: Duration) -> ReportedWindow? {
            windows.first { $0.windowMinutes == duration.rawValue && (0...100).contains($0.usedPercent) }
                .map { ReportedWindow(usedPercent: $0.usedPercent, resetsAt: $0.resetsAt) }
        }
        self.init(observedAt: observedAt, fiveHour: reportedWindow(for: .fiveHour), weekly: reportedWindow(for: .weekly))
    }

    init(observedAt: Date, fiveHour: ReportedWindow?, weekly: ReportedWindow?) {
        self.observedAt = observedAt
        var windows: [Duration: Window] = [:]
        let reported: [(Duration, ReportedWindow?)] = [(.fiveHour, fiveHour), (.weekly, weekly)]
        for (duration, item) in reported {
            guard let item, (0...100).contains(item.usedPercent) else { continue }
            let reset = item.resetsAt.flatMap { seconds -> Date? in
                guard seconds > 0 else { return nil }
                let date = Date(timeIntervalSince1970: Double(seconds))
                let maximumOffset = TimeInterval(duration.rawValue) * 120
                return date.timeIntervalSince(observedAt) <= maximumOffset ? date : nil
            }
            windows[duration] = Window(usedPercent: item.usedPercent, resetsAt: reset)
        }
        self.windows = windows
    }

    func snapshot(at now: Date, warning: String? = nil) -> CodexUsageSnapshot? {
        func displayWindow(for duration: Duration) -> CodexUsageWindow? {
            guard let window = windows[duration] else { return nil }
            let stale = warning != nil || now.timeIntervalSince(observedAt) >= 30 * 60
                || window.resetsAt.map { $0 <= now } == true
            return CodexUsageWindow(usedPercent: window.usedPercent, resetsAt: window.resetsAt, isStale: stale)
        }

        let fiveHour = displayWindow(for: .fiveHour)
        let weekly = displayWindow(for: .weekly)
        guard fiveHour != nil || weekly != nil else { return nil }
        return CodexUsageSnapshot(fiveHour: fiveHour, weekly: weekly, observedAt: observedAt, warning: warning)
    }
}

actor CodexUsageReader {
    enum AccessError: Error { case bookmark, folder }

    private struct Candidate {
        let url: URL
        let modified: Date
        let byteCount: Int
    }

    private struct CachedRead {
        let modified: Date
        let byteCount: Int
        let measurement: CodexUsageMeasurement?
    }

    private let fractionalTimestamp = ISO8601DateFormatter()
    private let wholeTimestamp = ISO8601DateFormatter()
    private let decoder = JSONDecoder()
    private var cache: [URL: CachedRead] = [:]
    private static let maximumFiles = 24
    private static let maximumTailBytes = 1_048_576
    private static let maximumEventBytes = 65_536
    private static let markers = ["event_msg", "token_count", "rate_limits"].map { Data("\"\($0)\"".utf8) }

    init() {
        fractionalTimestamp.formatOptions.insert(.withFractionalSeconds)
    }

    func read(bookmark: Data) throws -> (measurement: CodexUsageMeasurement?, refreshedBookmark: Data?) {
        var stale = false
        guard let sessions = try? URL(resolvingBookmarkData: bookmark,
            options: [.withSecurityScope, .withoutUI, .withoutMounting],
            relativeTo: nil, bookmarkDataIsStale: &stale),
            sessions.startAccessingSecurityScopedResource() else { throw AccessError.bookmark }
        defer { sessions.stopAccessingSecurityScopedResource() }
        let measurement = try readSessions(in: sessions)
        let refreshedBookmark = stale ? try? Self.makeBookmark(for: sessions) : nil
        return (measurement, refreshedBookmark)
    }

    static func makeBookmark(for url: URL) throws -> Data {
        try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
            includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    func readSessions(in directory: URL, now: Date = .now) throws -> CodexUsageMeasurement? {
        let candidates = try candidateFiles(in: directory)
        var recentReads: [URL: CachedRead] = [:]
        var latest: CodexUsageMeasurement?
        for file in candidates {
            try Task.checkCancellation()
            let read: CachedRead
            if let previous = cache[file.url], previous.modified == file.modified, previous.byteCount == file.byteCount {
                read = previous
            } else {
                do {
                    let measurement = try newestEvent(in: file.url, now: now)
                    read = CachedRead(modified: file.modified, byteCount: file.byteCount, measurement: measurement)
                } catch {
                    continue
                }
            }
            recentReads[file.url] = read
            if let measurement = read.measurement,
               latest.map({ measurement.observedAt > $0.observedAt }) ?? true {
                latest = measurement
            }
        }
        cache = recentReads
        if !candidates.isEmpty && recentReads.isEmpty { throw AccessError.folder }
        return latest
    }

    private func candidateFiles(in directory: URL) throws -> [Candidate] {
        let folderKeys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        let fileKeys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        let manager = FileManager.default

        func folders(in parent: URL, digits: Int) throws -> [URL] {
            try manager.contentsOfDirectory(at: parent, includingPropertiesForKeys: Array(folderKeys), options: .skipsHiddenFiles)
                .filter { url in
                    let name = url.lastPathComponent.utf8
                    guard name.count == digits, name.allSatisfy({ (48...57).contains($0) }),
                          let values = try? url.resourceValues(forKeys: folderKeys) else { return false }
                    return values.isDirectory == true && values.isSymbolicLink == false
                }
                .sorted { $0.lastPathComponent > $1.lastPathComponent }
        }

        guard let years = try? folders(in: directory, digits: 4) else { throw AccessError.folder }
        var daysRemaining = 366
        var entriesRemaining = 8_192
        var files: [Candidate] = []
        yearLoop: for year in years.prefix(3) {
            guard let months = try? folders(in: year, digits: 2) else { continue }
            for month in months.prefix(12) {
                guard let days = try? folders(in: month, digits: 2) else { continue }
                for day in days.prefix(31) {
                    try Task.checkCancellation()
                    guard daysRemaining > 0 && entriesRemaining > 0 else { break yearLoop }
                    daysRemaining -= 1
                    guard let entries = manager.enumerator(at: day, includingPropertiesForKeys: Array(fileKeys),
                        options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]) else { continue }
                    for case let url as URL in entries {
                        guard entriesRemaining > 0 else { break yearLoop }
                        entriesRemaining -= 1
                        guard url.lastPathComponent.hasPrefix("rollout-"), url.pathExtension == "jsonl",
                              let values = try? url.resourceValues(forKeys: fileKeys),
                              values.isRegularFile == true, values.isSymbolicLink == false,
                              let modified = values.contentModificationDate, let bytes = values.fileSize else { continue }
                        files.append(Candidate(url: url, modified: modified, byteCount: bytes))
                    }
                }
            }
        }

        return Array(files.sorted { lhs, rhs in
            if lhs.modified == rhs.modified { return lhs.url.lastPathComponent > rhs.url.lastPathComponent }
            return lhs.modified > rhs.modified
        }.prefix(Self.maximumFiles))
    }

    private func newestEvent(in url: URL, now: Date) throws -> CodexUsageMeasurement? {
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { throw AccessError.folder }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw AccessError.folder }
        let size = try file.seekToEnd()
        let start = size > Self.maximumTailBytes ? size - UInt64(Self.maximumTailBytes) - 1 : 0
        let count = size - start
        try file.seek(toOffset: start)
        guard let bytes = try file.read(upToCount: Int(count)) else { return nil }

        // Codex appends complete LF-terminated records. A tail read may begin or end mid-record.
        let lines = bytes.split(separator: 0x0A, omittingEmptySubsequences: false)
        let complete = start == 0 ? lines.dropLast() : lines.dropFirst().dropLast()
        var latest: CodexUsageMeasurement?
        for line in complete.reversed() {
            guard line.count <= Self.maximumEventBytes,
                  Self.markers.allSatisfy({ line.range(of: $0) != nil }),
                  let event = try? decoder.decode(CodexUsageMeasurement.Event.self, from: line),
                  event.limits.id == "codex" || event.limits.id == nil,
                  let observed = fractionalTimestamp.date(from: event.timestamp) ?? wholeTimestamp.date(from: event.timestamp),
                  observed.timeIntervalSince(now) < 5 * 60,
                  latest.map({ observed > $0.observedAt }) ?? true else { continue }
            let measurement = CodexUsageMeasurement(event: event, observedAt: observed)
            if measurement.hasWindows { latest = measurement }
        }
        return latest
    }
}
