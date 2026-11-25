import Foundation

struct ClaudeUsageWindow: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let remainingFraction: Double
    let resetsAt: Date?
    let resetDescription: String?
}

struct ClaudeQuota: Codable, Equatable, Sendable {
    let observedAt: Date
    let windows: [ClaudeUsageWindow]
    let refreshConfirmed: Bool?

    init(observedAt: Date, windows: [ClaudeUsageWindow], refreshConfirmed: Bool) {
        self.observedAt = observedAt
        self.windows = windows
        self.refreshConfirmed = refreshConfirmed
    }

    var isPartial: Bool {
        !windows.contains { $0.id == "five-hour" } || !windows.contains { $0.id == "weekly" }
    }

    var windowsByRemainingQuota: [ClaudeUsageWindow] {
        windows.sorted { $0.remainingFraction < $1.remainingFraction }
    }

    func isStale(at now: Date) -> Bool {
        refreshConfirmed != true || now.timeIntervalSince(observedAt) > 300
            || windows.contains { ($0.resetsAt ?? .distantFuture) <= now }
    }
}

struct ClaudeUsageResponse: Codable, Equatable, Sendable {
    static let managedLifetimeMarker = Data("dynamic-continent-usage-v1\n".utf8)

    enum Status: String, Codable, Sendable {
        case available, signedOut, noQuota, cliUnavailable, unavailable
    }

    let status: Status
    let quota: ClaudeQuota?

    static func statusOnly(_ status: Status) -> Self { .init(status: status, quota: nil) }

    func isValid(at now: Date) -> Bool {
        guard status == .available else { return quota == nil }
        guard let quota, abs(quota.observedAt.timeIntervalSince(now)) <= 60,
              (1...8).contains(quota.windows.count), Set(quota.windows.map(\.id)).count == quota.windows.count else { return false }
        return quota.windows.allSatisfy { window in
            (0...1).contains(window.remainingFraction) && Self.isLabel(window.id) && Self.isLabel(window.title)
                && (window.resetDescription.map(Self.isLabel) ?? true)
                && (window.resetsAt.map { abs($0.timeIntervalSince(quota.observedAt)) <= 8 * 86_400 } ?? true)
        }
    }

    private static func isLabel(_ text: String) -> Bool {
        !text.isEmpty && text.utf8.count <= 96
            && text.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
    }
}
