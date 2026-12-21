import AppKit
import Combine
import CryptoKit
import SwiftUI

@MainActor
final class AppDistribution: ObservableObject {
    static let shared = AppDistribution()
    static let automaticKey = "distributionAutomaticChecks"
    static let statisticsKey = "distributionShareStatistics"
    static let statisticsDefault = true
    private static let lastCheckKey = "distributionLastCheck"
    private static let lastCheckBuildKey = "distributionLastCheckBuild"
    private static let priorDistributionKeys = [automaticKey, lastCheckKey, "distributionHighestBuild",
        "distributionOfferedBuild", "distributionOfferedAt", "distributionActivityDay",
        "distributionActivityAttemptDay", "distributionInstallAcknowledged", "distributionActivitySecret"]
    private let defaults: UserDefaults
    private let now: () -> Date
    private let fetch: @Sendable (URLRequest, Int) async throws -> (Data, HTTPURLResponse)
    private let verificationKey: Data
    private let installedBuild: Int
    private let installedVersion: String
    private let system: OperatingSystemVersion
    private let offer: (@MainActor (SignedAppRelease) -> Void)?
    @Published private(set) var checking = false
    @Published private(set) var installing = false
    @Published private(set) var showDownloadPage = false
    @Published private var statusKey = ""
    private var statusArguments: [String] = []
    var versionLabel: String { DCText("현재 버전 %@ (%@)", installedVersion, String(installedBuild)) }
    var lastCheck: Date? { defaults.object(forKey: Self.lastCheckKey) as? Date }
    var status: String {
        guard !statusKey.isEmpty else { return "" }
        return String(format: DCText(statusKey), locale: DCLanguage.current.locale, arguments: statusArguments)
    }

