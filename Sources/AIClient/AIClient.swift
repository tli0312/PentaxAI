import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Talks to one OpenAI-compatible server (LiteLLM, Ollama, LM Studio, vLLM
/// and others). It tries the server address first and the backup address
/// when the first doesn't answer, and remembers which one worked until the
/// app quits or the settings change.
public actor AIClient {
    public let primary: URL
    public let backup: URL?
    private let apiKey: String?
    private let session: URLSession
    /// The address that answered last, once one has.
    private var working: URL?

    /// How long to wait for the server to answer at all.
    public static let connectTimeout: TimeInterval = 3
    /// For the quick model: anything you wait on while looking at the screen.
    public static let quickTimeout: TimeInterval = 30
    /// For the careful model, which thinks before it answers.
    public static let carefulTimeout: TimeInterval = 120

    public init(primary: URL, backup: URL?, apiKey: String?, session: URLSession = .shared) {
        self.primary = primary
        self.backup = backup
        let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.apiKey = (key?.isEmpty ?? true) ? nil : key
        self.session = session
    }

    /// A client for a profile, after checking its addresses are allowed.
    public static func make(_ profile: ServerProfile, apiKey: String?, session: URLSession = .shared) -> Result<AIClient, AIError> {
        let primary: URL
        switch EndpointPolicy.check(profile.serverURL, allowPublic: profile.allowPublicAddress) {
        case .success(let url): primary = url
        case .failure(let problem): return .failure(.notAllowed(problem))
        }
        var backup: URL?
        if !profile.backupURL.trimmingCharacters(in: .whitespaces).isEmpty {
            switch EndpointPolicy.check(profile.backupURL, allowPublic: profile.allowPublicAddress) {
            case .success(let url): backup = url
            case .failure(let problem): return .failure(.notAllowed(problem))
            }
        }
        return .success(AIClient(primary: primary, backup: backup, apiKey: apiKey, session: session))
    }

    // MARK: Model list

    /// GET /models. Used by Test Connection, the model pickers and the
    /// status dot. Tries the backup address when the server address fails.
    public func models(timeout: TimeInterval = connectTimeout) async throws -> ModelList {
        var lastError: AIError = .unreachable("no address")
        for base in order() {
            let start = Date()
            do {
                let value = try await send(base: base, path: "models", body: nil, timeout: timeout)
                let ids = (value["data"]?.arrayValue ?? []).compactMap { $0["id"]?.stringValue }
                working = base
                return ModelList(ids: Array(Set(ids)).sorted(), answeredBy: base, usedBackup: base != primary,
                                 seconds: Date().timeIntervalSince(start))
            } catch let error as AIError where error.isConnectionProblem {
                lastError = error
                if working == base { working = nil }
                continue
            }
        }
        throw lastError
    }

    // MARK: Chat

    public func chat(_ request: ChatRequest, timeout: TimeInterval = quickTimeout) async throws -> ChatReply {
        let base = try await workingBase()
        let start = Date()
        let value: JSONValue
        do {
            value = try await send(base: base, path: "chat/completions", body: request.json, timeout: timeout)
        } catch let error as AIError where error.isConnectionProblem && backup != nil {
            // The address that worked has stopped answering: find one again, once.
            working = nil
            let again = try await workingBase()
            guard again != base else { throw error }
            value = try await send(base: again, path: "chat/completions", body: request.json, timeout: timeout)
        }
        return try Self.parseChat(value, seconds: Date().timeIntervalSince(start), requestedModel: request.model)
    }

    static func parseChat(_ value: JSONValue, seconds: Double, requestedModel: String) throws -> ChatReply {
        guard let choice = value["choices"]?[0], let message = choice["message"] else {
            throw AIError.badReply("no choices")
        }
        // Content is a string on most servers, or a list of text parts.
        // Thinking in its own field (reasoning_content, reasoning) is skipped.
        var text = ""
        if let string = message["content"]?.stringValue {
            text = string
        } else if let parts = message["content"]?.arrayValue {
            text = parts.compactMap { $0["text"]?.stringValue }.joined()
        }
        let usage = value["usage"]
        return ChatReply(text: ChatReply.removingThinking(text),
                         model: value["model"]?.stringValue ?? requestedModel,
                         finishReason: choice["finish_reason"]?.stringValue,
                         promptTokens: usage?["prompt_tokens"]?.doubleValue.map { Int($0) },
                         completionTokens: usage?["completion_tokens"]?.doubleValue.map { Int($0) },
                         seconds: seconds)
    }

    // MARK: Embeddings

    /// POST /embeddings. One vector per text.
    public func embed(_ texts: [String], model: String, timeout: TimeInterval = quickTimeout) async throws -> [[Double]] {
        let base = try await workingBase()
        let body: JSONValue = [
            "model": .string(model),
            "input": .array(texts.map { .string($0) }),
            "encoding_format": "float",
        ]
        let value = try await send(base: base, path: "embeddings", body: body, timeout: timeout)
        guard let data = value["data"]?.arrayValue else { throw AIError.badReply("no data") }
        let vectors = data.map { ($0["embedding"]?.arrayValue ?? []).compactMap(\.doubleValue) }
        guard vectors.count == texts.count, vectors.allSatisfy({ !$0.isEmpty }) else {
            throw AIError.badReply("expected \(texts.count) vectors")
        }
        return vectors
    }

    // MARK: Sending

    private func order() -> [URL] {
        var list = [primary]
        if let backup { list.append(backup) }
        if let working, let index = list.firstIndex(of: working), index > 0 {
            list.remove(at: index)
            list.insert(working, at: 0)
        }
        return list
    }

    private func workingBase() async throws -> URL {
        if let working { return working }
        if backup == nil {
            working = primary
            return primary
        }
        return try await models().answeredBy
    }

    private func send(base: URL, path: String, body: JSONValue?, timeout: TimeInterval) async throws -> JSONValue {
        var request = URLRequest(url: base.appendingPathComponent(path))
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let apiKey { request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        } else {
            request.httpMethod = "GET"
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            throw Self.map(error)
        } catch is CancellationError {
            throw AIError.cancelled
        }
        guard let http = response as? HTTPURLResponse else { throw AIError.badReply("not an HTTP reply") }
        guard (200..<300).contains(http.statusCode) else {
            throw AIError.http(status: http.statusCode, message: Self.errorMessage(data))
        }
        do {
            return try JSONDecoder().decode(JSONValue.self, from: data)
        } catch {
            throw AIError.badReply("not JSON")
        }
    }

    static func map(_ error: URLError) -> AIError {
        switch error.code {
        case .timedOut: return .timedOut
        case .cancelled: return .cancelled
        case .cannotFindHost, .dnsLookupFailed: return .unreachable("the name wasn't found")
        case .cannotConnectToHost: return .unreachable("nothing is listening at that address and port")
        case .notConnectedToInternet: return .unreachable("this Mac isn't on a network")
        case .networkConnectionLost: return .unreachable("the connection dropped")
        case .appTransportSecurityRequiresSecureConnection:
            return .unreachable("macOS blocked plain http to this address; use the server's IP address or a local name")
        default: return .unreachable(error.localizedDescription)
        }
    }

    /// The server's own words, from {"error": {"message": ...}} or the start of the body.
    static func errorMessage(_ data: Data) -> String {
        if let value = try? JSONDecoder().decode(JSONValue.self, from: data) {
            if let message = value["error"]?["message"]?.stringValue { return String(message.prefix(300)) }
            if let message = value["error"]?.stringValue { return String(message.prefix(300)) }
            if let message = value["detail"]?.stringValue { return String(message.prefix(300)) }
        }
        let text = String(decoding: data.prefix(300), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text
    }
}
