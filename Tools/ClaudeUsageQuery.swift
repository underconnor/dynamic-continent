import Darwin
import Foundation

@main
private enum ClaudeUsageQuery {
    private enum QueryError: Error { case invalidResponse, cancelled }
    private enum Stage { case startup, commandSuggestion, usagePanel }

    static func main() {
        signal(SIGPIPE, SIG_IGN)
        #if CLAUDE_USAGE_QA
        guard CommandLine.arguments.count == 2 else { exit(EXIT_FAILURE) }
        let fixture = CommandLine.arguments[1]
        #else
        guard CommandLine.arguments.count == 1 else { exit(EXIT_FAILURE) }
        let fixture: String? = nil
        #endif
        let managed = readsLifetimeMarker()
        do {
            let response: ClaudeUsageResponse
            do {
                response = try query(managed: managed, fixture: fixture)
            } catch QueryError.cancelled {
                return
            } catch {
                response = .statusOnly(.unavailable)
            }
            try checkLifetime(managed)
            var encoded = try JSONEncoder().encode(response)
            guard encoded.count < 4_096 else { exit(EXIT_FAILURE) }
            encoded.append(10)
            try FileHandle.standardOutput.write(contentsOf: encoded)
        } catch QueryError.cancelled {
            return
        } catch {
            exit(EXIT_FAILURE)
        }
    }

    private static func query(managed: Bool, fixture: String?) throws -> ClaudeUsageResponse {
        guard let account = getpwuid(getuid())?.pointee, let accountHome = account.pw_dir, let accountName = account.pw_name else {
            throw QueryError.invalidResponse
        }
        let home = String(cString: accountHome)
        let user = String(cString: accountName)
        let candidates = fixture.map { [$0] }
            ?? [home + "/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        guard let executable = candidates.first(where: FileManager.default.isExecutableFile(atPath:)) else {
            return .statusOnly(.cliUnavailable)
        }
        let directory = try prepareWorkspace(home: home, fixture: fixture != nil)
        defer {
            if fixture != nil {
                _ = chdir("/")
                try? FileManager.default.removeItem(at: directory)
            }
        }
        var master: Int32 = -1
        var slave: Int32 = -1
        var size = winsize(ws_row: UInt16(ClaudeUsageTerminal.rows), ws_col: UInt16(ClaudeUsageTerminal.columns),
                           ws_xpixel: 0, ws_ypixel: 0)
        guard openpty(&master, &slave, nil, nil, &size) == 0 else { throw QueryError.invalidResponse }
        defer {
            if slave >= 0 { _ = close(slave) }
            _ = close(master)
        }
        try checkLifetime(managed)
        let child = try spawn(executable: executable, home: home, user: user, terminal: slave)
        defer { stopProcessGroup(ledBy: child) }
        _ = close(slave)
        slave = -1
        return try queryPanel(terminal: master, directory: directory.path, home: home, managed: managed)
    }

