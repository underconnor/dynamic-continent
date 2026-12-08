import Combine
import Foundation

extension ClaudeUsageWindow {
    var displayTitle: String {
        let weeklyPrefix = "주간 · "
        if id.hasPrefix("weekly-"), title.hasPrefix(weeklyPrefix) {
            return DCText("주간 · %@", String(title.dropFirst(weeklyPrefix.count)))
        }
        return DCText(title)
    }
}

@MainActor
final class ClaudeUsageStore: ObservableObject {
    enum Problem {
        case helperUnavailable, cliUnavailable, signedOut, noQuota, unavailable

        var message: String {
            switch self {
            case .helperUnavailable: "이 빌드에는 사용량 도우미가 없습니다."
            case .cliUnavailable: "Claude Code CLI(claude)를 찾을 수 없습니다."
            case .signedOut: "터미널에서 Claude Code에 로그인한 뒤 다시 조회해 주세요."
            case .noQuota: "Claude Code가 이 계정의 구독 한도를 제공하지 않습니다."
            case .unavailable: "Claude Code에서 사용량을 확인할 수 없습니다."
            }
        }
    }

    @Published private(set) var isEnabled: Bool
    @Published private(set) var hasHelper: Bool
    @Published private(set) var isRefreshing = false
    @Published private(set) var lastQuota: ClaudeQuota?
    @Published private(set) var problem: Problem?

    private static let enabledKey = "claudeQuotaEnabled"
    private let defaults: UserDefaults
    private let findHelper: () -> URL?
    private var refreshTask: Task<Void, Never>?
    private var lastAttempt: ContinuousClock.Instant?

    init(defaults: UserDefaults = .standard, findHelper: @escaping () -> URL? = { UsageAgent.installed(named: "claude-usage") }) {
        self.defaults = defaults
        self.findHelper = findHelper
        isEnabled = Self.hasConfiguredSource(in: defaults)
        hasHelper = findHelper() != nil
    }

    static func hasConfiguredSource(in defaults: UserDefaults) -> Bool {
        defaults.bool(forKey: enabledKey)
    }

    func updateHelperAvailability() {
        let available = findHelper() != nil
        guard hasHelper != available else { return }
        hasHelper = available
        lastAttempt = nil
    }

    func connect(refreshImmediately: Bool = true) {
        updateHelperAvailability()
        guard !isEnabled, hasHelper else { return }
        defaults.set(true, forKey: Self.enabledKey)
        isEnabled = true
        if refreshImmediately { refresh() }
    }

    func disconnect() {
        refreshTask?.cancel()
        refreshTask = nil
        lastAttempt = nil
        isRefreshing = false
        lastQuota = nil
        problem = nil
        defaults.removeObject(forKey: Self.enabledKey)
        isEnabled = false
    }

    func refreshIfNeeded() {
        updateHelperAvailability()
        if let lastAttempt, lastAttempt.duration(to: .now) < .seconds(60) { return }
        refresh()
    }

    func refresh() {
        guard isEnabled, !isRefreshing else { return }
        updateHelperAvailability()
        guard let script = findHelper() else {
            if problem != .helperUnavailable { problem = .helperUnavailable }
            return
        }
        lastAttempt = .now
        isRefreshing = true
        refreshTask = Task { [weak self] in
            let response = try? await Self.read(using: script)
            guard !Task.isCancelled, let self else { return }
            refreshTask = nil
            isRefreshing = false
            switch response?.status {
            case .available:
                lastQuota = response?.quota
                problem = nil
            case .signedOut:
                lastQuota = nil
                problem = .signedOut
            case .noQuota:
                lastQuota = nil
                problem = .noQuota
            case .cliUnavailable:
                problem = .cliUnavailable
            case .unavailable, nil:
                problem = .unavailable
            }
        }
    }

    nonisolated static func read(using script: URL) async throws -> ClaudeUsageResponse {
        let data = try await UsageAgent.read(using: script, maximumBytes: 4_096,
                                                  lifetimeMarker: ClaudeUsageResponse.managedLifetimeMarker)
        let response = try JSONDecoder().decode(ClaudeUsageResponse.self, from: data)
        guard response.isValid(at: .now) else { throw UsageAgent.ReadError.invalidResponse }
        return response
    }
}
