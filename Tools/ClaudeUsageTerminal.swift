import Foundation

// Claude Code's screen-reader mode uses plain text and ANSI line updates.
// Keep the current screen so a refresh can replace a previously rendered row.
struct ClaudeUsageTerminal {
    static let columns = 160
    static let rows = 40
    private static let tokens = try! NSRegularExpression(
        pattern: #"\x1B\[[0-?]*[ -/]*[@-~]|\x1B\][^\x07\x1B]*(?:\x07|\x1B\\)|\x1B.|[^\x1B\x00-\x1F\x7F]+|\r\n|[\r\n\x08]"#
    )

    private(set) var lines = [[Character]](repeating: [], count: rows)
    private var row = 0
    private var column = 0
    private var savedCursor = (0, 0)

    init(_ transcript: String) {
        let range = NSRange(transcript.startIndex..., in: transcript)
        for match in Self.tokens.matches(in: transcript, range: range) {
            guard let token = Range(match.range, in: transcript) else { continue }
            consume(transcript[token])
        }
    }

    var textLines: [String] { lines.map { String($0).trimmingCharacters(in: .whitespaces) } }

    private mutating func consume(_ token: Substring) {
        switch token {
        case "\r": column = 0
        case "\n", "\r\n":
            if token == "\r\n" { column = 0 }
            if row == Self.rows - 1 { lines.removeFirst(); lines.append([]) }
            else { row += 1 }
        case "\u{8}": column = max(0, column - 1)
        case "\u{1B}7": savedCursor = (row, column)
        case "\u{1B}8": (row, column) = savedCursor
        default:
            if token.hasPrefix("\u{1B}[") {
                control(token.dropFirst(2))
            } else if !token.hasPrefix("\u{1B}") {
                if lines[row].count < column {
                    lines[row].append(contentsOf: repeatElement(" ", count: column - lines[row].count))
                }
                for character in token.prefix(Self.columns - column) {
                    if column < lines[row].count { lines[row][column] = character }
                    else { lines[row].append(character) }
                    column += 1
                }
            }
        }
    }

    private mutating func control(_ sequence: Substring) {
        guard let command = sequence.last else { return }
        let fields = sequence.dropLast().split(separator: ";", omittingEmptySubsequences: false)
        let value = fields.first.flatMap { Int($0) } ?? 0
        let steps = max(1, min(value, Self.columns))
        switch command {
        case "A": row = max(0, row - steps)
        case "B": row = min(Self.rows - 1, row + steps)
        case "C": column = min(Self.columns - 1, column + steps)
        case "D": column = max(0, column - steps)
        case "G": column = steps - 1
        case "H", "f":
            row = min(Self.rows - 1, steps - 1)
            let target = fields.dropFirst().first.flatMap { Int($0) } ?? 1
            column = max(0, min(Self.columns - 1, max(1, target) - 1))
        case "J" where value == 2:
            lines = [[Character]](repeating: [], count: Self.rows)
        case "K" where value == 2:
            lines[row].removeAll(keepingCapacity: true)
        case "K" where value == 0:
            if column < lines[row].count { lines[row].removeLast(lines[row].count - column) }
        default: break
        }
    }
}

