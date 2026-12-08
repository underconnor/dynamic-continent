import Darwin
import Foundation

enum CodexUsageAppServer {
    private struct Payload: Decodable {
        let observedAt: Int64
        let requiresSignIn: Bool?
        let cliUnavailable: Bool?
        let fiveHour: CodexUsageMeasurement.ReportedWindow?
        let weekly: CodexUsageMeasurement.ReportedWindow?

        private enum CodingKeys: String, CodingKey { case observedAt, requiresSignIn, cliUnavailable, fiveHour, weekly }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            observedAt = try fields.decode(Int64.self, forKey: .observedAt)
            requiresSignIn = try fields.decodeIfPresent(Bool.self, forKey: .requiresSignIn)
            cliUnavailable = try fields.decodeIfPresent(Bool.self, forKey: .cliUnavailable)
            fiveHour = try? fields.decode(CodexUsageMeasurement.ReportedWindow.self, forKey: .fiveHour)
            weekly = try? fields.decode(CodexUsageMeasurement.ReportedWindow.self, forKey: .weekly)
        }
    }

    enum ReadError: Error { case invalidResponse, timeout, cliUnavailable, requiresSignIn, noQuota }

    static var installedHelper: URL? { UsageAgent.installed(named: "codex-usage") }

    static func read(using helper: URL) async throws -> CodexUsageMeasurement {
        do {
            let data = try await UsageAgent.read(using: helper, maximumBytes: 4_096)
            return try decodeResponse(data)
        } catch UsageAgent.ReadError.invalidResponse {
            throw ReadError.invalidResponse
        } catch UsageAgent.ReadError.timeout {
            throw ReadError.timeout
        }
    }

    static func decodeResponse(_ data: Data, now: Date = .now) throws -> CodexUsageMeasurement {
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        let observedAt = Date(timeIntervalSince1970: Double(payload.observedAt))
        guard abs(observedAt.timeIntervalSince(now)) <= 60 else { throw ReadError.invalidResponse }
        if payload.cliUnavailable == true { throw ReadError.cliUnavailable }
        if payload.requiresSignIn == true { throw ReadError.requiresSignIn }
        let measurement = CodexUsageMeasurement(observedAt: observedAt, fiveHour: payload.fiveHour, weekly: payload.weekly)
        guard measurement.hasWindows else { throw ReadError.noQuota }
        return measurement
    }
}
