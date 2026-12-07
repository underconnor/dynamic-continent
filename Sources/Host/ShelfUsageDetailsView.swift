import AppKit
import SwiftUI

enum ShelfUsageProvider: String, CaseIterable, Identifiable {
    case all, codex, claude, antigravity

    var mark: AIProviderMark.Provider? {
        switch self {
        case .all: nil
        case .codex: .codex
        case .claude: .claude
        case .antigravity: .antigravity
        }
    }

    var id: Self { self }

    var title: String {
        switch self {
        case .all: DCText("전체")
        case .codex: "Codex"
        case .claude: "Claude"
        case .antigravity: "Antigravity"
        }
    }
}

extension ShelfProvider {
    var usageDetailsProvider: ShelfUsageProvider {
        switch self {
        case .codex: .codex
        case .claude: .claude
        case .antigravity: .antigravity
        }
    }
}

private struct UsageOverviewMetric {
    let title: String
    let remaining: Double?

    var text: String {
        if let remaining {
            let percentage = usagePercentage(remaining)
            return title.isEmpty ? DCText("%@ 남음", percentage) : DCText("%@ %@ 남음", title, percentage)
        }
        return title.isEmpty ? DCText("해당 기간 데이터 없음") : DCText("%@ · 해당 기간 미제공", title)
    }
}

private enum UsageOverviewPeriod: CaseIterable, Identifiable {
    case automatic, fiveHour, weekly

    var id: Self { self }
    var title: String { DCText(titleKey) }

    private var titleKey: String {
        switch self {
        case .automatic: "자동 요약"
        case .fiveHour: "5시간"
        case .weekly: "주간"
        }
    }

    func codexMetrics(from quota: CodexUsageSnapshot) -> [UsageOverviewMetric] {
        let candidates: [(Self, CodexUsageWindow?)] = [(.fiveHour, quota.fiveHour), (.weekly, quota.weekly)]
        return candidates.compactMap { period, window in
            guard self == .automatic || self == period, let window else { return nil }
            return UsageOverviewMetric(title: self == .automatic ? period.title : "",
                                       remaining: window.remainingPercent / 100)
        }
    }

    func claudeWindows(from quota: ClaudeQuota) -> [ClaudeUsageWindow] {
        switch self {
        case .automatic: Array(quota.windowsByRemainingQuota.prefix(2))
        case .fiveHour: quota.windows.filter { $0.id == "five-hour" }
        case .weekly: quota.windows.filter { $0.id == "weekly" || $0.id.hasPrefix("weekly-") }
        }
    }

    func claudeTitle(for window: ClaudeUsageWindow) -> String {
        if self == .automatic { return window.displayTitle }
        let prefix = "주간 · "
        guard self == .weekly, window.title.hasPrefix(prefix) else { return "" }
        let scope = String(window.title.dropFirst(prefix.count))
        return window.id == "weekly" ? DCText(scope) : scope
    }

    func antigravityMetrics(from quota: AntigravityQuota) -> [UsageOverviewMetric] {
        if self == .automatic {
            let lowestWindows = quota.groups.compactMap { group in
                group.windows.min(by: { $0.remainingFraction < $1.remainingFraction })
                    .map { (group: group.name, window: $0) }
            }
            return lowestWindows.sorted { $0.window.remainingFraction < $1.window.remainingFraction }.prefix(2)
                .map { UsageOverviewMetric(title: "\(DCText($0.group)) · \(DCText($0.window.name))",
                                           remaining: $0.window.remainingFraction) }
        }
        return quota.groups.flatMap { group -> [UsageOverviewMetric] in
            let title = DCText(group.name)
            let matching = group.windows.filter { $0.name == titleKey }
            if matching.isEmpty { return [UsageOverviewMetric(title: title, remaining: nil)] }
            return matching.map { UsageOverviewMetric(title: title, remaining: $0.remainingFraction) }
        }
    }
}

struct ShelfUsageDetailsView: View {
    struct Visibility {
        let tab: Binding<Bool>
        let codex: Binding<Bool>
        let claude: Binding<Bool>
        let antigravity: Binding<Bool>
    }

