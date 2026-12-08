import AppKit
import Combine
import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppDistribution: ObservableObject {
    static let shared = AppDistribution()
    static let automaticKey = "distributionAutomaticChecks"
    static let statisticsKey = "distributionShareStatistics"
    static let statisticsDefault = true
    private static let lastCheckKey = "distributionLastCheck"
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
    private let offer: @MainActor (SignedAppRelease) -> Void
    @Published private(set) var checking = false
    @Published private var statusKey = ""
    private var statusArgument: String?
    var status: String {
        guard !statusKey.isEmpty else { return "" }
        return statusArgument.map { DCText(statusKey, $0) } ?? DCText(statusKey)
    }

    private func showStatus(_ key: String, _ argument: String? = nil) {
        statusArgument = argument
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
         offer: @escaping @MainActor (SignedAppRelease) -> Void = AppDistribution.showOffer) {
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
        tick()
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
        guard manual || (defaults.object(forKey: Self.automaticKey) as? Bool != false
                         && due(Self.lastCheckKey, interval: 86400)) else { return }
        if manual { userRequested = true }
        guard !checking else { return }
        checking = true
        showStatus("업데이트 확인 중…")
        defaults.set(now(), forKey: Self.lastCheckKey)
        Task {
            defer { checking = false; userRequested = false }
            do {
                let (data, response) = try await fetch(URLRequest(url: AppDistributionAPI.manifestURL), 16_384)
                if response.statusCode == 204 {
                    showStatus("게시된 업데이트가 없습니다.")
                    return
                }
                guard response.statusCode == 200 else { throw DistributionError.unavailable }
                let release = try AppDistributionAPI.verify(data, key: verificationKey)
                guard release.build >= defaults.integer(forKey: "distributionHighestBuild") else { throw DistributionError.invalidRelease }
                defaults.set(release.build, forKey: "distributionHighestBuild")
                guard release.build > installedBuild,
                      release.version.compare(installedVersion, options: .numeric) != .orderedAscending else {
                    showStatus("최신 버전을 사용 중입니다.")
                    return
                }
                guard AppDistributionAPI.isCompatible(release, with: system) else {
                    showStatus("이 업데이트에는 macOS %@ 이상이 필요합니다.", release.minimumSystemVersion)
                    return
                }
                showStatus("버전 %@ 업데이트가 있습니다.", release.version)
                let recentOffer = defaults.integer(forKey: "distributionOfferedBuild") == release.build
                    && !due("distributionOfferedAt", interval: 86400)
                if userRequested || (defaults.object(forKey: Self.automaticKey) as? Bool != false && !recentOffer) {
                    defaults.set(release.build, forKey: "distributionOfferedBuild")
                    defaults.set(now(), forKey: "distributionOfferedAt")
                    offer(release)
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

    private static func showOffer(_ release: SignedAppRelease) {
        let restoreSettings = shared.beginSettingsReturn?()
        defer { restoreSettings?() }
        let alert = NSAlert()
        alert.messageText = DCText("Dynamic Continent %@ 업데이트", release.version)
        alert.informativeText = DCText("새 버전을 다운로드할까요? 다운로드한 ZIP을 열어 앱을 교체할 수 있습니다.")
        alert.addButton(withTitle: DCText("업데이트 받기…"))
        alert.addButton(withTitle: DCText("나중에"))
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn { shared.save(release) }
    }

    private func save(_ release: SignedAppRelease) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.nameFieldStringValue = URL(fileURLWithPath: release.packagePath).lastPathComponent
        guard panel.runModal() == .OK, let file = panel.url else { return }
        showStatus("업데이트 다운로드 중…")
        Task {
            do {
                let data = try await AppDistributionAPI.download(release)
                try await Task.detached(priority: .utility) { try data.write(to: file, options: .atomic) }.value
                NSWorkspace.shared.activateFileViewerSelecting([file])
                showStatus("다운로드가 완료되었습니다.")
            } catch {
                showStatus("업데이트를 저장할 수 없습니다. 다시 시도하세요.")
                let alert = NSAlert()
                alert.messageText = status
                alert.runModal()
            }
        }
    }
}

struct AppUpdateSettings: View {
    @ObservedObject private var service = AppDistribution.shared
    @AppStorage(AppDistribution.automaticKey) private var automatic = true
    var body: some View {
        Section(DCText("소프트웨어 업데이트")) {
            Toggle(DCText("자동으로 업데이트 확인"), isOn: $automatic)
                .onChange(of: automatic) { if automatic { service.check(manual: false) } }
            HStack {
                Button(DCText("지금 업데이트 확인")) { service.check(manual: true) }
                    .disabled(service.checking)
                if service.checking { ProgressView().controlSize(.small) }
            }
            if !service.status.isEmpty { Text(service.status).font(.callout).foregroundStyle(.secondary) }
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