    private static func prepareWorkspace(home: String, fixture: Bool) throws -> URL {
        let files = FileManager.default
        let directory = fixture
            ? files.temporaryDirectory.appendingPathComponent("dc-claude-usage-\(UUID().uuidString)", isDirectory: true)
            : URL(fileURLWithPath: home, isDirectory: true)
                .appendingPathComponent("Library/Application Support/Dynamic Continent/Claude Usage", isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: !fixture, attributes: [.posixPermissions: 0o700])
        let realPath = directory.resolvingSymlinksInPath().standardizedFileURL.path
        guard fixture || realPath == directory.standardizedFileURL.path else { throw QueryError.invalidResponse }
        let handle = open(realPath, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard handle >= 0 else { throw QueryError.invalidResponse }
        defer { _ = close(handle) }
        var metadata = stat()
        guard fstat(handle, &metadata) == 0, metadata.st_uid == getuid(), metadata.st_mode & 0o077 == 0,
              fchdir(handle) == 0, try files.contentsOfDirectory(atPath: ".").isEmpty else {
            throw QueryError.invalidResponse
        }
        guard let enteredPath = getcwd(nil, 0) else { throw QueryError.invalidResponse }
        defer { free(enteredPath) }
        return URL(fileURLWithPath: String(cString: enteredPath), isDirectory: true)
    }

    private static func spawn(executable: String, home: String, user: String, terminal: Int32) throws -> pid_t {
        var actions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { throw QueryError.invalidResponse }
        defer { posix_spawn_file_actions_destroy(&actions) }
        var attributes: posix_spawnattr_t?
        guard posix_spawnattr_init(&attributes) == 0 else { throw QueryError.invalidResponse }
        defer { posix_spawnattr_destroy(&attributes) }
        let flags = Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT)
        guard posix_spawnattr_setpgroup(&attributes, 0) == 0, posix_spawnattr_setflags(&attributes, flags) == 0,
              posix_spawn_file_actions_adddup2(&actions, terminal, STDIN_FILENO) == 0,
              posix_spawn_file_actions_adddup2(&actions, terminal, STDOUT_FILENO) == 0,
              posix_spawn_file_actions_adddup2(&actions, terminal, STDERR_FILENO) == 0 else {
            throw QueryError.invalidResponse
        }
        let arguments = [executable, "--safe-mode", "--setting-sources", "", "--permission-mode", "plan",
                         "--tools", "", "--strict-mcp-config", "--mcp-config", #"{"mcpServers":{}}"#, "--ax-screen-reader"]
        // Claude Code needs its login name for native account access on macOS.
        let environment = ["HOME=\(home)", "USER=\(user)", "LOGNAME=\(user)",
                           "PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
                           "TERM=xterm-256color", "LANG=en_US.UTF-8", "TZ=UTC", "DISABLE_AUTOUPDATER=1"]
        var argv = arguments.map { $0.withCString { strdup($0) } }
        var env = environment.map { $0.withCString { strdup($0) } }
        defer {
            argv.forEach { free($0) }
            env.forEach { free($0) }
        }
        guard argv.allSatisfy({ $0 != nil }), env.allSatisfy({ $0 != nil }) else { throw QueryError.invalidResponse }
        argv.append(nil)
        env.append(nil)
        var child: pid_t = 0
        guard posix_spawn(&child, executable, &actions, &attributes, &argv, &env) == 0, child > 0 else {
            throw QueryError.invalidResponse
        }
        return child
    }

    private static func queryPanel(terminal: Int32, directory: String, home: String, managed: Bool) throws -> ClaudeUsageResponse {
        var descriptors = [pollfd(fd: terminal, events: Int16(POLLIN), revents: 0)]
        if managed { descriptors.append(pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)) }
        var transcript = Data()
        var buffer = [UInt8](repeating: 0, count: 4_096)
        let deadline = ProcessInfo.processInfo.systemUptime + 10.5
        var nextCheck = ProcessInfo.processInfo.systemUptime + 0.12
        var stage = Stage.startup
        var workspaceApproved = false
        var apiBilling = false
        var panelStart = 0
        var candidate: ClaudeUsageResponse?
        var cachedWindows: [ClaudeUsageWindow]?
        while ProcessInfo.processInfo.systemUptime < deadline {
            let ready = poll(&descriptors, nfds_t(descriptors.count), 80)
            if ready < 0 && errno == EINTR { continue }
            guard ready >= 0 else { throw QueryError.invalidResponse }
            if managed && descriptors[1].revents != 0 { throw QueryError.cancelled }
            if descriptors[0].revents != 0 {
                let count = read(terminal, &buffer, buffer.count)
                if count < 0 && errno == EINTR { continue }
                if count == 0 || (count < 0 && errno == EIO) { break }
                guard count > 0, transcript.count + count <= 64 * 1_024 else { throw QueryError.invalidResponse }
                transcript.append(contentsOf: buffer.prefix(count))
                nextCheck = ProcessInfo.processInfo.systemUptime + 0.12
            }
            guard ProcessInfo.processInfo.systemUptime >= nextCheck, !transcript.isEmpty else { continue }
            let lines = ClaudeUsageTerminal(String(decoding: transcript, as: UTF8.self)).textLines
            switch stage {
            case .startup:
                if lines.contains(where: { $0.contains("Not logged in · Run /login") || $0.contains("Select login method") }) {
                    return .statusOnly(.signedOut)
                }
                if !workspaceApproved, lines.contains(where: { $0.hasPrefix("Quick safety check:") }),
                   lines.contains("y. Yes, I trust this folder"), lines.contains("Enter y/n:"),
                   lines.contains(directory) || lines.contains("~" + directory.dropFirst(home.count)),
                   try FileManager.default.contentsOfDirectory(atPath: ".").isEmpty {
                    try send("y\r", to: terminal)
                    workspaceApproved = true
                } else if lines.contains(where: { $0.hasPrefix("Claude Code v") }),
                          lines.contains(where: { $0.hasPrefix("plan mode on") }) {
                    apiBilling = lines.contains { $0.contains("API Usage Billing") }
                    try send("/usage", to: terminal)
                    stage = .commandSuggestion
                }
            case .commandSuggestion:
                if lines.contains(where: {
                    $0.hasPrefix("/usage ") || $0.split(whereSeparator: \.isWhitespace) == ["$", "/usage"]
                }) {
                    try send("\r", to: terminal)
                    stage = .usagePanel
                    panelStart = transcript.count
                    nextCheck = ProcessInfo.processInfo.systemUptime + 0.35
                }
            case .usagePanel:
                // The interactive CLI can redraw its cache after displaying a loading
                // indicator. Wait for EOF or the query deadline before using its last screen.
                let response = readPanel(lines, updates: transcript.dropFirst(panelStart), apiBilling: apiBilling)
                if let response, response.status != .available { return response }
                if let quota = response?.quota {
                    if quota.refreshConfirmed != true { cachedWindows = quota.windows }
                    candidate = response
                }
                nextCheck = ProcessInfo.processInfo.systemUptime + 0.35
            }
        }
        if stage == .usagePanel {
            let lines = ClaudeUsageTerminal(String(decoding: transcript, as: UTF8.self)).textLines
            if let final = readPanel(lines, updates: transcript.dropFirst(panelStart), apiBilling: apiBilling) {
                guard let quota = final.quota, quota.windows == cachedWindows else { return final }
                candidate = final
            }
        }
        guard let quota = candidate?.quota else { return .statusOnly(.unavailable) }
        return .init(status: .available, quota: .init(observedAt: quota.observedAt, windows: quota.windows, refreshConfirmed: false))
    }

