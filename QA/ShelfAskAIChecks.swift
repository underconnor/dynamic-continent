import Foundation
import FoundationModels

struct AskAICheckFailure: Error {
    let message: String
}

func check(_ condition: Bool, _ message: String) throws {
    if !condition { throw AskAICheckFailure(message: message) }
}

@main
struct ShelfAskAIChecks {
    @MainActor static func main() async throws {
        try check(ShelfAskAIProvider.openai.title == "OpenAI API", "The OpenAI preset must use its API label")
        let address = "http://127.0.0.1:\(CommandLine.arguments[1])"
        let endpoint = try ShelfAskAIEndpoint(address + "/api/")
        for invalid in ["http://example.invalid", "file:///tmp/server", "https://user:pass@example.invalid", "https://example.invalid?key=x",
                        "https://example.invalid/v1/%2e%2e", "http://127.0.0.1:70000"] {
            do {
                _ = try ShelfAskAIEndpoint(invalid)
                throw AskAICheckFailure(message: "Accepted invalid address")
            } catch ShelfAskAIProblem.invalidAddress {}
        }
        let secure = try ShelfAskAIEndpoint(" HTTPS://EXAMPLE.INVALID:443/v1/ ")
        try check(secure.url.absoluteString == "https://example.invalid/v1", "HTTPS address was not normalized")
        let secureWithoutPath = try ShelfAskAIEndpoint("https://example.invalid")
        try check(secure.baseURL(for: .compatible) == secureWithoutPath.baseURL(for: .compatible),
                  "The default and explicit compatible paths were not canonicalized together")
        let ipv6 = try ShelfAskAIEndpoint("http://[::1]:11434")
        try check(ipv6.url.absoluteString == "http://[::1]:11434", "IPv6 loopback was not accepted")

        let apple = try ShelfAskAIProvider.apple.connection(address: "", model: "")
        try check(apple == .apple, "Apple requires server settings")
        let barePrompt = ShelfAskAIService.Prompt(question: " What is 2 + 2? ", context: " ", customInstructions: " ")
        try barePrompt.validate()
        try check(barePrompt.input == "What is 2 + 2?", "Empty context changed a default question")
        try check(barePrompt.instructions == ShelfAskAIService.defaultInstructions, "Default instructions were lost")
        let prompt = ShelfAskAIService.Prompt(question: "What is the fixture material?", context: "Fixture material: paper.",
                                             customInstructions: "Use one sentence.")
        do {
            let invalid = ShelfAskAIService.Prompt(question: prompt.question, context: String(repeating: "x", count: 1_201),
                                                   customInstructions: "")
            _ = try await ShelfAskAIService.answer(invalid, using: .apple)
            throw AskAICheckFailure(message: "Accepted oversized context")
        } catch ShelfAskAIProblem.invalidPrompt {}

        let models = try await ShelfAskAIHTTPClient.ollamaModels(at: endpoint)
        try check(models == ["a:latest", "fixture:latest"], "Model discovery did not sort and de-duplicate")
        try check(ShelfAskAIProvider(rawValue: "ollama") == .ollama && !ShelfAskAIProvider.settingsChoices.contains(.ollama),
                  "The legacy Ollama value lost compatibility or became a prominent choice")
        let ollama = try ShelfAskAIProvider.ollama.connection(address: address, model: " fixture:latest ")
        let ollamaAnswer = try await ShelfAskAIService.answer(prompt, using: ollama)
        try check(ollamaAnswer == "Paper.", "Unexpected Ollama answer")

        guard case .server(let compatible) = try ShelfAskAIProvider.compatible.connection(address: address + "/v1/", model: "fixture-model"),
              case .server(let noPath) = try ShelfAskAIProvider.compatible.connection(address: address, model: "fixture-model") else {
            throw AskAICheckFailure(message: "Compatible connection was not created")
        }
        let key = try verifyKeychain(bare: noPath.endpoint, versioned: compatible.endpoint, address: address)
        let compatibleAnswer = try await ShelfAskAIHTTPClient.answer(prompt, server: compatible, key: key)
        let anonymousAnswer = try await ShelfAskAIHTTPClient.answer(barePrompt, server: noPath, key: nil)
        try check(compatibleAnswer == "Paper." && anonymousAnswer == "Four.", "Unexpected compatible answer")
        do {
            _ = try await ShelfAskAIHTTPClient.answer(prompt, server: compatible, key: "synthetic-refused-key")
            throw AskAICheckFailure(message: "Rejected credentials did not return an error")
        } catch ShelfAskAIProblem.unauthorized {
            let message = ShelfAskAIService.problem(for: ShelfAskAIProblem.unauthorized)
            try check(!message.contains("synthetic-refused-key"), "Auth error exposed the credential")
            try check(ShelfAskAIService.recovery(for: ShelfAskAIProblem.unauthorized) == .settings,
                      "Authentication error suggested retry")
        }
        try await verifyPresets(address: address, prompt: prompt)

        let request = ShelfLanguageRequest()
        request.draft = prompt.question
        request.submit(askAI: .init(prompt: prompt, connection: ollama))
        guard let submission = request.submission else { throw AskAICheckFailure(message: "Request did not submit") }
        request.draft = "Edited while generating"
        request.finish(submission, with: .text(ollamaAnswer))
        try check(submission.askAI?.prompt.context == prompt.context, "The submitted context was not captured")
        try check(request.isPreviousResult, "An edited question did not mark the answer as previous")
        request.submit(askAI: .init(prompt: prompt, connection: ollama))
        guard let cancelled = request.submission else { throw AskAICheckFailure(message: "Request did not submit again") }
        request.reset()
        request.finish(cancelled, with: .text("Stale"))
        try check(request.completion == nil, "Cancelled work replaced the current state")

        for (model, expected): (String, ShelfAskAIProblem) in [("redirect", .rejected), ("absent", .modelNotFound),
                                                               ("overloaded", .serverUnavailable),
                                                               ("corrupt", .invalidResponse), ("blank", .emptyAnswer)] {
            let connection = try ShelfAskAIProvider.ollama.connection(address: address, model: model)
            do {
                _ = try await ShelfAskAIService.answer(barePrompt, using: connection)
                throw AskAICheckFailure(message: "An invalid response was presented as an answer")
            } catch let error as ShelfAskAIProblem {
                try check(error == expected, "Incorrect server error classification")
            }
        }

        try check(ShelfAskAIService.recovery(for: ShelfAskAIProblem.serverUnavailable) == .retry,
                  "A temporary service failure suggested settings")
        try check(ShelfAskAIService.recovery(for: ShelfAskAIProblem.modelNotFound) == .settings,
                  "A missing model suggested retry")

        let slow = try ShelfAskAIProvider.ollama.connection(address: address, model: "slow")
        let pending = Task { try await ShelfAskAIService.answer(barePrompt, using: slow) }
        try await Task.sleep(for: .milliseconds(150))
        pending.cancel()
        do {
            _ = try await pending.value
            throw AskAICheckFailure(message: "Cancelled network request returned an answer")
        } catch is CancellationError {}

        if SystemLanguageModel.default.isAvailable {
            let result = try await ShelfAskAIService.answer(barePrompt, using: apple)
            try check(result.contains("4") || result.localizedCaseInsensitiveContains("four"), "Unexpected Apple response to synthetic arithmetic")
            print("Ask AI Apple model: generated and verified a synthetic answer")
        } else {
            print("Ask AI Apple model: unavailable (\(SystemLanguageModel.default.availability.shelfStatus))")
        }
        print("Ask AI configuration, request snapshots, HTTP, and cancellation passed")
    }

