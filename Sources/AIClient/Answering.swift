import Foundation

/// Anything that can answer a chat request: the real client, or a fake in tests.
public protocol ChatAnswering: Sendable {
    func chat(_ request: ChatRequest, timeout: TimeInterval) async throws -> ChatReply
}

/// Anything that can turn text into vectors: the real client, or a fake in tests.
public protocol EmbeddingAnswering: Sendable {
    func embed(_ texts: [String], model: String, timeout: TimeInterval) async throws -> [[Double]]
}

extension AIClient: ChatAnswering {}
extension AIClient: EmbeddingAnswering {}
