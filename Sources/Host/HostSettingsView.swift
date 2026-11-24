import AppKit
import SwiftUI

@MainActor
final class HostSettingsSelection: ObservableObject {
    @Published var pane: HostSettingsPane = .general
}

enum HostSettingsPane: String, CaseIterable {
    case general, shelf, integrations, files

    var title: String {
        switch self {
        case .general: "일반"
        case .shelf: "노치 선반"
        case .integrations: "통합"
        case .files: "파일"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .shelf: "macwindow"
        case .integrations: "puzzlepiece.extension"
        case .files: "tray.full"
        }
    }
}

struct HostSettingsView: View {
    static let minimumSize = CGSize(width: 640, height: 460)
    static let idealSize = CGSize(width: 720, height: 570)
    static let codexVisibilityKey = "showCodexInShelf"
    private static let claudeVisibilityKey = "showClaudeInShelf"
    private static let antigravityVisibilityKey = "showAntigravityInShelf"

    let model: HostSessionModel
    @ObservedObject var usage: CodexUsageStore
    let agenda: ShelfAgendaStore
    let antigravity: AntigravityUsageStore
    @ObservedObject var selection: HostSettingsSelection
    let refreshDrop: () -> Void

    @AppStorage("notchDropEnabled") private var dropEnabled = true
    @AppStorage(HostSessionModel.nativeActivityPreferenceKey) private var nativeEnabled = false
    @AppStorage(ShelfHoverPlacement.defaultsKey) private var hoverPlacement = ShelfHoverPlacement.belowMenuBar
    @AppStorage(Self.codexVisibilityKey) private var codexVisibilityOverride: Bool?
    @AppStorage(Self.claudeVisibilityKey) private var showClaude = false
    @AppStorage(Self.antigravityVisibilityKey) private var showAntigravity = false
    @State private var confirmPurge = false

    static func showsCodex(in defaults: UserDefaults = .standard, sourceConfigured: Bool? = nil) -> Bool {
        defaults.object(forKey: codexVisibilityKey) as? Bool
            ?? sourceConfigured ?? CodexUsageStore.hasConfiguredSource(in: defaults)
    }

