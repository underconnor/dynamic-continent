import Foundation
import Security

enum ShelfAskAIProvider: String, Sendable {
    case apple, openai, claude, gemini, ollama, compatible

    static let settingsChoices: [Self] = [.openai, .claude, .gemini, .compatible, .apple]

    struct Preset {
        let address: String
        let model: String
    }

    var preset: Preset? {
        switch self {
        case .openai: Preset(address: "https://api.openai.com/v1", model: "gpt-5.4-mini")
        case .claude: Preset(address: "https://api.anthropic.com/v1", model: "claude-haiku-5-5")
        case .gemini: Preset(address: "https://generativelanguage.googleapis.com/v1beta", model: "gemini-3.5-flash-lite")
        case .apple, .ollama, .compatible: nil
        }
    }

    var title: String {
        switch self {
        case .apple: "Apple Intelligence"
        case .openai: "OpenAI (ChatGPT)"
        case .claude: "Claude"
        case .gemini: "Gemini"
        case .ollama: "Ollama"
        case .compatible: DCText("사용자 지정")
        }
    }

    func connection(address: String, model: String) throws -> ShelfAskAIConnection {
        guard self != .apple else { return .apple }
        if let preset {
            return .server(.init(provider: self, endpoint: try ShelfAskAIEndpoint(preset.address), model: preset.model))
        }
        let endpoint = try ShelfAskAIEndpoint(address)
        let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.utf8.count <= 256,
              name.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw ShelfAskAIProblem.invalidModel
        }
        return .server(.init(provider: self, endpoint: endpoint, model: name))
    }

    func credential(at endpoint: ShelfAskAIEndpoint?) -> ShelfAskAICredential? {
        if preset != nil { return .provider(self) }
        if self == .compatible, let endpoint { return .custom(endpoint) }
        return nil
    }
}

enum ShelfAskAIConnection: Equatable, Sendable {
    case apple
    case server(Server)

    struct Server: Equatable, Sendable {
        let provider: ShelfAskAIProvider
        let endpoint: ShelfAskAIEndpoint
        let model: String

        var credential: ShelfAskAICredential? { provider.credential(at: endpoint) }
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
        case .apple, .openai, .claude, .gemini:
            url
        }
    }

    func url(for provider: ShelfAskAIProvider, resource: String) -> URL {
        baseURL(for: provider).appending(path: resource)
    }
}

enum ShelfAskAIProblem: Error, Equatable {
    case invalidAddress, invalidModel, invalidPrompt, invalidKey, missingKey, keychain
    case unreachable, rejected, modelNotFound, unauthorized, rateLimited, serverUnavailable, invalidResponse, emptyAnswer

    var message: String {
        switch self {
        case .invalidAddress: DCText("올바른 HTTPS 서버 주소를 입력하세요. 이 Mac의 로컬 서버에는 HTTP도 사용할 수 있습니다.")
        case .invalidModel: DCText("유효한 모델 이름을 입력하세요.")
        case .invalidPrompt: DCText("질문, 문맥 또는 기본 지침을 줄여서 다시 시도해 주세요.")
        case .invalidKey: DCText("올바른 API 키를 입력하세요.")
        case .missingKey: DCText("AI 설정에서 선택한 제공자의 API 키를 저장하세요.")
        case .keychain: DCText("키체인의 API 키에 접근하지 못했습니다.")
        case .unreachable: DCText("AI 서버에 연결할 수 없습니다. 서버 상태와 주소를 확인하세요.")
        case .rejected: DCText("AI 서버가 요청을 거절했습니다. 모델과 서버 설정을 확인하세요.")
        case .modelNotFound: DCText("AI 서버에서 모델이나 요청 경로를 찾을 수 없습니다.")
        case .unauthorized: DCText("AI 서버 인증에 실패했습니다. AI 설정에서 API 키를 확인하세요.")
        case .rateLimited: DCText("AI 서버의 사용 한도에 도달했습니다. 잠시 후 다시 시도하세요.")
        case .serverUnavailable: DCText("AI 서버가 일시적으로 응답하지 않습니다. 잠시 후 다시 시도하세요.")
        case .invalidResponse: DCText("AI 서버가 읽을 수 없는 응답을 반환했습니다.")
        case .emptyAnswer: DCText("모델이 빈 답변을 반환했습니다.")
        }
    }
}

enum ShelfAskAICredential: Sendable {
    case provider(ShelfAskAIProvider)
    case custom(ShelfAskAIEndpoint)

    var account: String {
        switch self {
        case .provider(let provider): "provider:\(provider.rawValue)"
        case .custom(let endpoint): endpoint.baseURL(for: .compatible).absoluteString
        }
    }
}

struct ShelfAskAIKeychain: Sendable {
    static let shared = Self(service: "kr.flyjung.DynamicContinent.ask-ai")

    let service: String

