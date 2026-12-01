// This user script runs only the CLI's built-in account usage command.
import Darwin
import Foundation

private enum QueryError: Error { case invalidResponse, timeout, cancelled }

private struct AntigravityCLISettings: Decodable {
    let disableSlashCommands: Bool?
}

@main
private enum AntigravityUsageQuery {
    static func main() {
        signal(SIGPIPE, SIG_IGN)
        #if ANTIGRAVITY_USAGE_QA
        guard CommandLine.arguments.count == 2 else { exit(EXIT_FAILURE) }
        let fixtureExecutable: String? = CommandLine.arguments[1]
        #else
        guard CommandLine.arguments.count == 1 else { exit(EXIT_FAILURE) }
        let fixtureExecutable: String? = nil
        #endif
        let managed = readsLifetimeMarker()
        do {
            let response: AntigravityUsageResponse
            do {
                response = try query(managed: managed, fixtureExecutable: fixtureExecutable)
            } catch QueryError.cancelled {
                return
            } catch {
                response = .statusOnly(.unavailable)
            }
            try checkLifetime(managed)
            var encoded = try JSONEncoder().encode(response)
            guard encoded.count < 8_192 else { exit(EXIT_FAILURE) }
            encoded.append(10)
            try FileHandle.standardOutput.write(contentsOf: encoded)
        } catch QueryError.cancelled {
            return
        } catch {
            exit(EXIT_FAILURE)
        }
    }

    private static func query(managed: Bool, fixtureExecutable: String?) throws -> AntigravityUsageResponse {
        let files = FileManager.default
        guard let directory = getpwuid(getuid())?.pointee.pw_dir else { throw QueryError.invalidResponse }
        let loginHome = String(cString: directory)
        #if ANTIGRAVITY_USAGE_QA
        let home = ProcessInfo.processInfo.environment["HOME"] ?? FileManager.default.temporaryDirectory.path
        #else
        let home = loginHome
        #endif
        let candidates = fixtureExecutable.map { [$0] }
            ?? [loginHome + "/.local/bin/agy", "/opt/homebrew/bin/agy", "/usr/local/bin/agy"]
        guard let executable = candidates.first(where: files.isExecutableFile(atPath:)) else {
            return .statusOnly(.cliUnavailable)
        }
        guard try slashCommandsEnabled(in: home) else { return .statusOnly(.unavailable) }

        let work = files.temporaryDirectory.appendingPathComponent("dc-agy-usage-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer {
            _ = chdir("/")
            try? files.removeItem(at: work)
        }
        guard chdir(work.path) == 0 else { throw QueryError.invalidResponse }
        let output = Pipe(), diagnostics = Pipe()
        // Use the CLI's built-in /usage dispatcher and leave the user's preferences intact.
        let arguments = ["-p", "/usage", "--output-format", "json", "--mode", "plan",
                         "--print-timeout", "8s", "--log-file", work.appendingPathComponent("cli.log").path]
        try checkLifetime(managed)
        let child = try spawn(executable: executable, arguments: arguments, home: home,
                              stdout: output.fileHandleForWriting, stderr: diagnostics.fileHandleForWriting)
        var ownsChild = true
        defer {
            if ownsChild { stopProcessGroup(ledBy: child) }
        }
        try output.fileHandleForWriting.close()
        try diagnostics.fileHandleForWriting.close()

        let deadline = ProcessInfo.processInfo.systemUptime + 9
        let captured = try capture(output: output, diagnostics: diagnostics, managed: managed, deadline: deadline)
        var status: Int32 = 0
        while true {
            try checkLifetime(managed)
            let exited = waitpid(child, &status, WNOHANG)
            if exited == child {
                ownsChild = false
                break
            }
            if exited < 0 && errno != EINTR {
                if errno == ECHILD { ownsChild = false }
                throw QueryError.invalidResponse
            }
            guard ProcessInfo.processInfo.systemUptime < deadline else { throw QueryError.timeout }
            usleep(10_000)
        }
        let exitCode = status & 0x7f == 0 ? (status >> 8) & 0xff : EXIT_FAILURE
        return AntigravityUsageResponse.fromCLI(stdout: captured[0], stderr: captured[1], exitCode: exitCode)
    }

    private static func slashCommandsEnabled(in home: String) throws -> Bool {
        let file = URL(fileURLWithPath: home).appendingPathComponent(".gemini/antigravity-cli/settings.json")
        do {
            let settings = try JSONDecoder().decode(AntigravityCLISettings.self, from: Data(contentsOf: file))
            return settings.disableSlashCommands != true
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return true // The documented default for an absent setting is enabled.
        }
    }

