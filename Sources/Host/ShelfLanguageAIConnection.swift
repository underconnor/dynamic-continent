import Foundation
import Security

enum ShelfAskAIProvider: String, CaseIterable, Sendable {
    case apple, ollama, compatible

    var title: String {
        switch self {
        case .apple: "Apple Intelligence"
        case .ollama: "Ollama"
        case .compatible: DCText("OpenAI 호환 서버")
        }
    }

    func connection(address: String, model: String) throws -> ShelfAskAIConnection {
        guard self != .apple else { return .apple }
        let endpoint = try ShelfAskAIEndpoint(address)
        let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.utf8.count <= 256,
              name.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw ShelfAskAIProblem.invalidModel
        }
        return .server(.init(provider: self, endpoint: endpoint, model: name))
    }
}

enum ShelfAskAIConnection: Equatable, Sendable {
    case apple
    case server(Server)

    struct Server: Equatable, Sendable {
        let provider: ShelfAskAIProvider
        let endpoint: ShelfAskAIEndpoint
        let model: String
    }

    var title: String {
        switch self {
        case .apple: ShelfAskAIProvider.apple.title
        case .server(let server): "\(server.provider.title) · \(server.model)"
        }
    }
}

struct ShelfAskAIEndpoint: Equatable, Sendable {
    let url: URL

    init(_ address: String) throws {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard address.utf8.count <= 2_048,
              address.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
              var components = URLComponents(string: address),
              let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased(), !host.isEmpty,
              components.user == nil, components.password == nil,
              components.percentEncodedQuery == nil, components.percentEncodedFragment == nil,
              components.port.map({ (1 ... 65_535).contains($0) }) ?? true,
              scheme == "https" || (scheme == "http" && ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host)) else {
            throw ShelfAskAIProblem.invalidAddress
        }
        guard !components.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else {
            throw ShelfAskAIProblem.invalidAddress
        }
        components.scheme = scheme
        components.host = host
        if (scheme == "https" && components.port == 443) || (scheme == "http" && components.port == 80) {
            components.port = nil
        }
        while components.percentEncodedPath.hasSuffix("/") { components.percentEncodedPath.removeLast() }
        guard let url = components.url else { throw ShelfAskAIProblem.invalidAddress }
        self.url = url
    }

    func baseURL(for provider: ShelfAskAIProvider) -> URL {
        switch provider {
        case .ollama:
            url.lastPathComponent == "api" ? url : url.appending(path: "api")
        case .compatible:
            url.path.isEmpty ? url.appending(path: "v1") : url
        case .apple:
            url
        }
    }

    func url(for provider: ShelfAskAIProvider, resource: String) -> URL {
        baseURL(for: provider).appending(path: resource)
    }
}

enum ShelfAskAIProblem: Error, Equatable {
    case invalidAddress, invalidModel, invalidPrompt, invalidKey, keychain
    case unreachable, rejected, modelNotFound, unauthorized, rateLimited, invalidResponse, emptyAnswer

    var message: String {
        switch self {
        case .invalidAddress: DCText("올바른 HTTPS 서버 주소를 입력하세요. 이 Mac의 로컬 서버에는 HTTP도 사용할 수 있습니다.")
        case .invalidModel: DCText("유효한 모델 이름을 입력하세요.")
        case .invalidPrompt: DCText("질문, 문맥 또는 기본 지침을 줄여서 다시 시도해 주세요.")
        case .invalidKey: DCText("올바른 API 키를 입력하세요.")
        case .keychain: DCText("키체인의 API 키에 접근하지 못했습니다.")
        case .unreachable: DCText("AI 서버에 연결할 수 없습니다. 서버 상태와 주소를 확인하세요.")
        case .rejected: DCText("AI 서버가 요청을 거절했습니다. 모델과 서버 설정을 확인하세요.")
        case .modelNotFound: DCText("AI 서버에서 모델이나 요청 경로를 찾을 수 없습니다.")
        case .unauthorized: DCText("AI 서버 인증에 실패했습니다. 연결 설정에서 API 키를 확인하세요.")
        case .rateLimited: DCText("AI 서버의 사용 한도에 도달했습니다. 잠시 후 다시 시도하세요.")
        case .invalidResponse: DCText("AI 서버가 읽을 수 없는 응답을 반환했습니다.")
        case .emptyAnswer: DCText("모델이 빈 답변을 반환했습니다.")
        }
    }
}

struct ShelfAskAIKeychain: Sendable {
    static let shared = Self(service: "kr.flyjung.DynamicContinent.ask-ai")

    let service: String

