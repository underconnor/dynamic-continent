import AppKit
import Combine
import Darwin

enum CodexUsageState: Equatable {
    case disconnected
    case loading
    case available(CodexUsageSnapshot)
    case unavailable(String)
}

@MainActor
final class CodexUsageStore: ObservableObject {
    @Published private(set) var state: CodexUsageState = .disconnected
    @Published private(set) var hasLiveHelper = false
    @Published private(set) var isLiveEnabled: Bool
    @Published private var source: Source?

    private enum Source { case appServer, sessions }

    private static let bookmarkKey = "codexUsageSessionsBookmark"
    private static let liveKey = "codexUsageLiveEnabled"
    private static let signInMessage = "Codex CLI에 로그인한 뒤 사용량을 새로 고쳐 주세요."
    private static let cliUnavailableMessage = "Codex CLI를 찾을 수 없습니다."
    private static let liveUnavailableMessage = "Codex App Server에서 사용량을 확인할 수 없습니다."
    private static let liveNoQuotaMessage = "Codex가 5시간 또는 주간 사용량을 제공하지 않습니다."
    private static let sessionNoQuotaMessage = "Codex 세션에 사용량 기록이 없습니다. Codex를 사용한 뒤 새로 고쳐 주세요."
    private let defaults: UserDefaults
    private let findHelper: () -> URL?
    private let reader = CodexUsageReader()
    private var bookmark: Data?
    private var folderPanel: NSOpenPanel?
    private var refreshTask: Task<Void, Never>?
    private var lastAttempt: ContinuousClock.Instant?
    private var measurement: CodexUsageMeasurement?
    private var readWarning: String?
    private var requiresLiveSignIn = false

    init(defaults: UserDefaults = .standard, findHelper: @escaping () -> URL? = { CodexUsageAppServer.installedHelper }) {
        self.defaults = defaults
        self.findHelper = findHelper
        bookmark = defaults.data(forKey: Self.bookmarkKey)
        isLiveEnabled = Self.livePreference(in: defaults)
        hasLiveHelper = findHelper() != nil
        prepareSource()
    }

    static func hasConfiguredSource(in defaults: UserDefaults) -> Bool {
        defaults.data(forKey: bookmarkKey) != nil
            || (livePreference(in: defaults) && CodexUsageAppServer.installedHelper != nil)
    }

    private static func livePreference(in defaults: UserDefaults) -> Bool {
        defaults.bool(forKey: liveKey)
    }

    var isSessionsConnected: Bool { bookmark != nil }
    var isConnected: Bool { isSessionsConnected || (isLiveEnabled && findHelper() != nil) }
    var isRefreshing: Bool { refreshTask != nil }

    var sourceDescription: String {
        switch source {
        case .appServer: "Codex App Server"
        case .sessions: "Codex 세션 기록"
        case nil: "연결되지 않음"
        }
    }

    func updateHelperAvailability() {
        let available = findHelper() != nil
        guard hasLiveHelper != available else { return }
        hasLiveHelper = available
        if isLiveEnabled {
            lastAttempt = nil
            if measurement == nil && !isRefreshing { prepareSource() }
        }
    }