    private func showStatus(_ key: String, _ arguments: String...) {
        guard statusKey != key || statusArguments != arguments else { return }
        statusArguments = arguments
        statusKey = key
    }
    private var userRequested = false
    private var activity: Task<Void, Never>?
    private var activityGeneration = UUID()
    private var timer: Timer?
    var beginSettingsReturn: (() -> (() -> Void)?)?

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init,
         verificationKey: Data = AppDistributionAPI.publicKey,
         installedBuild: Int = Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0,
         installedVersion: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0",
         system: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion,
         fetch: @escaping @Sendable (URLRequest, Int) async throws -> (Data, HTTPURLResponse) = DistributionHTTP.read,
         offer: (@MainActor (SignedAppRelease) -> Void)? = nil) {
        self.defaults = defaults
        self.now = now
        self.fetch = fetch
        self.verificationKey = verificationKey
        self.installedBuild = installedBuild
        self.installedVersion = installedVersion
        self.system = system
        self.offer = offer
        // Preserve the old off-by-default behavior for installations with prior distribution settings.
        if defaults.object(forKey: Self.statisticsKey) == nil {
            let existing = Self.priorDistributionKeys.contains { defaults.object(forKey: $0) != nil }
            defaults.set(Self.statisticsDefault && !existing, forKey: Self.statisticsKey)
        }
    }

    func start() {
        guard timer == nil else { return }
        if restoreUpdateStatus() {
            sendActivityIfDue()
        } else {
            tick()
        }
        let timer = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        timer.tolerance = 300
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func tick() {
        check(manual: false)
        sendActivityIfDue()
    }

    private func due(_ key: String, interval: TimeInterval) -> Bool {
        guard let prior = defaults.object(forKey: key) as? Date else { return true }
        let elapsed = now().timeIntervalSince(prior)
        return elapsed < 0 || elapsed >= interval
    }

    func check(manual: Bool) {
        guard !installing else { return }
        if !checking, restoreUpdateStatus() { return }
        let checkedBuild = defaults.object(forKey: Self.lastCheckBuildKey) as? Int
        guard manual || (defaults.object(forKey: Self.automaticKey) as? Bool != false
                         && ((checkedBuild != nil && checkedBuild != installedBuild)
                             || due(Self.lastCheckKey, interval: 86400))) else { return }
        if manual { userRequested = true }
        guard !checking else { return }
        checking = true
        showDownloadPage = false
        showStatus("업데이트 확인 중…")
        defaults.set(now(), forKey: Self.lastCheckKey)
        defaults.set(installedBuild, forKey: Self.lastCheckBuildKey)
        Task {
            defer { checking = false; userRequested = false }
            do {
                let (data, response) = try await fetch(URLRequest(url: AppDistributionAPI.manifestURL), 16_384)
                if response.statusCode == 204 {
                    showStatus("게시된 업데이트가 없습니다. 현재 버전 %@.", installedVersion)
                    return
                }
                guard response.statusCode == 200 else { throw DistributionError.unavailable }
                let release = try AppDistributionAPI.verify(data, key: verificationKey)
                guard release.build >= defaults.integer(forKey: "distributionHighestBuild") else { throw DistributionError.invalidRelease }
                defaults.set(release.build, forKey: "distributionHighestBuild")
                guard release.build > installedBuild,
                      release.version.compare(installedVersion, options: .numeric) != .orderedAscending else {
                    showStatus("최신 버전 %@를 사용 중입니다.", installedVersion)
                    return
                }
                guard AppDistributionAPI.isCompatible(release, with: system) else {
                    showStatus("%@ → %@ 업데이트에는 macOS %@ 이상이 필요합니다.", installedVersion, release.version, release.minimumSystemVersion)
                    return
                }
                showStatus("%@ → %@ 업데이트가 있습니다.", installedVersion, release.version)
                let recentOffer = defaults.integer(forKey: "distributionOfferedBuild") == release.build
                    && !due("distributionOfferedAt", interval: 86400)
                if userRequested || (defaults.object(forKey: Self.automaticKey) as? Bool != false && !recentOffer) {
                    defaults.set(release.build, forKey: "distributionOfferedBuild")
                    defaults.set(now(), forKey: "distributionOfferedAt")
                    if let offer { offer(release) }
                    else { showOffer(release, envelope: data) }
                }
            } catch {
                showStatus("업데이트를 확인할 수 없습니다. 잠시 후 다시 시도하세요.")
            }
        }
    }

    func setStatistics(_ enabled: Bool) {
        defaults.set(enabled, forKey: Self.statisticsKey)
        if enabled { sendActivityIfDue(); return }
        activityGeneration = UUID()
        activity?.cancel()
        activity = nil
        // The nonidentifying attempt day and one-time installation acknowledgment survive re-enabling.
        defaults.removeObject(forKey: "distributionActivitySecret")
    }

    private var sharesStatistics: Bool {
        defaults.object(forKey: Self.statisticsKey) as? Bool ?? Self.statisticsDefault
    }

    private func sendActivityIfDue() {
        let day = AppDistributionAPI.day(now())
        guard sharesStatistics, activity == nil,
              defaults.string(forKey: "distributionActivityDay") != day,
              defaults.string(forKey: "distributionActivityAttemptDay") != day else { return }
        let secret: Data
        if let existing = defaults.data(forKey: "distributionActivitySecret"), existing.count == 32 {
            secret = existing
        } else {
            secret = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
            defaults.set(secret, forKey: "distributionActivitySecret")
        }
        let includeInstall = !defaults.bool(forKey: "distributionInstallAcknowledged")
        var request = URLRequest(url: AppDistributionAPI.activityURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? AppDistributionAPI.activityBody(secret: secret, day: day, includeInstall: includeInstall)
        let generation = activityGeneration
        defaults.set(day, forKey: "distributionActivityAttemptDay")
        activity = Task {
            defer { if generation == activityGeneration { activity = nil } }
            guard !Task.isCancelled, let (_, response) = try? await fetch(request, 1024),
                  response.statusCode == 204, !Task.isCancelled,
                  generation == activityGeneration, sharesStatistics else { return }
            defaults.set(day, forKey: "distributionActivityDay")
            if includeInstall { defaults.set(true, forKey: "distributionInstallAcknowledged") }
        }
    }

    private func showOffer(_ release: SignedAppRelease, envelope: Data) {
        let restoreSettings = beginSettingsReturn?()
        defer { restoreSettings?() }
        let alert = NSAlert()
        alert.messageText = DCText("Dynamic Continent %@ → %@ 업데이트", installedVersion, release.version)
        alert.informativeText = DCText("업데이트가 끝나면 Dynamic Continent가 다시 열립니다.")
        alert.addButton(withTitle: DCText("지금 업데이트"))
        alert.addButton(withTitle: DCText("나중에"))
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn { install(envelope) }
    }

    /// How the app starts its bundled updater, also used by the self-update QA fixture.
    /// The helper that relaunched this app stays registered with Launch Services, as
    /// exited-with-subordinates, while this app runs. Preferring a running instance would hand
    /// the request to that record and launch nothing (-600), so always start a new instance.
    static func updaterLaunchConfiguration() -> NSWorkspace.OpenConfiguration {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.activates = false
        config.addsToRecentItems = false
        config.promptsUserIfNeeded = false
        return config
    }

    private func install(_ envelope: Data) {
        guard !installing else { return }
        let app = Bundle.main.bundleURL
        if let failure = UpdateControl.locationFailure(app) {
            showUpdateFailure(failure)
            return
        }
        let helper = app.appendingPathComponent(UpdateControl.helperPath)
        guard Bundle.main.bundleIdentifier == UpdateControl.hostIdentifier,
              let directory = UpdateControl.directory,
              UpdateControl.isDirectoryWithoutLink(app.appendingPathComponent("Contents")),
              UpdateControl.isDirectoryWithoutLink(app.appendingPathComponent("Contents/Helpers")),
              UpdateControl.isDirectoryWithoutLink(helper),
              (try? UpdateValidation.verifyCode(at: helper, identifier: UpdateControl.helperIdentifier)) != nil else {
            showUpdateFailure(.location)
            return
        }
        guard !UpdateControl.helperHoldsLock(in: directory) else {
            showUpdateFailure(.busy)
            return
        }
        installing = true
        showStatus("업데이트 다운로드 중…")
        Task {
            defer { installing = false }
            let request = UpdateControl.Request(id: UUID(), time: now(), envelope: envelope,
                                                language: DCLanguage.current.languageCode)
            let consent = UpdateControl.Consent(directory: directory, requestID: request.id)
            let url = directory.appendingPathComponent(UpdateControl.requestFilename)
            defer {
                _ = consent.cancel()
                if let data = try? Data(contentsOf: url),
                   let pending = try? JSONDecoder().decode(UpdateControl.Request.self, from: data), pending.id == request.id {
                    try? FileManager.default.removeItem(at: url)
                }
            }
            do {
                try consent.grant()
                try JSONEncoder().encode(request).write(to: url, options: .atomic)
                let config = Self.updaterLaunchConfiguration()
                var didFailToLaunch = false
                let launch = Task {
                    do { _ = try await NSWorkspace.shared.openApplication(at: helper, configuration: config) }
                    catch { didFailToLaunch = true }
                }
                defer { launch.cancel() }
                let start = ContinuousClock.now
                var sawHelper = false
                while true {
                    if let result = UpdateControl.status(in: directory), result.id == request.id {
                        sawHelper = true
                        switch result.phase {
                        case .downloading: showStatus("업데이트 다운로드 중…")
                        case .verifying: showStatus("업데이트 확인 및 검증 중…")
                        case .installing, .completed: showStatus("업데이트 설치 및 재실행 중…")
                        case .failed:
                            try? FileManager.default.removeItem(at: directory.appendingPathComponent(UpdateControl.statusFilename))
                            showUpdateFailure(result.failure ?? .install)
                            return
                        }
                    }
                    let elapsed = start.duration(to: .now)
                    if didFailToLaunch || (!sawHelper && elapsed >= .seconds(15)) || elapsed >= .seconds(200) {
                        if consent.cancel() { throw UpdateFailure.interrupted }
                    }
                    if sawHelper && !UpdateControl.helperHoldsLock(in: directory),
                       UpdateControl.status(in: directory)?.phase != .failed { throw UpdateFailure.interrupted }
                    try await Task.sleep(for: .milliseconds(250))
                }
            } catch {
                // Cancel before publishing a failure or opening the alert.
                _ = consent.cancel()
                showUpdateFailure(error as? UpdateFailure ?? .install)
            }
        }
    }

    private func restoreUpdateStatus() -> Bool {
        guard Bundle.main.bundleIdentifier == UpdateControl.hostIdentifier,
              let directory = UpdateControl.directory, let result = UpdateControl.status(in: directory) else { return false }
        switch result.phase {
        case .completed where result.build == installedBuild:
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(UpdateControl.statusFilename))
            showStatus("%@ 업데이트를 설치했습니다.", installedVersion)
            return true
        case .failed:
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(UpdateControl.statusFilename))
            showUpdateFailure(result.failure ?? .install)
            return true
        case .downloading, .verifying, .installing:
            guard !UpdateControl.helperHoldsLock(in: directory) else { return false }
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(UpdateControl.statusFilename))
            UpdateControl.Consent(directory: directory, requestID: result.id).finish()
            showUpdateFailure(.interrupted)
            return true
        default:
            return false
        }
    }

    private func showUpdateFailure(_ failure: UpdateFailure) {
        showDownloadPage = true
        switch failure {
        case .protectedLocation: showStatus("이 위치에서는 앱을 업데이트할 수 없습니다. 응용 프로그램 폴더로 옮긴 뒤 다시 시도하세요.")
        case .location: showStatus("이 앱을 교체할 수 없습니다. 다운로드 페이지에서 새 버전을 설치하세요.")
        case .authentication, .archive: showStatus("업데이트를 검증할 수 없습니다. 다운로드 페이지에서 설치하세요.")
        case .incompatible: showStatus("이 Mac에서는 업데이트를 설치할 수 없습니다.")
        case .download: showStatus("업데이트 다운로드에 실패했습니다. 연결을 확인한 뒤 다시 시도하세요.")
        case .interrupted: showStatus("업데이트가 중단되었습니다. 다시 시도하거나 다운로드 페이지에서 설치하세요.")
        case .busy, .install: showStatus("업데이트를 설치할 수 없습니다. 다시 시도하거나 다운로드 페이지에서 설치하세요.")
        }
        let reason = status
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = DCText("업데이트를 완료하지 못했습니다.")
            alert.informativeText = reason
            alert.addButton(withTitle: DCText("다운로드 페이지 열기"))
            alert.addButton(withTitle: DCText("닫기"))
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn {
                NSWorkspace.shared.open(UpdateControl.downloadPage)
            }
        }
    }
}

