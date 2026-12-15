import Foundation

/// A pretend AI server for the tests. Each host gets a handler that returns
/// a status and a JSON body, or throws a URLError to act as if nothing is
/// listening. Every request is kept so tests can look at its headers and body.
final class FakeServer: URLProtocol {
    typealias Handler = @Sendable (URLRequest, Data?) throws -> (Int, String)

    private static let lock = NSLock()
    private static var handlers: [String: Handler] = [:]
    private static var seen: [(request: URLRequest, body: Data?)] = []

    static func reset() {
        lock.lock(); defer { lock.unlock() }
        handlers = [:]
        seen = []
    }

    static func on(_ host: String, _ handler: @escaping Handler) {
        lock.lock(); defer { lock.unlock() }
        handlers[host] = handler
    }

    static var requests: [(request: URLRequest, body: Data?)] {
        lock.lock(); defer { lock.unlock() }
        return seen
    }

    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FakeServer.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let body = request.httpBody ?? Self.read(request.httpBodyStream)
        let host = request.url?.host ?? ""
        Self.lock.lock()
        Self.seen.append((request, body))
        let handler = Self.handlers[host]
        Self.lock.unlock()
        do {
            guard let handler else { throw URLError(.cannotConnectToHost) }
            let (status, text) = try handler(request, body)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(text.utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    private static func read(_ stream: InputStream?) -> Data? {
        guard let stream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

/// A chat reply body as an OpenAI-compatible server sends it.
func chatBody(_ content: String, model: String = "test-quick") -> String {
    let escaped = String(decoding: try! JSONEncoder().encode(content), as: UTF8.self)
    return #"{"model": "\#(model)", "choices": [{"index": 0, "finish_reason": "stop", "message": {"role": "assistant", "content": \#(escaped)}}], "usage": {"prompt_tokens": 12, "completion_tokens": 5}}"#
}