    private func query(for endpoint: ShelfAskAIEndpoint) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: endpoint.baseURL(for: .compatible).absoluteString]
    }

    func read(for endpoint: ShelfAskAIEndpoint) throws -> String? {
        var request = query(for: endpoint)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let key = String(data: data, encoding: .utf8) else { throw ShelfAskAIProblem.keychain }
        return key
    }

    func save(_ input: String, for endpoint: ShelfAskAIEndpoint) throws {
        let key = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.utf8.count <= 4_096,
              key.utf8.allSatisfy({ (33 ... 126).contains($0) }) else { throw ShelfAskAIProblem.invalidKey }
        let request = query(for: endpoint)
        let data = Data(key.utf8)
        var status = SecItemUpdate(request as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var newItem = request
            newItem[kSecValueData as String] = data
            status = SecItemAdd(newItem as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw ShelfAskAIProblem.keychain }
    }

    func remove(for endpoint: ShelfAskAIEndpoint) throws {
        let status = SecItemDelete(query(for: endpoint) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw ShelfAskAIProblem.keychain }
    }
}

enum ShelfAskAIHTTPClient {
    private struct Message: Codable {
        let role: String
        let content: String
    }

    private struct OllamaRequest: Encodable {
        let model: String
        let messages: [Message]
        let stream = false
        let options = ["num_predict": ShelfAskAIService.responseTokenLimit]
    }

    private struct CompatibleRequest: Encodable {
        let model: String
        let messages: [Message]
        let stream = false
        let maxTokens: Int?
        let maxCompletionTokens: Int?

        enum CodingKeys: String, CodingKey {
            case model, messages, stream
            case maxTokens = "max_tokens"
            case maxCompletionTokens = "max_completion_tokens"
        }
    }

    private struct OllamaResponse: Decodable {
        struct Reply: Decodable { let content: String }
        let message: Reply
    }

    private struct CompatibleResponse: Decodable {
        struct Choice: Decodable {
            struct Reply: Decodable { let content: String? }
            let message: Reply
        }
        let choices: [Choice]
    }

    private struct OllamaModels: Decodable {
        struct Model: Decodable { let name: String }
        let models: [Model]
    }

    private final class RedirectBlocker: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForResource = 120
        return URLSession(configuration: configuration, delegate: RedirectBlocker(), delegateQueue: nil)
    }()

    static func ollamaModels(at endpoint: ShelfAskAIEndpoint) async throws -> [String] {
        let request = URLRequest(url: endpoint.url(for: .ollama, resource: "tags"), timeoutInterval: 10)
        let models = try await decode(OllamaModels.self, for: request).models
        return Set(models.map(\.name)).sorted()
    }

    static func answer(_ prompt: ShelfAskAIService.Prompt, server: ShelfAskAIConnection.Server,
                       key: String?) async throws -> String {
        let messages = [Message(role: "system", content: prompt.instructions), Message(role: "user", content: prompt.input)]
        let usesOllama = server.provider == .ollama
        let url = server.endpoint.url(for: server.provider, resource: usesOllama ? "chat" : "chat/completions")
        var request = URLRequest(url: url, timeoutInterval: 90)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let key { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        let encoder = JSONEncoder()
        if usesOllama {
            request.httpBody = try encoder.encode(OllamaRequest(model: server.model, messages: messages))
            let reply = try await decode(OllamaResponse.self, for: request)
            return try ShelfAskAIService.checkedAnswer(reply.message.content)
        }
        let usesOpenAI = url.host == "api.openai.com"
        let limit = ShelfAskAIService.responseTokenLimit
        request.httpBody = try encoder.encode(CompatibleRequest(model: server.model, messages: messages,
                                                                 maxTokens: usesOpenAI ? nil : limit,
                                                                 maxCompletionTokens: usesOpenAI ? limit : nil))
        let reply = try await decode(CompatibleResponse.self, for: request)
        return try ShelfAskAIService.checkedAnswer(reply.choices.first?.message.content ?? "")
    }

    private static func decode<Response: Decodable>(_ type: Response.Type, for request: URLRequest) async throws -> Response {
        try Task.checkCancellation()
        let (bytes, response): (URLSession.AsyncBytes, URLResponse)
        do {
            (bytes, response) = try await session.bytes(for: request)
        } catch {
            try Task.checkCancellation()
            throw ShelfAskAIProblem.unreachable
        }
        guard let response = response as? HTTPURLResponse else { throw ShelfAskAIProblem.invalidResponse }
        let maximumBytes = 1_048_576
        switch response.statusCode {
        case 200 ... 299: break
        case 401, 403: throw ShelfAskAIProblem.unauthorized
        case 404: throw ShelfAskAIProblem.modelNotFound
        case 429: throw ShelfAskAIProblem.rateLimited
        default: throw ShelfAskAIProblem.rejected
        }
        guard response.expectedContentLength <= maximumBytes else { throw ShelfAskAIProblem.invalidResponse }
        var data = Data()
        for try await byte in bytes {
            guard data.count < maximumBytes else { throw ShelfAskAIProblem.invalidResponse }
            data.append(byte)
        }
        try Task.checkCancellation()
        guard let decoded = try? JSONDecoder().decode(type, from: data) else { throw ShelfAskAIProblem.invalidResponse }
        return decoded
    }
}
