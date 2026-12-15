import Foundation

/// One message in a chat request.
public struct ChatMessage: Sendable, Equatable {
    public enum Role: String, Sendable { case system, user, assistant }

    public enum Part: Sendable, Equatable {
        case text(String)
        /// A JPEG picture, sent inline. Keep it small (see ServerProfile.imageLongEdge).
        case jpeg(Data)
    }

    public var role: Role
    public var parts: [Part]

    public init(_ role: Role, _ text: String) {
        self.role = role
        self.parts = [.text(text)]
    }

    public init(_ role: Role, parts: [Part]) {
        self.role = role
        self.parts = parts
    }

    /// All the text in the message, for checking what the model was given.
    public var text: String {
        parts.compactMap { if case .text(let t) = $0 { return t } else { return nil } }.joined(separator: "\n")
    }

    var json: JSONValue {
        if parts.count == 1, case .text(let text) = parts[0] {
            return ["role": .string(role.rawValue), "content": .string(text)]
        }
        let content: [JSONValue] = parts.map { part in
            switch part {
            case .text(let text):
                return ["type": "text", "text": .string(text)]
            case .jpeg(let data):
                return ["type": "image_url",
                        "image_url": ["url": .string("data:image/jpeg;base64," + data.base64EncodedString())]]
            }
        }
        return ["role": .string(role.rawValue), "content": .array(content)]
    }
}

/// A chat completion request.
public struct ChatRequest: Sendable, Equatable {
    public var model: String
    public var messages: [ChatMessage]
    public var temperature: Double?
    public var maxTokens: Int?
    /// Asks for JSON matching a schema. Not every server passes this on to
    /// the model; when it refuses, send the request again without it.
    public var jsonSchema: (name: String, schema: JSONValue)?

    public init(model: String, messages: [ChatMessage], temperature: Double? = 0.2, maxTokens: Int? = nil,
                jsonSchema: (name: String, schema: JSONValue)? = nil) {
        self.model = model
        self.messages = messages
        self.temperature = temperature
        self.maxTokens = maxTokens
        self.jsonSchema = jsonSchema
    }

    public static func == (a: ChatRequest, b: ChatRequest) -> Bool {
        a.model == b.model && a.messages == b.messages && a.temperature == b.temperature && a.maxTokens == b.maxTokens
            && a.jsonSchema?.name == b.jsonSchema?.name && a.jsonSchema?.schema == b.jsonSchema?.schema
    }

    var json: JSONValue {
        var body: [String: JSONValue] = [
            "model": .string(model),
            "messages": .array(messages.map(\.json)),
            "stream": false,
        ]
        if let temperature { body["temperature"] = .number(temperature) }
        if let maxTokens { body["max_tokens"] = .number(Double(maxTokens)) }
        if let jsonSchema {
            body["response_format"] = [
                "type": "json_schema",
                "json_schema": ["name": .string(jsonSchema.name), "strict": true, "schema": jsonSchema.schema],
            ]
        }
        return .object(body)
    }
}

/// What came back from a chat request.
public struct ChatReply: Sendable, Equatable {
    /// The answer, with any thinking text removed.
    public var text: String
    /// The model the server says answered.
    public var model: String
    public var finishReason: String?
    public var promptTokens: Int?
    public var completionTokens: Int?
    /// Seconds from sending to the whole reply.
    public var seconds: Double

    public init(text: String, model: String, finishReason: String? = nil, promptTokens: Int? = nil,
                completionTokens: Int? = nil, seconds: Double = 0) {
        self.text = text
        self.model = model
        self.finishReason = finishReason
        self.promptTokens = promptTokens
        self.completionTokens = completionTokens
        self.seconds = seconds
    }

    /// Drops thinking text a model put in its answer. Thinking that comes
    /// back in its own field (reasoning_content) is never read at all.
    public static func removingThinking(_ text: String) -> String {
        var out = text
        if let close = out.range(of: "</think>", options: .backwards) {
            out = String(out[close.upperBound...])
        }
        if let open = out.range(of: "<think>") {
            out = String(out[..<open.lowerBound])
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// The server's model list.
public struct ModelList: Sendable, Equatable {
    public var ids: [String]
    /// Which address answered: the server address, or the backup.
    public var answeredBy: URL
    public var usedBackup: Bool
    public var seconds: Double
}

public enum AIError: Error, Equatable, CustomStringConvertible {
    case notAllowed(EndpointPolicy.Problem)
    case notSetUp(String)
    case unreachable(String)
    case timedOut
    case http(status: Int, message: String)
    case badReply(String)
    case cancelled

    public var description: String {
        switch self {
        case .notAllowed(let problem): return problem.description
        case .notSetUp(let what): return what
        case .unreachable(let detail): return "The AI server didn't answer (\(detail))."
        case .timedOut: return "The AI server took too long to answer."
        case .http(let status, let message):
            return message.isEmpty ? "The AI server answered with error \(status)." : "The AI server answered with error \(status): \(message)"
        case .badReply(let detail): return "The AI server's reply couldn't be read (\(detail))."
        case .cancelled: return "Cancelled."
        }
    }

    /// Errors that mean the address didn't answer at all, so the backup is worth a try.
    var isConnectionProblem: Bool {
        switch self {
        case .unreachable, .timedOut: return true
        default: return false
        }
    }
}
