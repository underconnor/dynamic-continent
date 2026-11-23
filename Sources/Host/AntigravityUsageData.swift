import Foundation

struct AntigravityQuota: Codable, Equatable, Sendable {
    struct Group: Codable, Equatable, Sendable {
        let name: String
        let windows: [Window]
    }

    struct Window: Codable, Equatable, Sendable {
        let name: String
        let remainingFraction: Double
        let resetsAt: Date
    }

    let observedAt: Date
    let groups: [Group]

    func isStale(at now: Date) -> Bool {
        now.timeIntervalSince(observedAt) > 300
            || groups.contains { $0.windows.contains { $0.resetsAt <= now } }
    }
}

struct AntigravityUsageResponse: Codable, Equatable, Sendable {
    static let managedLifetimeMarker = Data("dynamic-continent-usage-v1\n".utf8)

    enum Status: String, Codable, Sendable {
        case available, signedOut, noQuota, cliUnavailable, unavailable
    }

    let status: Status
    let quota: AntigravityQuota?

    private struct CLIResult: Decodable {
        let status: String
        let error: String?
        let numTurns: Int
        let usage: [String: Int]
        let command: Command?

        struct Command: Decodable {
            let name: String
            let data: Report
        }

        struct Report: Decodable {
            let groups: [Group]
        }

        struct Group: Decodable {
            let name: String
            let buckets: [Bucket]
        }

        struct Bucket: Decodable {
            let name: String
            let window: String
            let remainingFraction: Double?
            let resetTime: String?
        }
    }

    static func statusOnly(_ status: Status) -> Self { .init(status: status, quota: nil) }

    static func fromCLI(stdout: Data, stderr: Data, exitCode: Int32, now: Date = .now) -> Self {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let result = try? decoder.decode(CLIResult.self, from: stdout)
        guard exitCode == 0, result?.status == "SUCCESS" else {
            let diagnostics = [result?.error, String(data: stderr, encoding: .utf8)]
            let signInRequired = diagnostics.compactMap { $0?.lowercased() }.contains { message in
                message.contains("authentication required") || message.contains("not authenticated")
                    || message.contains("not logged in") || message.contains("sign in to continue")
            }
            return statusOnly(signInRequired ? .signedOut : .unavailable)
        }
        guard let result, result.numTurns == 0, !result.usage.isEmpty,
              result.usage.values.allSatisfy({ $0 == 0 }), let command = result.command,
              command.name == "usage", command.data.groups.count <= 16 else { return statusOnly(.unavailable) }

        let fractionalDate = ISO8601DateFormatter()
        fractionalDate.formatOptions.insert(.withFractionalSeconds)
        let date = ISO8601DateFormatter()
        var groups: [AntigravityQuota.Group] = []
        for source in command.data.groups {
            guard let name = label(source.name), source.buckets.count <= 16 else { return statusOnly(.unavailable) }
            var windows: [AntigravityQuota.Window] = []
            for bucket in source.buckets {
                guard let fraction = bucket.remainingFraction, let reset = bucket.resetTime else { continue }
                guard (0...1).contains(fraction), let resetsAt = date.date(from: reset) ?? fractionalDate.date(from: reset),
                      let windowName = label(bucket.name) else { return statusOnly(.unavailable) }
                let title: String
                switch bucket.window.lowercased() {
                case "weekly", "week": title = "주간"
                case "five_hour", "fivehour", "5h": title = "5시간"
                default: title = windowName
                }
                windows.append(.init(name: title, remainingFraction: fraction, resetsAt: resetsAt))
            }
            if !windows.isEmpty {
                switch name.lowercased() {
                case "gemini models": groups.append(.init(name: "Gemini 모델", windows: windows))
                case "claude and gpt models": groups.append(.init(name: "Claude 및 GPT 모델", windows: windows))
                default: groups.append(.init(name: name, windows: windows))
                }
            }
        }
        guard !groups.isEmpty else { return statusOnly(.noQuota) }
        return .init(status: .available, quota: .init(observedAt: now, groups: groups))
    }

    private static func label(_ name: String) -> String? {
        guard !name.isEmpty, name.utf8.count <= 100,
              name.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return name
    }
}
