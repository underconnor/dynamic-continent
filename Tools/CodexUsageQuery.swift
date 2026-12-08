// The optional quota worker runs one protocol operation after
// initialization reads the current account's Codex rate-limit windows.
import Darwin
import Foundation

private enum QueryError: Error { case unavailable, invalidResponse, cliUnavailable, signedOut, cancelled }

private struct Limit: Decodable {
    let usedPercent: Double
    let windowDurationMins: Int?
    let resetsAt: Int64?
}

private struct Bucket: Decodable {
    let limitId: String?
    let primary: Limit?
    let secondary: Limit?

    private enum CodingKeys: String, CodingKey { case limitId, primary, secondary }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        limitId = try fields.decodeIfPresent(String.self, forKey: .limitId)
        primary = try? fields.decode(Limit.self, forKey: .primary)
        secondary = try? fields.decode(Limit.self, forKey: .secondary)
    }

    func window(minutes: Int) -> Window? {
        [primary, secondary].compactMap { $0 }.first {
            $0.windowDurationMins == minutes && (0...100).contains($0.usedPercent)
        }.map { Window(usedPercent: $0.usedPercent, resetsAt: $0.resetsAt) }
    }
}

private struct RPCResult: Decodable {
    let namedCodex: Bucket?
    let legacy: Bucket?

    private enum CodingKeys: String, CodingKey { case rateLimits, rateLimitsByLimitId }
    private enum BucketKeys: String, CodingKey { case codex }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let buckets = try? fields.nestedContainer(keyedBy: BucketKeys.self, forKey: .rateLimitsByLimitId)
        namedCodex = try? buckets?.decode(Bucket.self, forKey: .codex)
        legacy = try? fields.decode(Bucket.self, forKey: .rateLimits)
    }

    func summary(observedAt: Int64) -> Summary {
        let buckets = [namedCodex, legacy].compactMap { $0 }.filter { $0.limitId == nil || $0.limitId == "codex" }
        for bucket in buckets {
            let fiveHour = bucket.window(minutes: 300)
            let weekly = bucket.window(minutes: 10_080)
            if fiveHour != nil || weekly != nil {
                return Summary(observedAt: observedAt, fiveHour: fiveHour, weekly: weekly)
            }
        }
        return Summary(observedAt: observedAt, fiveHour: nil, weekly: nil)
    }
}

private struct Window: Encodable {
    let usedPercent: Double
    let resetsAt: Int64?
}

private struct Summary: Encodable {
    let observedAt: Int64
    let fiveHour: Window?
    let weekly: Window?
}

private struct QueryLifetime {
    private let managed: Bool

    init() {
        var metadata = stat()
        var descriptor = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        guard fstat(STDIN_FILENO, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFIFO,
              poll(&descriptor, 1, 0) == 1, descriptor.revents & Int16(POLLIN) != 0 else {
            managed = false
            return
        }
        let marker = Array("dynamic-continent-usage-v1\n".utf8)
        var bytes = [UInt8](repeating: 0, count: marker.count)
        managed = read(STDIN_FILENO, &bytes, bytes.count) == bytes.count && bytes == marker
    }

    func check() throws {
        guard managed else { return }
        var descriptor = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        if poll(&descriptor, 1, 0) > 0 { throw QueryError.cancelled }
    }

    func pollOutput(_ output: Int32, timeout: Int32) throws -> Int32 {
        var descriptors = [pollfd(fd: output, events: Int16(POLLIN), revents: 0)]
        if managed { descriptors.append(pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)) }
        let result = poll(&descriptors, nfds_t(descriptors.count), timeout)
        if managed && descriptors[1].revents != 0 { throw QueryError.cancelled }
        return result
    }
}

private struct Responses {
    let fd: Int32
    let deadline: TimeInterval
    let lifetime: QueryLifetime
    private var bytes = Data()
    private var total = 0

    init(fd: Int32, lifetime: QueryLifetime) {
        self.fd = fd
        self.lifetime = lifetime
        deadline = ProcessInfo.processInfo.systemUptime + 10
    }