    private static func readPanel(_ lines: [String], updates: Data.SubSequence, apiBilling: Bool) -> ClaudeUsageResponse? {
        let text = String(decoding: updates, as: UTF8.self)
        let sawRequest = text.contains("Loading usage data") || text.contains("Refreshing…") || text.contains("Refreshing usage…")
        return ClaudeUsagePanel.read(lines, apiBilling: apiBilling, refreshConfirmed: sawRequest)
    }

    private static func send(_ keys: String, to terminal: Int32) throws {
        let bytes = Array(keys.utf8)
        guard bytes.withUnsafeBytes({ write(terminal, $0.baseAddress, $0.count) }) == bytes.count else {
            throw QueryError.invalidResponse
        }
    }

    private static func stopProcessGroup(ledBy child: pid_t) {
        _ = kill(-child, SIGTERM)
        usleep(100_000)
        _ = kill(-child, SIGKILL)
        while waitpid(child, nil, 0) < 0 && errno == EINTR {}
    }

    private static func readsLifetimeMarker() -> Bool {
        var metadata = stat()
        guard fstat(STDIN_FILENO, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFIFO else { return false }
        var descriptor = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        guard poll(&descriptor, 1, 0) == 1, descriptor.revents & Int16(POLLIN) != 0 else { return false }
        let marker = ClaudeUsageResponse.managedLifetimeMarker
        var bytes = [UInt8](repeating: 0, count: marker.count)
        return read(STDIN_FILENO, &bytes, bytes.count) == marker.count && Data(bytes) == marker
    }

    private static func checkLifetime(_ managed: Bool) throws {
        guard managed else { return }
        var descriptor = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        if poll(&descriptor, 1, 0) > 0 { throw QueryError.cancelled }
    }
}