struct AppUpdateSettings: View {
    @ObservedObject private var service = AppDistribution.shared
    @AppStorage(AppDistribution.automaticKey) private var automatic = true
    var body: some View {
        Section(DCText("소프트웨어 업데이트")) {
            Text(service.versionLabel)
            if let lastCheck = service.lastCheck {
                Text(DCText("마지막 확인 %@", lastCheck.formatted(
                    Date.FormatStyle(date: .abbreviated, time: .shortened, locale: DCLanguage.current.locale)
                )))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                Text(DCText("아직 업데이트를 확인하지 않았습니다."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Toggle(DCText("자동으로 업데이트 확인"), isOn: $automatic)
                .onChange(of: automatic) { if automatic { service.check(manual: false) } }
            HStack {
                Button(DCText("지금 업데이트 확인")) { service.check(manual: true) }
                    .disabled(service.checking || service.installing)
                if service.checking || service.installing { ProgressView().controlSize(.small) }
            }
            if !service.status.isEmpty { Text(service.status).font(.callout).foregroundStyle(.secondary) }
            if service.showDownloadPage { Link(DCText("다운로드 페이지 열기"), destination: UpdateControl.downloadPage) }
        }
    }
}

struct AppStatisticsSettings: View {
    @ObservedObject private var service = AppDistribution.shared
    @AppStorage(AppDistribution.statisticsKey) private var enabled = AppDistribution.statisticsDefault
    var body: some View {
        Section {
            Toggle(DCText("사용 통계 공유"), isOn: Binding(get: { enabled }, set: {
                service.setStatistics($0)
            }))
            DisclosureGroup(DCText("통계 및 업데이트 확인 정보")) {
                Text(DCText("앱은 apps.flyjung.kr(Cloudflare)에 첫 참여 값과 UTC 날짜마다 바뀌는 값을 보냅니다. 운영 서버는 집계값만 보관하며, 일별 활성 통계는 90일간 유지합니다."))
                Text(DCText("참여 설치 수와 일별 활성 설치 수를 추정합니다. 파일, 위치, AI 질문은 전송하지 않습니다."))
                Text(DCText("사용 통계 공유를 끄면 통계 전송을 중단하고 이 Mac의 통계용 값을 삭제합니다. 이전에 집계된 합계는 유지됩니다."))
                Text(DCText("업데이트 확인 요청은 Cloudflare에서 전체 요청 건수로 집계되며, 사용 통계 공유를 꺼도 포함됩니다. 설치 수나 사용자 수를 추적하는 데 쓰지 않습니다."))
                Text(DCText("자동 요청을 중단하려면 소프트웨어 업데이트에서 ‘자동으로 업데이트 확인’을 끄세요. 직접 요청한 업데이트 확인은 집계에 포함됩니다."))
            }
            .font(.callout)
        } header: {
            Text(DCText("개인정보 보호"))
        } footer: {
            Text(DCText("새로 설치하면 사용 통계를 공유합니다. 공유를 꺼도 업데이트를 확인한 횟수는 별도로 집계됩니다."))
        }
    }
}