    func chooseSessionsFolder(in window: NSWindow? = nil, beginSettingsReturn: () -> (() -> Void)? = { nil }) {
        guard folderPanel == nil else { return }
        let restoreSettings = beginSettingsReturn()
        let panel = NSOpenPanel()
        folderPanel = panel
        panel.title = DCText("Codex 세션 폴더 연결")
        panel.message = DCText("사용량과 초기화 시각을 가져올 Codex sessions 폴더를 선택하세요.")
        panel.prompt = DCText("폴더 연결")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        if let home = getpwuid(getuid())?.pointee.pw_dir {
            panel.directoryURL = URL(fileURLWithPath: String(cString: home), isDirectory: true)
                .appendingPathComponent(".codex/sessions", isDirectory: true)
        }
        NSApp.activate()
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self, weak panel] response in
            restoreSettings?()
            guard let self, let panel, self.folderPanel === panel else { return }
            self.folderPanel = nil
            guard response == .OK, let url = panel.url else { return }
            self.connectSessionsFolder(url)
        }
        if let window, window.isVisible { panel.beginSheetModal(for: window, completionHandler: finish) }
        else { panel.begin(completionHandler: finish) }
    }

    private func connectSessionsFolder(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard url.lastPathComponent == "sessions", values?.isDirectory == true, values?.isSymbolicLink == false else {
            state = .unavailable("Codex의 sessions 폴더를 선택해 주세요.")
            lastAttempt = .now
            return
        }
        guard let newBookmark = try? CodexUsageReader.makeBookmark(for: url) else {
            state = .unavailable("폴더 접근 권한을 저장할 수 없습니다. 폴더를 다시 선택해 주세요.")
            lastAttempt = .now
            return
        }
        bookmark = newBookmark
        defaults.set(newBookmark, forKey: Self.bookmarkKey)
        resetRefresh()
        prepareSource()
        refresh()
    }

    func setLiveEnabled(_ enabled: Bool, refreshImmediately: Bool = true) {
        guard enabled != isLiveEnabled else { refresh(); return }
        isLiveEnabled = enabled
        defaults.set(enabled, forKey: Self.liveKey)
        resetRefresh()
        prepareSource()
        if refreshImmediately { refresh() }
    }

    func disconnectSessions() {
        let panel = folderPanel
        folderPanel = nil
        panel?.cancel(nil)
        bookmark = nil
        defaults.removeObject(forKey: Self.bookmarkKey)
        resetRefresh()
        prepareSource()
        if isLiveEnabled { refresh() }
    }

    func refreshIfNeeded() {
        updateHelperAvailability()
        if let measurement, let snapshot = measurement.snapshot(at: .now, warning: readWarning), case .available = state {
            if state != .available(snapshot) { state = .available(snapshot) }
        }
        if let lastAttempt, lastAttempt.duration(to: .now) < .seconds(60) { return }
        refresh()
    }

    func refresh() {
        guard refreshTask == nil else { return }
        lastAttempt = .now
        let helper = findHelper()
        if hasLiveHelper != (helper != nil) { hasLiveHelper = helper != nil }
        let live = isLiveEnabled ? helper : nil
        let bookmark = self.bookmark
        guard live != nil || bookmark != nil else {
            if isLiveEnabled, measurement != nil {
                showReadFailure(Self.liveUnavailableMessage, source: .appServer)
            } else {
                prepareSource()
            }
            return
        }
        if case .available = state {} else { prepareSource() }
        refreshTask = Task { [weak self, reader] in
            var liveWarning = Self.liveUnavailableMessage
            if let live {
                do {
                    let measurement = try await CodexUsageAppServer.read(using: live)
                    guard !Task.isCancelled, let self else { return }
                    self.requiresLiveSignIn = false
                    self.refreshTask = nil
                    self.show(measurement, source: .appServer)
                    return
                } catch CodexUsageAppServer.ReadError.requiresSignIn {
                    guard !Task.isCancelled, let self else { return }
                    self.requiresLiveSignIn = true
                    self.measurement = nil
                    self.readWarning = nil
                    self.source = .appServer
                    self.state = .unavailable(Self.signInMessage)
                    self.refreshTask = nil
                    return
                } catch CodexUsageAppServer.ReadError.noQuota {
                    liveWarning = Self.liveNoQuotaMessage
                } catch CodexUsageAppServer.ReadError.cliUnavailable {
                    liveWarning = Self.cliUnavailableMessage
                } catch {
                    // A transport failure can use the connected fallback after the last known sign-in.
                }
            }

            guard !Task.isCancelled, let self else { return }
            guard !self.requiresLiveSignIn else {
                self.refreshTask = nil
                self.source = .appServer
                self.state = .unavailable(Self.signInMessage)
                return
            }
            guard let bookmark else {
                self.refreshTask = nil
                self.showReadFailure(liveWarning, source: .appServer)
                return
            }
            do {
                let result = try await reader.read(bookmark: bookmark)
                guard !Task.isCancelled else { return }
                if let refreshed = result.refreshedBookmark {
                    self.bookmark = refreshed
                    self.defaults.set(refreshed, forKey: Self.bookmarkKey)
                }
                if let previous = self.measurement,
                   result.measurement.map({ $0.observedAt < previous.observedAt }) ?? true {
                    let previousSource = self.source ?? .sessions
                    let warning = live != nil || previousSource == .appServer ? liveWarning : Self.sessionNoQuotaMessage
                    self.showReadFailure(warning, source: previousSource)
                } else {
                    self.show(result.measurement, source: .sessions)
                }
            } catch CodexUsageReader.AccessError.bookmark {
                guard !Task.isCancelled else { return }
                self.showReadFailure("Codex 세션 폴더에 접근할 수 없습니다. 폴더를 다시 연결해 주세요.", source: .sessions)
            } catch {
                guard !Task.isCancelled else { return }
                self.showReadFailure("Codex 세션 기록을 읽을 수 없습니다.", source: .sessions)
            }
            self.refreshTask = nil
        }
    }

    private func resetRefresh() {
        refreshTask?.cancel()
        refreshTask = nil
        lastAttempt = nil
        measurement = nil
        readWarning = nil
        requiresLiveSignIn = false
    }

    private func prepareSource() {
        if isLiveEnabled && hasLiveHelper {
            source = .appServer
        } else if isSessionsConnected {
            source = .sessions
        } else {
            source = nil
        }
        state = source == nil ? .disconnected : .loading
    }

    private func show(_ measurement: CodexUsageMeasurement?, source: Source) {
        self.measurement = measurement
        self.source = source
        readWarning = nil
        if let snapshot = measurement?.snapshot(at: .now) {
            state = .available(snapshot)
        } else {
            state = .unavailable(Self.sessionNoQuotaMessage)
        }
    }

    private func showReadFailure(_ warning: String, source: Source) {
        readWarning = warning
        if let snapshot = measurement?.snapshot(at: .now, warning: warning) {
            state = .available(snapshot)
        } else {
            self.source = source
            state = .unavailable(warning)
        }
    }
}