    mutating func result(for id: Int) throws -> Data {
        while true {
            if let end = bytes.firstIndex(of: 10) {
                let line = Data(bytes[..<end])
                bytes.removeSubrange(...end)
                guard let envelope = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                      envelope["id"] as? Int == id else { continue }
                if id == 2, let error = envelope["error"] as? [String: Any],
                   error["code"] as? Int == -32600,
                   error["message"] as? String == "codex account authentication required to read rate limits" {
                    throw QueryError.signedOut
                }
                guard let result = envelope["result"] as? [String: Any] else { throw QueryError.unavailable }
                return try JSONSerialization.data(withJSONObject: result)
            }
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0, total < 256 * 1024 else { throw QueryError.invalidResponse }
            let polled = try lifetime.pollOutput(fd, timeout: Int32(ceil(remaining * 1000)))
            if polled < 0 && errno == EINTR { continue }
            guard polled > 0 else { throw QueryError.unavailable }
            var chunk = [UInt8](repeating: 0, count: 4096)
            let count = read(fd, &chunk, chunk.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { throw QueryError.unavailable }
            bytes.append(contentsOf: chunk.prefix(count))
            total += count
        }
    }
}

private func query(lifetime: QueryLifetime) throws -> Summary {
    let fm = FileManager.default
    #if CODEX_USAGE_QA
    guard CommandLine.arguments.count == 2 else { throw QueryError.unavailable }
    let candidates = [CommandLine.arguments[1]]
    #else
    guard CommandLine.arguments.count == 1 else { throw QueryError.unavailable }
    let candidates = [
        fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/codex").path,
        "/opt/homebrew/bin/codex", "/usr/local/bin/codex", "/Applications/Codex.app/Contents/Resources/codex"
    ]
    #endif
    guard let executable = candidates.first(where: fm.isExecutableFile(atPath:)) else { throw QueryError.cliUnavailable }
    let input = Pipe(), output = Pipe()
    try lifetime.check()
    let child = try spawnAppServer(executable: executable, directory: fm.temporaryDirectory,
                                   input: input.fileHandleForReading, output: output.fileHandleForWriting)
    defer {
        try? input.fileHandleForWriting.close()
        _ = kill(-child, SIGTERM)
        usleep(100_000)
        _ = kill(-child, SIGKILL)
        while waitpid(child, nil, 0) < 0 && errno == EINTR {}
    }
    try input.fileHandleForReading.close()
    try output.fileHandleForWriting.close()
    func send(_ line: String) throws {
        try lifetime.check()
        try input.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8))
    }
    var replies = Responses(fd: output.fileHandleForReading.fileDescriptor, lifetime: lifetime)
    try send(#"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"dynamic_continent_usage","version":"1"}}}"#)
    _ = try replies.result(for: 1)
    try send(#"{"method":"initialized","params":{}}"#)
    try send(#"{"id":2,"method":"account/rateLimits/read","params":{}}"#)
    let result = try JSONDecoder().decode(RPCResult.self, from: replies.result(for: 2))
    return result.summary(observedAt: Int64(Date().timeIntervalSince1970))
}

private func spawnAppServer(executable: String, directory: URL, input: FileHandle, output: FileHandle) throws -> pid_t {
    var actions: posix_spawn_file_actions_t?
    guard posix_spawn_file_actions_init(&actions) == 0 else { throw QueryError.unavailable }
    defer { posix_spawn_file_actions_destroy(&actions) }
    var attributes: posix_spawnattr_t?
    guard posix_spawnattr_init(&attributes) == 0 else { throw QueryError.unavailable }
    defer { posix_spawnattr_destroy(&attributes) }
    let flags = Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT)
    guard chdir(directory.path) == 0,
          posix_spawnattr_setpgroup(&attributes, 0) == 0, posix_spawnattr_setflags(&attributes, flags) == 0,
          posix_spawn_file_actions_adddup2(&actions, input.fileDescriptor, STDIN_FILENO) == 0,
          posix_spawn_file_actions_adddup2(&actions, output.fileDescriptor, STDOUT_FILENO) == 0,
          posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0) == 0
    else { throw QueryError.unavailable }
    var argv = [executable, "app-server", "--listen", "stdio://"].map { $0.withCString { strdup($0) } }
    var environment = ProcessInfo.processInfo.environment.map { "\($0.key)=\($0.value)".withCString { strdup($0) } }
    defer {
        argv.forEach { free($0) }
        environment.forEach { free($0) }
    }
    guard argv.allSatisfy({ $0 != nil }), environment.allSatisfy({ $0 != nil }) else { throw QueryError.unavailable }
    argv.append(nil)
    environment.append(nil)
    var child: pid_t = 0
    guard posix_spawn(&child, executable, &actions, &attributes, &argv, &environment) == 0, child > 0
    else { throw QueryError.unavailable }
    return child
}

signal(SIGPIPE, SIG_IGN)
private let lifetime = QueryLifetime()
do {
    var bytes = try JSONEncoder().encode(query(lifetime: lifetime))
    try lifetime.check()
    bytes.append(10)
    try FileHandle.standardOutput.write(contentsOf: bytes)
} catch QueryError.cancelled {
    exit(EXIT_SUCCESS)
} catch QueryError.signedOut {
    guard (try? lifetime.check()) != nil else { exit(EXIT_SUCCESS) }
    let timestamp = Int64(Date().timeIntervalSince1970)
    FileHandle.standardOutput.write(Data("{\"observedAt\":\(timestamp),\"requiresSignIn\":true}\n".utf8))
} catch QueryError.cliUnavailable {
    guard (try? lifetime.check()) != nil else { exit(EXIT_SUCCESS) }
    let timestamp = Int64(Date().timeIntervalSince1970)
    FileHandle.standardOutput.write(Data("{\"observedAt\":\(timestamp),\"cliUnavailable\":true}\n".utf8))
} catch {
    exit(EXIT_FAILURE)
}
