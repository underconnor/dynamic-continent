import AppKit
import Combine
import ServiceManagement

@MainActor
final class BundledUsageService: ObservableObject {
    static let shared = BundledUsageService()
    private static let statusKey = "bundledUsageServiceStatus"
    @Published private(set) var status: UsageControl.Status
    @Published private(set) var isChanging = false
    private var checking = false

    private init() {
        status = UserDefaults.standard.string(forKey: Self.statusKey).flatMap(UsageControl.Status.init) ?? .disabled
    }

    var message: String? {
        if isChanging { return DCText("사용량 백그라운드 항목을 설정하는 중…") }
        switch status {
        case .approval: return DCText("로그인 항목에서 Dynamic Continent의 백그라운드 실행을 허용해 주세요.")
        case .failed: return DCText("사용량 백그라운드 항목을 설정할 수 없습니다. 다시 시도해 주세요.")
        case .disabled, .enabled: return nil
        }
    }

    func showLoginItems() {
        SMAppService.openSystemSettingsLoginItems()
    }

    func setEnabled(_ enabled: Bool) {
        guard !isChanging else { return }
        isChanging = true
        Task {
            defer { isChanging = false }
            await change(enabled ? .enable : .disable)
        }
    }

    func checkApproval() {
        guard status == .approval || status == .enabled, !checking, !isChanging else { return }
        checking = true
        let previous = status
        Task {
            defer { checking = false }
            let available = await UsageAgent.probe()
            let current: UsageControl.Status = available ? .enabled : .approval
            if status == previous, current != previous, !isChanging { update(current) }
        }
    }

    private func change(_ operation: UsageControl.Operation) async {
        let helper = UsageAgent.setupApp
        guard Bundle.main.bundleIdentifier == UsageAgent.hostIdentifier,
              UsageAgent.isSigned(helper, as: UsageAgent.setupIdentifier), let directory = UsageControl.directory else {
            update(.failed)
            return
        }
        let request = UsageControl.Request(id: UUID(), operation: operation, issuedAt: .now)
        let requestURL = directory.appendingPathComponent(UsageControl.requestName)
        let responseURL = directory.appendingPathComponent(UsageControl.responseName)
        defer {
            try? FileManager.default.removeItem(at: requestURL)
            try? FileManager.default.removeItem(at: responseURL)
        }
        do {
            try JSONEncoder().encode(request).write(to: requestURL, options: [.atomic])
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.createsNewApplicationInstance = true
            configuration.activates = false
            configuration.addsToRecentItems = false
            configuration.promptsUserIfNeeded = false
            _ = try await NSWorkspace.shared.openApplication(at: helper, configuration: configuration)
            for _ in 0..<80 {
                if let data = try? Data(contentsOf: responseURL),
                   let response = try? JSONDecoder().decode(UsageControl.Response.self, from: data),
                   response.id == request.id {
                    update(response.status)
                    return
                }
                try await Task.sleep(for: .milliseconds(100))
            }
        } catch {
            update(.failed)
            return
        }
        update(.failed)
    }

    private func update(_ value: UsageControl.Status) {
        UserDefaults.standard.set(value.rawValue, forKey: Self.statusKey)
        status = value
    }
}