    @ObservedObject var usage: CodexUsageStore
    @ObservedObject var claude: ClaudeUsageStore
    @ObservedObject var antigravity: AntigravityUsageStore
    let openSettings: ((ShelfUsageProvider) -> Void)?
    let visibility: Visibility?
    private let providerFilter: Set<ShelfUsageProvider>?
    private var allowedProviders: Set<ShelfUsageProvider> {
        if let providerFilter { return providerFilter.union([.all]) }
        var connected: Set<ShelfUsageProvider> = [.all]
        if usage.isConnected { connected.insert(.codex) }
        if claude.isEnabled { connected.insert(.claude) }
        if antigravity.isEnabled { connected.insert(.antigravity) }
        return connected
    }
    private let providerSelection: Binding<ShelfUsageProvider>?
    @State private var localProvider: ShelfUsageProvider
    @State private var comparisonPeriod = UsageOverviewPeriod.automatic
    @FocusState private var providerPickerFocused: Bool
    @AppStorage(DCLanguage.defaultsKey) private var language = DCLanguage.system

    init(usage: CodexUsageStore, claude: ClaudeUsageStore, antigravity: AntigravityUsageStore,
         selectedProvider: ShelfUsageProvider = .all,
         allowedProviders: Set<ShelfUsageProvider>? = nil, openSettings: ((ShelfUsageProvider) -> Void)? = nil,
         visibility: Visibility? = nil, providerSelection: Binding<ShelfUsageProvider>? = nil) {
        self.usage = usage
        self.claude = claude
        self.antigravity = antigravity
        self.openSettings = openSettings
        self.visibility = visibility
        self.providerFilter = allowedProviders
        self.providerSelection = providerSelection
        _localProvider = State(initialValue: selectedProvider)
    }

    private var providerBinding: Binding<ShelfUsageProvider> {
        let selection = providerSelection ?? $localProvider
        return Binding(get: { allowedProviders.contains(selection.wrappedValue) ? selection.wrappedValue : .all },
                       set: { selection.wrappedValue = $0 })
    }
    private var provider: ShelfUsageProvider {
        providerBinding.wrappedValue
    }