    private static func spawn(executable: String, arguments: [String], home: String,
                              stdout: FileHandle, stderr: FileHandle) throws -> pid_t {
        var actions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { throw QueryError.invalidResponse }
        defer { posix_spawn_file_actions_destroy(&actions) }
        var attributes: posix_spawnattr_t?
        guard posix_spawnattr_init(&attributes) == 0 else { throw QueryError.invalidResponse }
        defer { posix_spawnattr_destroy(&attributes) }

        let flags = Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT)
        guard posix_spawnattr_setpgroup(&attributes, 0) == 0,
              posix_spawnattr_setflags(&attributes, flags) == 0,
              posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0) == 0,
              posix_spawn_file_actions_adddup2(&actions, stdout.fileDescriptor, STDOUT_FILENO) == 0,
              posix_spawn_file_actions_adddup2(&actions, stderr.fileDescriptor, STDERR_FILENO) == 0
        else { throw QueryError.invalidResponse }
        var argv = ([executable] + arguments).map { $0.withCString { strdup($0) } }
        let environment = ["HOME=\(home)", "PATH=/usr/bin:/bin:/usr/sbin:/sbin", "TERM=dumb"]
        var env = environment.map { $0.withCString { strdup($0) } }
        defer {
            argv.forEach { free($0) }
            env.forEach { free($0) }
        }
        guard argv.allSatisfy({ $0 != nil }), env.allSatisfy({ $0 != nil }) else { throw QueryError.invalidResponse }
        argv.append(nil)
        env.append(nil)
        var child: pid_t = 0
        guard posix_spawn(&child, executable, &actions, &attributes, &argv, &env) == 0, child > 0
        else { throw QueryError.invalidResponse }
        return child
    }

    private static func stopProcessGroup(ledBy child: pid_t) {
        // The unreaped child holds its PID until both group signals are sent. The
        // new group contains only this query and descendants that inherit it.
        _ = kill(-child, SIGTERM)
        if getpgid(child) != child { _ = kill(child, SIGTERM) }
        usleep(100_000)
        _ = kill(-child, SIGKILL)
        if getpgid(child) != child { _ = kill(child, SIGKILL) }
        while waitpid(child, nil, 0) < 0 && errno == EINTR {}
    }

    private static func readsLifetimeMarker() -> Bool {
        // Direct invocations have no control stream. Only a nonblocking, exact marker
        // on standard input opts into treating its lifetime as that of the host.
        var metadata = stat()
        guard fstat(STDIN_FILENO, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFIFO else { return false }
        var descriptor = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        guard poll(&descriptor, 1, 0) == 1, descriptor.revents & Int16(POLLIN) != 0 else { return false }
        let marker = AntigravityUsageResponse.managedLifetimeMarker
        var bytes = [UInt8](repeating: 0, count: marker.count)
        return read(STDIN_FILENO, &bytes, bytes.count) == marker.count && Data(bytes) == marker
    }

    private static func checkLifetime(_ managed: Bool) throws {
        guard managed else { return }
        var descriptor = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        if poll(&descriptor, 1, 0) > 0 { throw QueryError.cancelled }
    }

    private static func capture(output: Pipe, diagnostics: Pipe, managed: Bool, deadline: TimeInterval) throws -> [Data] {
        var descriptors = [output, diagnostics].map {
            pollfd(fd: $0.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
        }
        if managed { descriptors.append(pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)) }
        var captured = [Data(), Data()]
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while descriptors[0].fd >= 0 || descriptors[1].fd >= 0 {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { throw QueryError.timeout }
            let ready = poll(&descriptors, nfds_t(descriptors.count), Int32(ceil(remaining * 1_000)))
            if ready < 0 && errno == EINTR { continue }
            guard ready > 0 else { throw QueryError.timeout }
            if managed && descriptors[2].revents != 0 { throw QueryError.cancelled }
            for index in captured.indices where descriptors[index].revents != 0 {
                let count = read(descriptors[index].fd, &buffer, buffer.count)
                if count < 0 && errno == EINTR { continue }
                guard count >= 0, captured[index].count + count <= 64 * 1_024 else { throw QueryError.invalidResponse }
                if count == 0 { descriptors[index].fd = -1 }
                else { captured[index].append(contentsOf: buffer.prefix(count)) }
            }
        }
        return captured
    }
}