enum ClaudeUsagePanel {
    private static let percentage = try! NSRegularExpression(pattern: #"(?<![\d.])(\d{1,3}(?:\.\d{1,2})?)%\s+used\s*$"#)
    private static let modelScope = try! NSRegularExpression(pattern: #"^[A-Za-z0-9][A-Za-z0-9 .+-]{0,35}$"#)
    private static let resetLabel = try! NSRegularExpression(pattern: #"^[A-Za-z0-9][A-Za-z0-9 :.,()+/-]{0,79}$"#)
    private static let selectedUsageTab = try! NSRegularExpression(pattern: #"(?:^|\s)Usage\s*\(selected\)(?=\s|$)"#)

    static func read(_ rows: [String], now: Date = .now, apiBilling: Bool = false,
                     refreshConfirmed: Bool = false) -> ClaudeUsageResponse? {
        let tabRows = rows.filter { $0.split(whereSeparator: \.isWhitespace).contains("Settings") }
        let hasUsageTab = tabRows.contains { matches(selectedUsageTab, $0) }
        let legacyFooter = rows.contains("Esc to cancel") || rows.contains("r to retry · Esc to cancel")
        let hasLegacyPanel = legacyFooter && tabRows.contains { row in
            let tabs = row.split(whereSeparator: \.isWhitespace)
            return tabs.contains("Status") && tabs.contains("Usage") && !row.contains("(selected)")
        }
        guard hasUsageTab || hasLegacyPanel else { return nil }
        let showsCachedUsage = rows.contains { row in
            let notice = row.lowercased().replacingOccurrences(of: "’", with: "'")
            return notice.contains("last-known usage") || notice.contains("last known usage") ||
                notice.contains("cached usage") || notice.contains("usage data is stale") ||
                notice.contains("couldn't refresh") || notice.contains("could not refresh") ||
                notice.contains("failed to refresh usage") || notice.contains("unable to refresh usage")
        }
        if !showsCachedUsage,
           rows.contains(where: { $0.contains("Failed to load usage data") || $0.contains("Could not load usage") }) {
            return .statusOnly(.unavailable)
        }
        guard showsCachedUsage || !rows.contains(where: {
            $0.hasPrefix("Loading usage data") || $0.hasPrefix("Refreshing")
        }) else { return nil }
        var windows: [ClaudeUsageWindow] = []
        for index in rows.indices {
            guard let title = windowTitle(rows[index]) else { continue }
            var consumed: Double?
            var reset: String?
            for line in rows.dropFirst(index + 1).prefix(4) {
                if line.isEmpty || windowTitle(line) != nil { break }
                if let value = capture(percentage, in: line).flatMap(Double.init), (0...100).contains(value) {
                    consumed = value
                }
                if line.hasPrefix("Resets ") {
                    let value = line.dropFirst("Resets ".count).prefix { $0 != "·" }
                        .trimmingCharacters(in: .whitespaces)
                    if matches(resetLabel, value) { reset = value }
                }
            }
            guard let consumed else { continue }
            windows.append(.init(id: title.id, title: title.label, remainingFraction: (100 - consumed) / 100,
                                 resetsAt: reset.flatMap { resetDate($0, weekly: title.id != "five-hour", now: now) },
                                 resetDescription: reset))
        }
        if windows.isEmpty {
            if apiBilling || rows.contains(where: { $0.hasPrefix("No usage limits") }) {
                return .statusOnly(.noQuota)
            }
            return nil
        }
        let response = ClaudeUsageResponse(status: .available,
            quota: .init(observedAt: now, windows: windows, refreshConfirmed: refreshConfirmed && !showsCachedUsage))
        return response.isValid(at: now) ? response : .statusOnly(.unavailable)
    }

    private static func windowTitle(_ heading: String) -> (id: String, label: String)? {
        if heading == "Current session" { return ("five-hour", "5시간") }
        if heading == "Current week (all models)" || heading == "Current week" { return ("weekly", "주간 · 전체 모델") }
        let prefix = "Current week ("
        guard heading.hasPrefix(prefix), heading.hasSuffix(")") else { return nil }
        let scope = String(heading.dropFirst(prefix.count).dropLast())
        let model = scope.hasSuffix(" only") ? String(scope.dropLast(5)) : scope
        guard matches(modelScope, model) else { return nil }
        return ("weekly-\(model.lowercased())", "주간 · \(model)")
    }

    private static func matches(_ expression: NSRegularExpression, _ input: String) -> Bool {
        expression.firstMatch(in: input, range: NSRange(input.startIndex..., in: input)) != nil
    }

    private static func capture(_ expression: NSRegularExpression, in input: String) -> String? {
        guard let match = expression.firstMatch(in: input, range: NSRange(input.startIndex..., in: input)),
              let range = Range(match.range(at: 1), in: input) else { return nil }
        return String(input[range])
    }

    private static func resetDate(_ label: String, weekly: Bool, now: Date) -> Date? {
        guard label.hasSuffix(" (UTC)") else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.isLenient = false
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = formatter.timeZone
        let clock = String(label.dropLast(" (UTC)".count))
        let formats = weekly ? ["MMM d 'at' h:mma yyyy", "MMM d 'at' ha yyyy"] : ["h:mma", "ha"]
        let candidates: [String]
        if weekly {
            let year = calendar.component(.year, from: now)
            candidates = [year, year + 1].map { "\(clock) \($0)" }
        } else {
            formatter.defaultDate = calendar.startOfDay(for: now)
            candidates = [clock]
        }
        for candidate in candidates {
            for format in formats {
                formatter.dateFormat = format
                guard var date = formatter.date(from: candidate) else { continue }
                if !weekly, date.timeIntervalSince(now) < -120 {
                    guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: date) else { continue }
                    date = tomorrow
                }
                if (-120...(weekly ? 7 * 86_400 + 3_600 : 5 * 3_600 + 300)).contains(date.timeIntervalSince(now)) {
                    return date
                }
            }
        }
        return nil
    }
}