    var body: some View {
        VStack(spacing: 0) {
            if allowedProviders.count > 1 {
                providerPicker
            }

            Form {
                if provider == .all, let visibility {
                    Section {
                        Toggle(DCText("AI 사용량 탭 표시"), isOn: visibility.tab)
                    } footer: {
                        Text(DCText("홈 위젯과 도구는 각 편집 화면에서 따로 추가할 수 있습니다."))
                    }
                }
                if allowedProviders.count == 1 {
                    Text(DCText("AI 사용량 설정에서 서비스를 연결하세요."))
                        .foregroundStyle(.secondary)
                } else {
                    providerContent
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(visibility == nil ? .hidden : .automatic)

            if let openSettings {
                Divider()
                HStack {
                    Button(DCText("AI 사용량 설정…")) { openSettings(provider) }
                    Spacer()
                    Button {
                        refreshProviders(force: true)
                    } label: {
                        Label(DCText("새로 고침"), systemImage: "arrow.clockwise")
                    }
                    .disabled(!canRefresh)
                }
                .padding(.top, 6)
            }
        }
        .environment(\.locale, language.locale)
        .task(id: provider) { refreshProviders(force: false) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notice in
            guard visibility != nil, let window = notice.object as? NSWindow,
                  window.contentViewController is NSHostingController<HostSettingsView> else { return }
            refreshProviders(force: false)
        }
    }

    private var providerPicker: some View {
        Picker(DCText("사용량 서비스"), selection: providerBinding) {
            ForEach(ShelfUsageProvider.allCases.filter(allowedProviders.contains)) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .focused($providerPickerFocused)
        .labelsHidden()
        .accessibilityLabel(DCText("AI 사용량 서비스"))
        .padding(.horizontal, visibility == nil ? 0 : 20)
        .padding(.vertical, visibility == nil ? 5 : 12)
    }

    @ViewBuilder private var providerContent: some View {
        switch provider {
        case .all: overview
        case .codex: codexSection
        case .claude: claudeSection
        case .antigravity: antigravitySection
        }
    }

    private func includes(_ value: ShelfUsageProvider) -> Bool {
        allowedProviders.contains(value) && (provider == .all || provider == value)
    }

    private var canRefresh: Bool {
        (includes(.codex) && usage.isConnected && !usage.isRefreshing)
            || (includes(.claude) && claude.isEnabled && !claude.isRefreshing)
            || (includes(.antigravity) && antigravity.isEnabled && !antigravity.isRefreshing)
    }

    private func refreshProviders(force: Bool) {
        if includes(.codex) {
            usage.updateHelperAvailability()
            if usage.isConnected {
                if force { usage.refresh() } else { usage.refreshIfNeeded() }
            }
        }
        if includes(.claude) {
            claude.updateHelperAvailability()
            if claude.isEnabled {
                if force { claude.refresh() } else { claude.refreshIfNeeded() }
            }
        }
        if includes(.antigravity) {
            antigravity.updateHelperAvailability()
            if antigravity.isEnabled {
                if force { antigravity.refresh() } else { antigravity.refreshIfNeeded() }
            }
        }
    }

    private var overview: some View {
        Section {
            Picker(DCText("비교 기간"), selection: $comparisonPeriod) {
                ForEach(UsageOverviewPeriod.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu)
            .controlSize(.small)

            if allowedProviders.contains(.codex) {
                TimelineView(.periodic(from: .now, by: 60)) { timeline in
                    codexOverview(at: timeline.date)
                }
            }
            if allowedProviders.contains(.claude) {
                TimelineView(.periodic(from: .now, by: 60)) { timeline in
                    let quota = claude.lastQuota
                    let metrics = quota.map { comparisonPeriod.claudeWindows(from: $0) }?.map {
                        UsageOverviewMetric(title: comparisonPeriod.claudeTitle(for: $0), remaining: $0.remainingFraction)
                    } ?? []
                    let previous = quota?.isStale(at: timeline.date) == true || (quota != nil && claude.problem != nil)
                    overviewRow(.claude, metrics: metrics, previous: previous,
                                status: overviewStatus(enabled: claude.isEnabled, refreshing: claude.isRefreshing,
                                                       hasError: claude.problem != nil, previous: previous, hasQuota: quota != nil))
                }
            }
            if allowedProviders.contains(.antigravity) {
                TimelineView(.periodic(from: .now, by: 60)) { timeline in
                    let quota = antigravity.lastQuota
                    let metrics = quota.map { comparisonPeriod.antigravityMetrics(from: $0) } ?? []
                    let previous = quota?.isStale(at: timeline.date) == true || (quota != nil && antigravity.problem != nil)
                    overviewRow(.antigravity, metrics: metrics, previous: previous,
                                status: overviewStatus(enabled: antigravity.isEnabled, refreshing: antigravity.isRefreshing,
                                                       hasError: antigravity.problem != nil, previous: previous, hasQuota: quota != nil))
                        .help(comparisonPeriod == .automatic && !metrics.isEmpty
                              ? DCText("모델 그룹별로 가장 적게 남은 기간을 표시합니다.") : DCText("Antigravity 상세 보기"))
                }
            }
        }
    }

    private func codexOverview(at now: Date) -> some View {
        let metrics: [UsageOverviewMetric]
        let previous: Bool
        let status: String
        if case .available(let quota) = usage.state {
            metrics = comparisonPeriod.codexMetrics(from: quota)
            previous = quota.isStale(at: now) || quota.warning != nil
            status = overviewStatus(enabled: usage.isConnected, refreshing: usage.isRefreshing,
                                    hasError: false, previous: previous, hasQuota: true)
        } else {
            metrics = []
            previous = false
            let hasError: Bool
            if case .unavailable = usage.state { hasError = true } else { hasError = false }
            status = overviewStatus(enabled: usage.isConnected, refreshing: usage.isRefreshing,
                                    hasError: hasError, previous: false, hasQuota: false)
        }
        return overviewRow(.codex, metrics: metrics, previous: previous, status: status)
    }

    private func overviewRow(_ service: ShelfUsageProvider, metrics: [UsageOverviewMetric],
                             previous: Bool, status: String) -> some View {
        let lines = metrics.isEmpty && comparisonPeriod != .automatic
            ? [UsageOverviewMetric(title: "", remaining: nil)] : metrics
        return Button {
            providerBinding.wrappedValue = service
            providerPickerFocused = true
        } label: {
            HStack(spacing: 10) {
                if let mark = service.mark {
                    AIProviderMark(provider: mark).frame(width: 22, height: 22)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(service.title).fontWeight(.medium)
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                if !lines.isEmpty {
                    VStack(alignment: .trailing, spacing: 3) {
                        ForEach(lines.indices, id: \.self) { index in
                            let line = lines[index]
                            if let remaining = line.remaining {
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Text(line.title)
                                        .font(.callout).foregroundStyle(.secondary)
                                        .multilineTextAlignment(.trailing)
                                    Text(usagePercentage(remaining))
                                        .font(.system(size: 20, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(.primary)
                                        .fixedSize()
                                }
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(line.text)
                            } else {
                                Text(line.text).font(.callout).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func overviewStatus(enabled: Bool, refreshing: Bool, hasError: Bool, previous: Bool, hasQuota: Bool) -> String {
        if previous { return DCText("이전 조회 기록") }
        if refreshing { return DCText("조회 중") }
        if hasError { return DCText("조회할 수 없음") }
        if !enabled { return DCText("연결되지 않음") }
        return hasQuota ? DCText("남은 한도") : DCText("조회 대기")
    }

    private var codexSection: some View {
        Section {
            if let visibility {
                Toggle(DCText("사용량 탭에 표시"), isOn: visibility.codex)
                    .accessibilityLabel(DCText("Codex 사용량 탭에 표시"))
                codexConnection
            }
            switch usage.state {
            case .available(let snapshot):
                if let window = snapshot.fiveHour {
                    UsageQuotaMeter(title: DCText("5시간"), remaining: window.remainingPercent / 100, reset: window.resetsAt)
                }
                if let window = snapshot.weekly {
                    UsageQuotaMeter(title: DCText("주간"), remaining: window.remainingPercent / 100, reset: window.resetsAt)
                }
                TimelineView(.periodic(from: .now, by: 60)) { timeline in
                    UsageObservationRow(observedAt: snapshot.observedAt,
                                        previous: snapshot.isStale(at: timeline.date))
                }
                if let warning = snapshot.warning { statusMessage(warning) }
            case .unavailable(let message):
                statusMessage(message)
            case .loading where usage.isRefreshing:
                ProgressView(DCText("Codex 사용량 조회 중")).controlSize(.small)
            case .loading:
                Text(DCText("아직 조회한 사용량이 없습니다.")).foregroundStyle(.secondary)
            case .disconnected where visibility == nil:
                Text(DCText("AI 사용량 설정에서 Codex를 연결할 수 있습니다.")).foregroundStyle(.secondary)
            case .disconnected:
                EmptyView()
            }
        } header: {
            serviceHeader(.codex)
        }
    }

    @State private var showCodexInstallation = false

    private var codexConnection: some View {
        LabeledContent {
            HStack {
                if !usage.hasLiveHelper {
                    Button(DCText(usage.needsHelperUpdate ? "도우미 업데이트 안내…" : "도우미 설치 안내…")) {
                        showCodexInstallation = true
                    }
                }
                if usage.isConnected {
                    Menu(DCText("연결 옵션")) {
                        if usage.hasLiveHelper && usage.isSessionsConnected {
                            Button(usage.isLiveEnabled ? DCText("세션 기록 사용") : DCText("App Server 사용")) {
                                usage.setLiveEnabled(!usage.isLiveEnabled)
                            }
                        }
                        if usage.hasLiveHelper {
                            Button(DCText("도우미 업데이트 안내…")) { showCodexInstallation = true }
                        }
                        Button(DCText("세션 폴더 연결…")) { usage.chooseSessionsFolder() }
                        Divider()
                        Button(DCText("연결 해제"), role: .destructive) { usage.disconnect() }
                    }
                    Button(DCText("새로 고침")) { usage.refresh() }
                        .accessibilityLabel(DCText("Codex 사용량 새로 고침"))
                        .disabled(usage.isRefreshing)
                } else {
                    Button(DCText("세션 폴더 연결…")) { usage.chooseSessionsFolder() }
                    if usage.hasLiveHelper {
                        Button(DCText("Codex 연결")) { usage.setLiveEnabled(true) }
                    }
                }
            }
        } label: {
            Text(DCText("연결 방식"))
            Text(DCText(usage.needsHelperUpdate && !usage.isSessionsConnected ? "도우미 업데이트 필요" : usage.sourceDescription))
        }
        .usageInstallationAlert("Codex", installCommand: "./scripts/install-usage-helper.sh",
                                loginHint: DCText("터미널에서 Codex CLI에 로그인하세요."), presented: $showCodexInstallation)
    }

    private var claudeSection: some View {
        Section {
            if let visibility {
                Toggle(DCText("사용량 탭에 표시"), isOn: visibility.claude)
                    .accessibilityLabel(DCText("Claude 사용량 탭에 표시"))
                UsageHelperConnectionRow(name: "Claude", enabled: claude.isEnabled, hasHelper: claude.hasHelper,
                                         needsHelperUpdate: UsageAgent.needsUpdate(named: "claude-usage"),
                                         refreshing: claude.isRefreshing, installCommand: "./scripts/install-claude-usage-helper.sh",
                                         loginHint: DCText("터미널에서 Claude Code에 로그인하세요."),
                                         connect: claude.connect, disconnect: claude.disconnect, refresh: claude.refresh)
            }
            if let quota = claude.lastQuota {
                ForEach(quota.windows, id: \.id) { window in
                    UsageQuotaMeter(title: window.displayTitle, remaining: window.remainingFraction,
                                    reset: window.resetsAt, resetDescription: window.resetDescription)
                }
                TimelineView(.periodic(from: .now, by: 60)) { timeline in
                    UsageObservationRow(observedAt: quota.observedAt,
                                        previous: quota.isStale(at: timeline.date) || claude.problem != nil)
                }
            }
            if claude.isRefreshing {
                ProgressView(DCText("Claude 사용량 조회 중")).controlSize(.small)
            } else if let problem = claude.problem {
                statusMessage(problem.message)
            } else if claude.isEnabled && claude.lastQuota == nil {
                Text(DCText("아직 조회한 사용량이 없습니다.")).foregroundStyle(.secondary)
            }
            if !claude.isEnabled && visibility == nil {
                Text(DCText("AI 사용량 설정에서 Claude를 연결할 수 있습니다.")).foregroundStyle(.secondary)
            }
            if !claude.isEnabled || claude.problem != nil {
                Link(DCText("Claude 계정의 사용량 설정 열기"), destination: HostCompanionApplication.claude.fallbackURL)
            }
        } header: {
            serviceHeader(.claude)
        }
    }

    private var antigravitySection: some View {
        Section {
            if let visibility {
                Toggle(DCText("사용량 탭에 표시"), isOn: visibility.antigravity)
                    .accessibilityLabel(DCText("Antigravity 사용량 탭에 표시"))
                UsageHelperConnectionRow(name: "Antigravity", enabled: antigravity.isEnabled, hasHelper: antigravity.hasHelper,
                                         needsHelperUpdate: UsageAgent.needsUpdate(named: "agy-usage"),
                                         refreshing: antigravity.isRefreshing, installCommand: "./scripts/install-agy-usage-helper.sh",
                                         loginHint: DCText("터미널에서 Antigravity CLI(agy)에 로그인하세요."),
                                         connect: antigravity.connect, disconnect: antigravity.disconnect, refresh: antigravity.refresh)
            }
            if let quota = antigravity.lastQuota {
                ForEach(quota.groups.indices, id: \.self) { index in
                    let group = quota.groups[index]
                    VStack(alignment: .leading, spacing: 10) {
                        Text(DCText(group.name))
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(group.windows.indices, id: \.self) { windowIndex in
                            let window = group.windows[windowIndex]
                            UsageQuotaMeter(title: window.name, remaining: window.remainingFraction, reset: window.resetsAt)
                        }
                    }
                    .padding(.vertical, 4)
                }
                TimelineView(.periodic(from: .now, by: 60)) { timeline in
                    UsageObservationRow(observedAt: quota.observedAt,
                                        previous: quota.isStale(at: timeline.date) || antigravity.problem != nil)
                }
            }
            if antigravity.isRefreshing {
                ProgressView(DCText("Antigravity 사용량 조회 중")).controlSize(.small)
            } else if let problem = antigravity.problem, case .unavailable = problem {
                Text(DCText("Antigravity 사용량을 조회할 수 없습니다. CLI 설정에서 슬래시 명령이 켜져 있는지 확인하고 터미널에서 /usage를 실행해 보세요."))
                    .foregroundStyle(.secondary)
            } else if let problem = antigravity.problem {
                statusMessage(problem.message)
            } else if antigravity.isEnabled && antigravity.lastQuota == nil {
                Text(DCText("아직 조회한 사용량이 없습니다.")).foregroundStyle(.secondary)
            } else if !antigravity.isEnabled && visibility == nil {
                Text(DCText("AI 사용량 설정에서 Antigravity를 연결할 수 있습니다.")).foregroundStyle(.secondary)
            }
        } header: {
            serviceHeader(.antigravity)
        }
    }

    private func serviceHeader(_ service: ShelfUsageProvider) -> some View {
        HStack(spacing: 7) {
            if let mark = service.mark { AIProviderMark(provider: mark).frame(width: 17, height: 17) }
            Text(service.title)
        }
        .accessibilityAddTraits(.isHeader)
    }

    private func statusMessage(_ message: String) -> some View {
        Label(DCText(message), systemImage: "exclamationmark.triangle")
            .foregroundStyle(.secondary)
    }
}

private struct UsageQuotaMeter: View {
    let title: String
    let remaining: Double
    let reset: Date?
    var resetDescription: String?

    private var percentage: String {
        usagePercentage(remaining)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent(DCText(title)) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(percentage)
                        .font(.system(size: 24, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                    Text(DCText("남음")).font(.callout).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(DCText("%@ 남음", percentage))
            }
            ProgressView(value: remaining)
                .accessibilityHidden(true)
            if let reset {
                Text(DCText("%@ 초기화", usageDate(reset)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if let resetDescription {
                Text(DCText("%@ 초기화", DCText(resetDescription)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct UsageObservationRow: View {
    let observedAt: Date
    let previous: Bool

    var body: some View {
        LabeledContent(previous ? DCText("이전 조회 기록") : DCText("마지막 조회"),
                       value: usageDate(observedAt))
            .foregroundStyle(.secondary)
    }
}

private struct UsageHelperConnectionRow: View {
    let name: String
    let enabled: Bool
    let hasHelper: Bool
    let needsHelperUpdate: Bool
    let refreshing: Bool
    let installCommand: String
    let loginHint: String
    let connect: () -> Void
    let disconnect: () -> Void
    let refresh: () -> Void
    @State private var showInstallation = false

    var body: some View {
        LabeledContent {
            HStack {
                if !hasHelper {
                    Button(DCText(needsHelperUpdate ? "도우미 업데이트 안내…" : "도우미 설치 안내…")) { showInstallation = true }
                        .accessibilityLabel(DCText("%@ 사용량 도우미 설치 안내", name))
                }
                if enabled {
                    Menu(DCText("연결 옵션")) {
                        if hasHelper {
                            Button(DCText("도우미 업데이트 안내…")) { showInstallation = true }
                            Divider()
                        }
                        Button(DCText("연결 해제"), role: .destructive, action: disconnect)
                    }
                    if hasHelper {
                        Button(DCText("새로 고침"), action: refresh)
                            .accessibilityLabel(DCText("%@ 사용량 새로 고침", name))
                            .disabled(refreshing)
                    }
                } else if hasHelper {
                    Button(DCText("연결 및 조회"), action: connect)
                        .accessibilityLabel(DCText("%@ 사용량 연결 및 조회", name))
                }
            }
        } label: {
            Text(DCText("CLI 사용량"))
            Text(connectionDescription)
        }
        .usageInstallationAlert(name, installCommand: installCommand, loginHint: loginHint, presented: $showInstallation)
    }

    private var connectionDescription: String {
        if needsHelperUpdate { return DCText("도우미 업데이트 필요") }
        if !hasHelper { return DCText("도우미 설치 필요") }
        return enabled ? DCText("연결됨") : DCText("연결되지 않음")
    }
}

private extension View {
    func usageInstallationAlert(_ name: String, installCommand: String, loginHint: String, presented: Binding<Bool>) -> some View {
        alert(DCText("%@ 사용량 도우미", name), isPresented: presented) {
            Button(DCText("설치 명령 복사")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(installCommand, forType: .string)
            }
            Button(DCText("닫기"), role: .cancel) {}
        } message: {
            Text(DCText("DMG로 설치한 앱만으로는 이 도우미를 설치할 수 없습니다. 비공개 소스와 Xcode 명령어 도구가 필요합니다.\n\n소스 폴더에서 실행하세요.\n%@\n\n%@ 그런 다음 이 창에서 사용량을 조회하세요.", installCommand, loginHint))
        }
    }
}

private func usagePercentage(_ remaining: Double) -> String {
    remaining.formatted(.percent.locale(DCLanguage.current.locale).precision(.fractionLength(0...1)))
}

private func usageDate(_ date: Date) -> String {
    date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: DCLanguage.current.locale))
}