    static func showsClaude(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: claudeVisibilityKey)
    }

    static func showsAntigravity(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: antigravityVisibilityKey)
    }

    var body: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            List(HostSettingsPane.allCases, id: \.self, selection: paneSelection) { pane in
                Label(pane.title, systemImage: pane.symbol)
                    .tag(pane)
            }
            .listStyle(.sidebar)
            .accessibilityLabel("설정 항목")
            .navigationSplitViewColumnWidth(min: 155, ideal: 174, max: 220)
        } detail: {
            Form {
                switch selection.pane {
                case .general: generalSettings
                case .shelf: shelfSettings
                case .integrations:
                    usageSettings
                    ShelfAgendaSettingsView(store: agenda)
                    CompanionSettingsSections(antigravity: antigravity)
                case .files: fileSettings
                }
            }
            .formStyle(.grouped)
            .onAppear(perform: refreshIntegrations)
            .id(selection.pane)
            .navigationTitle(selection.pane.title)
        }
        .navigationSplitViewStyle(.balanced)
        .toolbar(removing: .sidebarToggle)
        .frame(minWidth: Self.minimumSize.width, idealWidth: Self.idealSize.width,
               minHeight: Self.minimumSize.height, idealHeight: Self.idealSize.height)
        .onChange(of: dropEnabled) { refreshDrop() }
        .onChange(of: hoverPlacement) { refreshDrop() }
        .onChange(of: codexVisibilityOverride) { refreshDrop() }
        .onChange(of: showClaude) { refreshDrop() }
        .onChange(of: showAntigravity) { refreshDrop() }
        .onChange(of: nativeEnabled) { model.updateActivityPreference() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notice in
            guard let window = notice.object as? NSWindow,
                  window.contentViewController is NSHostingController<HostSettingsView> else { return }
            refreshIntegrations()
        }
        .alert("이전 실행의 임시 사본을 정리할까요?", isPresented: $confirmPurge) {
            Button("취소", role: .cancel) {}
            Button("정리", role: .destructive) { model.purgePreviousStages() }
        } message: {
            Text("이전 AirDrop 전송이 끝났는지 먼저 확인해 주세요. 원본 파일은 보존됩니다.")
        }
    }

    private var paneSelection: Binding<HostSettingsPane?> {
        Binding(get: { selection.pane }, set: { pane in
            if let pane { selection.pane = pane }
        })
    }

    private func refreshIntegrations() {
        guard selection.pane == .integrations else { return }
        usage.updateHelperAvailability()
        if usage.isConnected { usage.refreshIfNeeded() }
        antigravity.updateHelperAvailability()
        antigravity.refreshIfNeeded()
    }

    private var codexVisibility: Binding<Bool> {
        Binding(get: { codexVisibilityOverride ?? usage.isConnected }, set: { codexVisibilityOverride = $0 })
    }

    private var generalSettings: some View {
        Section {
            Toggle("보관함 상태를 Live Activity로 표시", isOn: $nativeEnabled)
                .disabled(model.nativeStatus == .unsupported)
        } header: {
            Text("Live Activity")
        } footer: {
            if let hint = activityHint { Text(hint) }
        }
    }

    private var shelfSettings: some View {
        Group {
            Section {
                Picker("선반을 여는 위치", selection: $hoverPlacement) {
                    Text("아일랜드와 바로 아래").tag(ShelfHoverPlacement.belowMenuBar)
                    Text("아일랜드").tag(ShelfHoverPlacement.notch)
                    Text("수동으로 열기").tag(ShelfHoverPlacement.manual)
                }
            } header: {
                Text("마우스로 열기")
            } footer: {
                Text(hoverHint)
            }
            Section {
                Toggle("Codex 사용량 표시", isOn: codexVisibility)
                Toggle("Claude 바로가기 표시", isOn: $showClaude)
                Toggle("Antigravity 사용량 바로가기 표시", isOn: $showAntigravity)
            } header: {
                Text("선반에 표시")
            } footer: {
                Text("Codex와 Antigravity 사용량의 연결은 통합에서 관리합니다.")
            }
        }
    }

    private var hoverHint: String {
        switch hoverPlacement {
        case .belowMenuBar: "화면 상단의 아일랜드 안이나 바로 아래에 포인터를 두면 선반이 열립니다."
        case .notch: "아일랜드 안에 포인터를 두면 선반이 열립니다."
        case .manual: "메뉴 막대의 Dynamic Continent에서 선반 열기를 선택하세요."
        }
    }

    private var fileSettings: some View {
        Group {
            Section {
                Toggle("노치에서 파일 받기", isOn: $dropEnabled)
            } header: {
                Text("AirDrop 및 보관함")
            } footer: {
                Text("Finder 파일을 노치의 AirDrop 표시 위에 놓으세요. Option(⌥) 키를 누른 채 놓으면 보관함에 담습니다.")
            }
            Section("저장 공간") {
                if let error = model.storageError {
                    Label(error, systemImage: "exclamationmark.triangle")
                } else if model.canPurgePreviousStages {
                    Button("이전 AirDrop 임시 사본 정리…") { confirmPurge = true }
                } else {
                    Text("정리할 이전 AirDrop 임시 사본이 없습니다.")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var usageSettings: some View {
        Section("Codex 사용량") {
            LabeledContent("연결 방식", value: usage.sourceDescription)
            switch usage.state {
            case .available(let snapshot):
                if let window = snapshot.fiveHour { usageRow("5시간", window) }
                if let window = snapshot.weekly { usageRow("주간", window) }
                LabeledContent("마지막 확인", value: snapshot.observedAt.formatted(date: .abbreviated, time: .shortened))
                if let warning = snapshot.warning {
                    statusMessage(warning, symbol: "exclamationmark.triangle")
                } else if snapshot.isStale {
                    statusMessage("이전 기록입니다. 새로 고쳐 현재 잔여량을 확인하세요.", symbol: "clock")
                }
            case .loading where usage.isRefreshing:
                ProgressView("Codex 사용량 확인 중")
                    .controlSize(.small)
            case .loading:
                Text("새로 고침하면 현재 잔여량과 초기화 시각을 표시합니다.")
                    .foregroundStyle(.secondary)
            case .unavailable(let message):
                statusMessage(message, symbol: "exclamationmark.triangle")
            case .disconnected:
                Text("연결하면 5시간 및 주간 잔여량과 초기화 시각이 표시됩니다.")
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                if usage.isConnected {
                    Menu("연결 옵션") {
                        if usage.hasLiveHelper && usage.isSessionsConnected {
                            Button(usage.isLiveEnabled ? "세션 기록 사용" : "App Server 사용") {
                                usage.setLiveEnabled(!usage.isLiveEnabled)
                            }
                        }
                        Button("세션 폴더 연결…") { usage.chooseSessionsFolder() }
                        Divider()
                        Button("연결 해제") { usage.disconnect() }
                    }
                    Button("새로 고침") { usage.refresh() }
                } else {
                    Button("세션 폴더 연결…") { usage.chooseSessionsFolder() }
                    if usage.hasLiveHelper {
                        Button("Codex 연결") { usage.setLiveEnabled(true) }
                    }
                }
            }
            .buttonStyle(.bordered)
        }
    }

    private func statusMessage(_ message: String, symbol: String) -> some View {
        Label(message, systemImage: symbol)
            .foregroundStyle(.secondary)
    }

    private func usageRow(_ label: String, _ window: CodexUsageWindow) -> some View {
        LabeledContent(label) {
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(window.remainingPercent.formatted(.number.precision(.fractionLength(0...1))))% 남음")
                    .monospacedDigit()
                if let reset = window.resetsAt {
                    Text("\(reset.formatted(date: .abbreviated, time: .shortened)) 초기화")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var activityHint: String? {
        switch model.nativeStatus {
        case .unsupported:
            "이 기능에는 macOS 27.3 이상과 Live Activity 지원 버전의 앱이 필요합니다."
        case .notAuthorized where nativeEnabled:
            "시스템 설정에서 Live Activity를 허용해 주세요."
        case .startFailed where nativeEnabled:
            "보관함 활동을 시작하지 못했습니다."
        default:
            nil
        }
    }
}

@MainActor
enum HostCompanionApplication {
    case claude, antigravity

    var applicationURL: URL? {
        let workspace = NSWorkspace.shared
        switch self {
        case .claude:
            return workspace.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop")
        case .antigravity:
            return workspace.urlForApplication(withBundleIdentifier: "com.google.antigravity")
                ?? workspace.urlForApplication(withBundleIdentifier: "com.google.antigravity-ide")
        }
    }

    var fallbackURL: URL {
        switch self {
        case .claude: URL(string: "https://claude.ai/settings/usage")!
        case .antigravity: URL(string: "https://antigravity.google/download")!
        }
    }

    func open(onFailure: @escaping @MainActor () -> Void = {}) {
        if let applicationURL {
            Self.openApplication(at: applicationURL, onFailure: onFailure)
        } else if !NSWorkspace.shared.open(fallbackURL) {
            onFailure()
        }
    }

    static func openApplication(at url: URL, onFailure: @escaping @MainActor () -> Void) {
        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, error in
            guard error != nil else { return }
            Task { @MainActor in onFailure() }
        }
    }
}

private struct CompanionSettingsSections: View {
    let antigravity: AntigravityUsageStore
    @State private var claudeApp: URL?
    @State private var antigravityApp: URL?
    @State private var showOpenError = false

    var body: some View {
        Group {
            Section {
                applicationRow(claudeApp)
                LabeledContent("계정 사용량") {
                    Link("Claude 사용량 열기", destination: HostCompanionApplication.claude.fallbackURL)
                }
            } header: {
                Text("Claude")
            } footer: {
                Text("Claude 계정의 사용량과 초기화 시각은 Claude의 사용량 설정에서 확인할 수 있습니다.")
            }
            Section {
                applicationRow(antigravityApp)
                if antigravityApp == nil {
                    LabeledContent("Mac 앱 설치") {
                        Link("Mac 앱 다운로드", destination: HostCompanionApplication.antigravity.fallbackURL)
                    }
                }
                AntigravityUsageSettingsRows(store: antigravity)
            } header: {
                Text("Google Antigravity")
            } footer: {
                Text("로그인한 Antigravity 계정의 모델 그룹별 잔여량과 서비스가 보고한 초기화 시각을 표시합니다.")
            }
        }
        .onAppear(perform: updateApplications)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            updateApplications()
        }
        .alert("앱을 열 수 없습니다.", isPresented: $showOpenError) {
            Button("확인", role: .cancel) {}
        }
    }

    private func applicationRow(_ url: URL?) -> some View {
        LabeledContent("Mac 앱") {
            if let url {
                Button("앱 열기") {
                    HostCompanionApplication.openApplication(at: url) {
                        updateApplications()
                        showOpenError = true
                    }
                }
            } else {
                Text("설치되지 않음")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func updateApplications() {
        claudeApp = HostCompanionApplication.claude.applicationURL
        antigravityApp = HostCompanionApplication.antigravity.applicationURL
    }
}
