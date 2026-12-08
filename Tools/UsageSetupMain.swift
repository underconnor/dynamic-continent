import Foundation
import ServiceManagement

@main
enum UsageSetupMain {
    static func main() throws {
        guard Bundle.main.bundleIdentifier == UsageAgent.setupIdentifier,
              let directory = UsageControl.directory else { return }
        let command = directory.appendingPathComponent(UsageControl.requestName)
        let claimed = directory.appendingPathComponent("usage-request-\(UUID().uuidString).json")
        // Only the first setup process can claim a request. The shared folder is restricted to the signing team.
        guard rename(command.path, claimed.path) == 0 else { return }
        defer { try? FileManager.default.removeItem(at: claimed) }
        let metadata = try claimed.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard metadata.isRegularFile == true, metadata.isSymbolicLink == false, (metadata.fileSize ?? 0) <= 512 else { return }
        let request = try JSONDecoder().decode(UsageControl.Request.self, from: Data(contentsOf: claimed))
        guard abs(request.issuedAt.timeIntervalSinceNow) < 15 else { return }

        let service = SMAppService.agent(plistName: UsageAgent.signingIdentifier + ".plist")
        switch request.operation {
        case .enable:
            if service.status != .enabled && service.status != .requiresApproval { try? service.register() }
        case .disable:
            if service.status != .notRegistered && service.status != .notFound { try? service.unregister() }
        }
        let status: UsageControl.Status = switch (request.operation, service.status) {
        case (.enable, .enabled): .enabled
        case (.enable, .requiresApproval): .approval
        case (.disable, .notRegistered), (.disable, .notFound): .disabled
        default: .failed
        }
        let response = UsageControl.Response(id: request.id, status: status)
        try JSONEncoder().encode(response).write(to: directory.appendingPathComponent(UsageControl.responseName), options: .atomic)
    }
}
