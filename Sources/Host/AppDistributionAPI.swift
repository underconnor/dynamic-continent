import CryptoKit
import Foundation

struct SignedAppRelease: Codable, Equatable, Sendable {
    let schema: Int
    let version: String
    let build: Int
    let minimumSystemVersion: String
    let packagePath: String
    let sha256: String
}

enum DistributionError: Error { case invalidResponse, authentication, invalidRelease, tooLarge, unavailable }

enum AppDistributionAPI {
    #if UPDATE_FIXTURE
    static let origin = UpdateFixtureConfiguration.origin
    static let publicKey = UpdateFixtureConfiguration.publicKey
    #else
    static let origin = URL(string: "https://apps.flyjung.kr")!
    static let publicKey = Data(base64Encoded: "1NweGrdUc5hoo5knCroAcp72I+CYOtbxzur9tAJel9I=")!
    #endif
    static let manifestURL = origin.appendingPathComponent("v1/apps/dynamic-continent/release.json")
    static let activityURL = origin.appendingPathComponent("v1/apps/dynamic-continent/activity")
    static let archiveLimit = 64 * 1024 * 1024

    private struct Envelope: Decodable { let payload, signature: String }

    static func verify(_ data: Data, key: Data = publicKey) throws -> SignedAppRelease {
        guard data.count <= 16_384 else { throw DistributionError.tooLarge }
        let envelope = try JSONDecoder().decode(Envelope.self, from: data)
        guard let bytes = Data(base64Encoded: envelope.payload), let signature = Data(base64Encoded: envelope.signature),
              try Curve25519.Signing.PublicKey(rawRepresentation: key).isValidSignature(signature, for: bytes)
        else { throw DistributionError.authentication }
        let release = try JSONDecoder().decode(SignedAppRelease.self, from: bytes)
        guard release.schema == 1, release.build > 0, validVersion(release.version),
              validVersion(release.minimumSystemVersion),
              release.packagePath == "/releases/dynamic-continent/Dynamic-Continent-\(release.version).zip",
              release.sha256.range(of: #"\A[0-9a-f]{64}\z"#, options: .regularExpression) != nil
        else { throw DistributionError.invalidRelease }
        return release
    }

    static func validVersion(_ value: String) -> Bool {
        value.range(of: #"\A(0|[1-9][0-9]{0,3})(\.(0|[1-9][0-9]{0,3})){1,2}\z"#, options: .regularExpression) != nil
    }

    static func isCompatible(_ release: SignedAppRelease, with system: OperatingSystemVersion) -> Bool {
        let parts = release.minimumSystemVersion.split(separator: ".").compactMap { Int($0) }
        guard parts.count >= 2 else { return false }
        let required = (parts[0], parts[1], parts.count == 3 ? parts[2] : 0)
        return (system.majorVersion, system.minorVersion, system.patchVersion) >= required
    }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func day(_ date: Date) -> String {
        let cal = Calendar.iso8601UTC
        let c = cal.dateComponents([.year,.month,.day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    static func activityBody(secret: Data, day: String, includeInstall: Bool) throws -> Data {
        func token(_ purpose: String) -> String {
            let namespace = "apps.flyjung.kr/dynamic-continent/v1/" + purpose
            return digest(Data(namespace.utf8) + Data([0]) + secret)
        }
        var fields = ["day": day, "activity": token("activity/" + day)]
        if includeInstall { fields["install"] = token("install") }
        return try JSONEncoder().encode(fields)
    }

    static func download(_ release: SignedAppRelease,
                         fetch: @Sendable (URLRequest, Int) async throws -> (Data, HTTPURLResponse) = DistributionHTTP.read) async throws -> Data {
        let url = origin.appendingPathComponent(String(release.packagePath.dropFirst()))
        let (data, response) = try await fetch(URLRequest(url: url), archiveLimit)
        guard response.statusCode == 200, digest(data) == release.sha256 else { throw DistributionError.authentication }
        return data
    }
}

private extension Calendar {
    static var iso8601UTC: Calendar {
        var value = Calendar(identifier: .iso8601)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        return value
    }
}

/// Every request has one serial delegate queue, a byte limit and no HTTP redirects.
final class DistributionHTTP: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let limit: Int
    private var buffer = Data()
    private var error: Error?
    private var continuation: CheckedContinuation<(Data, HTTPURLResponse), Error>?
    private init(limit: Int) { self.limit = limit }

    static func read(_ request: URLRequest, limit: Int) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url, url.scheme == AppDistributionAPI.origin.scheme,
              url.host == AppDistributionAPI.origin.host, url.port == AppDistributionAPI.origin.port,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil
        else { throw DistributionError.invalidResponse }
        let delegate = DistributionHTTP(limit: limit)
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = limit > 16_384 ? 120 : 25
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        let task = session.dataTask(with: request)
        defer { session.finishTasksAndInvalidate() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                // Queue setup before resume/cancel callbacks, including cancellation before start.
                session.delegateQueue.addOperation {
                    delegate.continuation = continuation
                    if task.state == .completed {
                        delegate.continuation = nil
                        continuation.resume(throwing: CancellationError())
                    } else { task.resume() }
                }
            }
        } onCancel: { task.cancel() }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        guard response is HTTPURLResponse, response.expectedContentLength <= Int64(limit) else {
            error = DistributionError.tooLarge
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard error == nil else { return }
        guard data.count <= limit - buffer.count else {
            error = DistributionError.tooLarge
            dataTask.cancel()
            return
        }
        buffer.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError transportError: Error?) {
        guard let continuation else { return }
        self.continuation = nil
        if let error = error ?? transportError { continuation.resume(throwing: error) }
        else if let response = task.response as? HTTPURLResponse { continuation.resume(returning: (buffer, response)) }
        else { continuation.resume(throwing: DistributionError.invalidResponse) }
    }
}
