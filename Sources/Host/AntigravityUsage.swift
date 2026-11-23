import AppKit
import SwiftUI

@MainActor
final class AntigravityUsageStore: ObservableObject {
    enum Problem {
        case helperUnavailable, cliUnavailable, signedOut, noQuota, unavailable

        var message: String {
            switch self {
            case .helperUnavailable: "Antigravity 사용량 도우미를 설치해 주세요."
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

    init(defaults: UserDefaults = .standard, findHelper: @escaping () -> URL? = { UsageUserScript.installed(named: "agy-usage") }) {
        self.defaults = defaults
        self.findHelper = findHelper
        isEnabled = defaults.bool(forKey: Self.enabledKey)
        hasHelper = findHelper() != nil
    }

    func updateHelperAvailability() {
        let available = findHelper() != nil
        if hasHelper != available { hasHelper = available }
    }

    func connect() {
        updateHelperAvailability()
        guard !isEnabled, hasHelper else { return }
        defaults.set(true, forKey: Self.enabledKey)
        isEnabled = true
        refresh()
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
        problem = nil
        refreshTask = Task { [weak self] in
            let response = try? await Self.read(using: script)
            guard !Task.isCancelled, let self else { return }
            refreshTask = nil
            isRefreshing = false
            switch response?.status {
            case .available:
                lastQuota = response?.quota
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
        let data = try await UsageUserScript.read(using: script, maximumBytes: 8_192,
                                                  lifetimeMarker: AntigravityUsageResponse.managedLifetimeMarker)
        let response = try JSONDecoder().decode(AntigravityUsageResponse.self, from: data)
        if response.status == .available {
            guard let quota = response.quota, abs(quota.observedAt.timeIntervalSinceNow) <= 60,
                  !quota.groups.isEmpty,
                  quota.groups.allSatisfy({ !$0.windows.isEmpty && $0.windows.allSatisfy { (0...1).contains($0.remainingFraction) } })
            else { throw UsageUserScript.ReadError.invalidResponse }
        }
        return response
    }
}

struct AntigravityUsageSettingsRows: View {
    @ObservedObject var store: AntigravityUsageStore
    @State private var showInstallation = false

    private let installationCommand = "./scripts/install-agy-usage-helper.sh"

    var body: some View {
        LabeledContent("CLI 사용량") {
            if store.isEnabled {
                HStack {
                    Button("연결 해제") { store.disconnect() }
                    if store.hasHelper {
                        Button("새로 고침") { store.refresh() }
                            .disabled(store.isRefreshing)
                    } else {
                        installationButton
                    }
                }
            } else if store.hasHelper {
                Button("연결 및 조회") { store.connect() }
            } else {
                installationButton
            }
        }
        .alert("Antigravity 사용량 도우미 설치", isPresented: $showInstallation) {
            Button("설치 명령 복사") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(installationCommand, forType: .string)
            }
            Button("닫기", role: .cancel) {}
        } message: {
            let action = store.isEnabled ? "새로 고침" : "연결 및 조회"
            Text("Dynamic Continent 소스 저장소의 루트에서 다음 명령으로 도우미를 설치하거나 업데이트하세요.\n\n\(installationCommand)\n\nagy에 로그인한 뒤 이 창에서 ‘\(action)’을 누르세요.")
        }
        if store.hasHelper {
            Button("도우미 업데이트 안내…") { showInstallation = true }
                .buttonStyle(.link)
        }
        if store.isEnabled {
            LabeledContent("조회 연결", value: "활성화됨")
            AntigravityQuotaRows(store: store)
        }
    }

    private var installationButton: some View {
        Button("도우미 설치 안내…") { showInstallation = true }
    }
}

struct AntigravityUsagePane: View {
    @ObservedObject var store: AntigravityUsageStore
    @State private var showOpenError = false

    var body: some View {
        Form {
            Section("Antigravity 계정 한도") {
                if store.isEnabled {
                    AntigravityQuotaRows(store: store)
                } else {
                    Text("설정의 통합에서 Antigravity CLI 사용량을 연결할 수 있습니다.")
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                if HostCompanionApplication.antigravity.applicationURL == nil {
                    Link("공식 다운로드", destination: HostCompanionApplication.antigravity.fallbackURL)
                } else {
                    Button("Antigravity 앱 열기") {
                        HostCompanionApplication.antigravity.open { showOpenError = true }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 420, height: store.isEnabled ? 440 : 170)
        .onAppear { store.refreshIfNeeded() }
        .alert("Antigravity 앱을 열 수 없습니다.", isPresented: $showOpenError) {
            Button("확인", role: .cancel) {}
        }
    }
}

private struct AntigravityQuotaRows: View {
    @ObservedObject var store: AntigravityUsageStore

    var body: some View {
        if let quota = store.lastQuota {
            ForEach(Array(quota.groups.enumerated()), id: \.offset) { _, group in
                VStack(alignment: .leading, spacing: 8) {
                    Text(group.name).font(.callout.weight(.medium))
                    ForEach(Array(group.windows.enumerated()), id: \.offset) { _, window in
                        LabeledContent(window.name) {
                            VStack(alignment: .trailing, spacing: 2) {
                                Text("\(window.remainingFraction.formatted(.percent.precision(.fractionLength(0...1)))) 남음")
                                    .monospacedDigit()
                                Text("\(window.resetsAt.formatted(date: .abbreviated, time: .shortened)) 초기화")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .help("Antigravity가 보고한 초기화 시각")
                            }
                        }
                    }
                }
            }
            TimelineView(.periodic(from: .now, by: 60)) { timeline in
                let previous = quota.isStale(at: timeline.date) || store.problem != nil
                LabeledContent(previous ? "이전 조회 기록" : "마지막 조회",
                               value: quota.observedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.callout)
            }
        }
        if store.isRefreshing {
            ProgressView("Antigravity 사용량 조회 중").controlSize(.small)
        } else if let problem = store.problem {
            Label(problem.message, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.secondary)
        } else if store.lastQuota == nil {
            Text("아직 조회한 사용량이 없습니다.")
                .foregroundStyle(.secondary)
        }
    }
}
