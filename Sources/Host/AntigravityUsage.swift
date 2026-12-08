import AppKit
import Combine

@MainActor
final class AntigravityUsageStore: ObservableObject {
    enum Problem {
        case helperUnavailable, cliUnavailable, signedOut, noQuota, unavailable

        var message: String {
            switch self {
            case .helperUnavailable: "이 빌드에는 사용량 도우미가 없습니다."
            case .cliUnavailable: "Antigravity CLI(agy)를 찾을 수 없습니다."
            case .signedOut: "터미널에서 Antigravity CLI에 로그인한 뒤 다시 조회해 주세요."
            case .noQuota: "Antigravity에서 이 계정의 모델 한도를 제공하지 않습니다."
            case .unavailable: "Antigravity CLI에서 사용량을 조회할 수 없습니다."
            }
        }
    }

    @Published private(set) var isEnabled: Bool
    @Published private(set) var hasHelper: Bool
    @Published private(set) var isRefreshing = false
    @Published private(set) var lastQuota: AntigravityQuota?
    @Published private(set) var problem: Problem?

    private static let enabledKey = "antigravityQuotaEnabled"
    private let defaults: UserDefaults
    private let findHelper: () -> URL?
    private var refreshTask: Task<Void, Never>?
    private var lastAttempt: ContinuousClock.Instant?

    init(defaults: UserDefaults = .standard, findHelper: @escaping () -> URL? = { UsageAgent.installed(named: "agy-usage") }) {
        self.defaults = defaults
        self.findHelper = findHelper
        isEnabled = defaults.bool(forKey: Self.enabledKey)
        hasHelper = findHelper() != nil
    }

    static func hasConfiguredSource(in defaults: UserDefaults) -> Bool {
        defaults.bool(forKey: enabledKey)
    }

    func updateHelperAvailability() {
        let available = findHelper() != nil
        if hasHelper != available { hasHelper = available }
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
        guard lastAttempt.map({ $0.duration(to: .now) >= .seconds(60) }) ?? true else { return }
        refresh()
    }

    func refresh() {
        guard isEnabled, !isRefreshing else { return }
        let script = findHelper()
        if hasHelper != (script != nil) { hasHelper = script != nil }
        guard let script else {
            problem = .helperUnavailable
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

    nonisolated static func read(using script: URL) async throws -> AntigravityUsageResponse {
        let data = try await UsageAgent.read(using: script, maximumBytes: 8_192,
                                                  lifetimeMarker: AntigravityUsageResponse.managedLifetimeMarker)
        let response = try JSONDecoder().decode(AntigravityUsageResponse.self, from: data)
        if response.status == .available {
            guard let quota = response.quota, abs(quota.observedAt.timeIntervalSinceNow) <= 60,
                  !quota.groups.isEmpty,
                  quota.groups.allSatisfy({ !$0.windows.isEmpty && $0.windows.allSatisfy { (0...1).contains($0.remainingFraction) } })
            else { throw UsageAgent.ReadError.invalidResponse }
        }
        return response
    }
}