    private static func verifyKeychain(bare: ShelfAskAIEndpoint, versioned: ShelfAskAIEndpoint, address: String) throws -> String {
        let service = ShelfAskAIKeychain(service: "kr.flyjung.DynamicContinent.QA.AskAI.\(UUID().uuidString)")
        let other = ShelfAskAICredential.custom(try ShelfAskAIEndpoint(address + "/tenant/v1/"))
        let bare = ShelfAskAICredential.custom(bare)
        let versioned = ShelfAskAICredential.custom(versioned)
        defer {
            try? service.remove(for: bare)
            try? service.remove(for: other)
        }
        try check(try service.read(for: bare) == nil, "New QA namespace has a key")
        try service.save(" synthetic-original-key ", for: bare)
        try check(try service.read(for: versioned) == "synthetic-original-key", "Explicit /v1 alias could not read a saved key")
        try service.save("synthetic-other-key", for: other)
        try service.save("synthetic-key", for: versioned)
        guard let key = try service.read(for: bare) else { throw AskAICheckFailure(message: "Alias update lost the key") }
        try check(key == "synthetic-key", "Alias update did not replace the same key")
        try service.remove(for: versioned)
        try check(try service.read(for: bare) == nil && service.read(for: versioned) == nil, "Alias deletion left a saved key")
        try check(try service.read(for: other) == "synthetic-other-key", "Alias deletion affected another API base path")
        try service.remove(for: other)
        try check(try service.read(for: other) == nil, "The separate QA key was not deleted")
        print("Ask AI macOS Keychain: create, read, update and delete passed in a unique synthetic namespace")
        return key
    }

    @MainActor private static func verifyPresets(address: String, prompt: ShelfAskAIService.Prompt) async throws {
        let service = ShelfAskAIKeychain(service: "kr.flyjung.DynamicContinent.QA.AskAI.Presets.\(UUID().uuidString)")
        let expected = [
            (ShelfAskAIProvider.openai, "https://api.openai.com/v1", "gpt-5.4-mini", "OpenAI answer."),
            (.claude, "https://api.anthropic.com/v1", "claude-haiku-5-5", "Claude answer.\nSecond text block."),
            (.gemini, "https://generativelanguage.googleapis.com/v1beta", "gemini-3.5-flash-lite", "Gemini answer.")
        ]
        defer {
            for (provider, _, _, _) in expected { try? service.remove(for: .provider(provider)) }
        }
        for (provider, _, _, _) in expected {
            try check(try service.read(for: .provider(provider)) == nil, "The isolated provider already has a key")
            try service.save("synthetic-\(provider.rawValue)-key", for: .provider(provider))
        }
        for (provider, publicEndpoint, model, expectedAnswer) in expected {
            guard case .server(let configured) = try provider.connection(address: "", model: "") else {
                throw AskAICheckFailure(message: "The preset requires a manually entered endpoint")
            }
            try check(configured.endpoint.url.absoluteString == publicEndpoint && configured.model == model,
                      "The preset endpoint or default model changed unexpectedly")
            let testEndpoint = try ShelfAskAIEndpoint(address + "/\(provider.rawValue)" + configured.endpoint.url.path)
            let mock = ShelfAskAIConnection.Server(provider: provider, endpoint: testEndpoint, model: configured.model)
            let answer = try await ShelfAskAIService.answer(prompt, using: .server(mock), keychain: service)
            try check(answer == expectedAnswer, "The parser returned unexpected provider content")
            try service.remove(for: .provider(provider))
            do {
                _ = try await ShelfAskAIService.answer(prompt, using: .server(mock), keychain: service)
                throw AskAICheckFailure(message: "A preset sent a request without its provider-specific key")
            } catch ShelfAskAIProblem.missingKey {}
        }
        print("OpenAI, Claude and Gemini request formats and provider-scoped Keychain items passed against loopback fixtures")
    }
}