    private func query(for credential: ShelfAskAICredential) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: credential.account]
    }

    func read(for credential: ShelfAskAICredential) throws -> String? {
        var request = query(for: credential)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let key = String(data: data, encoding: .utf8) else { throw ShelfAskAIProblem.keychain }
        return key
    }

    func save(_ input: String, for credential: ShelfAskAICredential) throws {
        let key = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.utf8.count <= 4_096,
              key.utf8.allSatisfy({ (33 ... 126).contains($0) }) else { throw ShelfAskAIProblem.invalidKey }
        let request = query(for: credential)
        let data = Data(key.utf8)
        var status = SecItemUpdate(request as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var newItem = request
            newItem[kSecValueData as String] = data
            status = SecItemAdd(newItem as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw ShelfAskAIProblem.keychain }
    }

    func remove(for credential: ShelfAskAICredential) throws {
        let status = SecItemDelete(query(for: credential) as CFDictionary)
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
        let reasoningEffort: String?
        let store: Bool?

        enum CodingKeys: String, CodingKey {
            case model, messages, stream, store
            case maxTokens = "max_tokens"
            case maxCompletionTokens = "max_completion_tokens"
            case reasoningEffort = "reasoning_effort"
        }
    }

    private struct ClaudeRequest: Encodable {
        let model: String
        let messages: [Message]
        let system: String
        let maxTokens = ShelfAskAIService.responseTokenLimit
        let thinking = ["type": "disabled"]

        enum CodingKeys: String, CodingKey {
            case model, messages, system, thinking
            case maxTokens = "max_tokens"
        }
    }

    private struct ClaudeResponse: Decodable {
        struct Block: Decodable {
            let type: String
            let text: String?
        }
        let content: [Block]
    }

    private struct GeminiContent: Codable {
        struct Part: Codable {
            let text: String?
            let thought: Bool?
        }
        let role: String?
        let parts: [Part]
    }

    private struct GeminiRequest: Encodable {
        struct Generation: Encodable {
            let maxOutputTokens = ShelfAskAIService.responseTokenLimit
            let thinkingConfig = ["thinkingLevel": "MINIMAL"]
        }
        let systemInstruction: GeminiContent
        let contents: [GeminiContent]
        let generationConfig = Generation()
    }

    private struct GeminiResponse: Decodable {
        struct Candidate: Decodable { let content: GeminiContent? }
        let candidates: [Candidate]?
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
        if server.provider.preset != nil && key == nil { throw ShelfAskAIProblem.missingKey }
        let resource: String
        switch server.provider {
        case .openai, .compatible: resource = "chat/completions"
        case .claude: resource = "messages"
        case .gemini: resource = "models/\(server.model):generateContent"
        case .ollama: resource = "chat"
        case .apple: throw ShelfAskAIProblem.invalidAddress
        }
        let url = server.endpoint.url(for: server.provider, resource: resource)
        var request = URLRequest(url: url, timeoutInterval: 90)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let key {
            if server.provider == .gemini {
                request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            } else {
                request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            }
        }
        let encoder = JSONEncoder()
        let userMessage = Message(role: "user", content: prompt.input)
        let answer: String
        switch server.provider {
        case .ollama:
            let messages = [Message(role: "system", content: prompt.instructions), userMessage]
            request.httpBody = try encoder.encode(OllamaRequest(model: server.model, messages: messages))
            answer = try await decode(OllamaResponse.self, for: request).message.content
        case .openai, .compatible:
            let isPreset = server.provider == .openai
            let usesModernLimit = isPreset || url.host == "api.openai.com"
            let instructionRole = isPreset ? "developer" : "system"
            let messages = [Message(role: instructionRole, content: prompt.instructions), userMessage]
            let limit = ShelfAskAIService.responseTokenLimit
            request.httpBody = try encoder.encode(CompatibleRequest(model: server.model, messages: messages,
                                                                     maxTokens: usesModernLimit ? nil : limit,
                                                                     maxCompletionTokens: usesModernLimit ? limit : nil,
                                                                     reasoningEffort: isPreset ? "none" : nil,
                                                                     store: isPreset ? false : nil))
            answer = try await decode(CompatibleResponse.self, for: request).choices.first?.message.content ?? ""
        case .claude:
            request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
            request.httpBody = try encoder.encode(ClaudeRequest(model: server.model, messages: [userMessage], system: prompt.instructions))
            let reply = try await decode(ClaudeResponse.self, for: request)
            answer = reply.content.filter { $0.type == "text" }.compactMap(\.text).joined(separator: "\n")
        case .gemini:
            let instructions = GeminiContent(role: nil, parts: [.init(text: prompt.instructions, thought: nil)])
            let input = GeminiContent(role: "user", parts: [.init(text: prompt.input, thought: nil)])
            request.httpBody = try encoder.encode(GeminiRequest(systemInstruction: instructions, contents: [input]))
            let reply = try await decode(GeminiResponse.self, for: request)
            answer = reply.candidates?.first?.content?.parts.filter { $0.thought != true }.compactMap(\.text).joined(separator: "\n") ?? ""
        case .apple:
            throw ShelfAskAIProblem.invalidAddress
        }
        return try ShelfAskAIService.checkedAnswer(answer)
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
        case 408, 500 ... 599: throw ShelfAskAIProblem.serverUnavailable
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
