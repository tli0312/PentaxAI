import AIClient
import Foundation

/// An AI summary as saved with a report: what the model wrote, which model,
/// and when. Saved summaries are never rewritten; asking again makes a new one.
public struct SavedSummary: Codable, Sendable, Equatable {
    public var summary: ReportSummary
    public var model: String
    public var createdAt: Date
    /// "quick" or "careful".
    public var kind: String

    public init(summary: ReportSummary, model: String, createdAt: Date, kind: String) {
        self.summary = summary
        self.model = model
        self.createdAt = createdAt
        self.kind = kind
    }
}

public enum SummaryOutcome: Sendable, Equatable {
    case written(SavedSummary)
    /// The report still shows its numbers; this says why there's no summary.
    case unavailable(String)
}

/// Anything that can answer a chat request: the real client, or a fake in tests.
public protocol ChatAnswering: Sendable {
    func chat(_ request: ChatRequest, timeout: TimeInterval) async throws -> ChatReply
}

extension AIClient: ChatAnswering {}

/// Asks the model for a summary and checks what comes back. A reply that
/// isn't the JSON asked for, or that uses a number it wasn't given, gets
/// one more try; after that the report shows its numbers alone.
public enum ReportWriter {
    /// `depth` picks the schema; an in-depth explanation from a thinking
    /// model needs room for its thinking, so it gets more tokens.
    public static func write(messages: [ChatMessage], fallbackMessages: [ChatMessage], model: String, kind: String,
                             client: ChatAnswering, timeout: TimeInterval,
                             depth: ReportDepth = .quick) async -> SummaryOutcome {
        guard !model.trimmingCharacters(in: .whitespaces).isEmpty else {
            return .unavailable("No model is chosen in Settings.")
        }
        var useSchema = true
        var current = messages
        var lastProblem = ""
        var attempts = 0
        while attempts < 2 {
            let request = ChatRequest(model: model, messages: useSchema ? current : withJSONInWords(current, fallbackMessages),
                                      temperature: 0.2, maxTokens: depth == .careful ? 4000 : 600,
                                      jsonSchema: useSchema ? (name: "report_summary", schema: ReportSummary.schemaFor(depth)) : nil)
            let reply: ChatReply
            do {
                reply = try await client.chat(request, timeout: timeout)
            } catch let error as AIError {
                if case .http(let status, _) = error, status == 400 || status == 422, useSchema {
                    // The server didn't take the schema: ask in words instead.
                    // This doesn't count as one of the two tries.
                    useSchema = false
                    continue
                }
                return .unavailable(error.description)
            } catch {
                return .unavailable(error.localizedDescription)
            }
            attempts += 1
            // Only the original prompt counts as given, not the retry turns,
            // which quote the numbers that were wrong.
            let given = (useSchema ? messages : fallbackMessages).map(\.text).joined(separator: "\n")
            switch check(reply.text, given: given) {
            case .success(let summary):
                return .written(SavedSummary(summary: summary, model: reply.model, createdAt: Date(), kind: kind))
            case .failure(let problem):
                lastProblem = problem.description
                current = current + [
                    ChatMessage(.assistant, reply.text),
                    ChatMessage(.user, "That reply can't be used: \(problem.description). Write it again, using only numbers from the results."),
                ]
            }
        }
        return .unavailable("AI summary unavailable: \(lastProblem).")
    }

    /// Decodes and checks a reply against the text the model was given.
    public static func check(_ text: String, given: String) -> Result<ReportSummary, ReportProblem> {
        let summary: ReportSummary
        do {
            summary = try ReportSummary.decode(text)
        } catch let problem as ReportProblem {
            return .failure(problem)
        } catch {
            return .failure(.notJSON)
        }
        guard !summary.headline.isEmpty else { return .failure(.empty) }
        let bad = NumberCheck.unexpected(in: summary, given: given)
        guard bad.isEmpty else { return .failure(.numbersNotGiven(bad)) }
        return .success(summary)
    }

    /// The messages for a server that doesn't take the schema: the fallback
    /// prompt (which asks for JSON in words), plus any retry turns.
    static func withJSONInWords(_ current: [ChatMessage], _ fallback: [ChatMessage]) -> [ChatMessage] {
        let extra = current.count > fallback.count ? Array(current[fallback.count...]) : []
        return fallback + extra
    }
}
