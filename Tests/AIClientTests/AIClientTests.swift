import Foundation
@testable import AIClient

private let modelsBody = #"{"object": "list", "data": [{"id": "test-quick"}, {"id": "test-careful"}, {"id": "test-embed"}]}"#

final class AIClientTests: XCTestCase {
    private func client(primary: String = "http://primary.test:8000/v1", backup: String? = nil,
                        key: String? = nil) -> AIClient {
        AIClient(primary: URL(string: primary)!, backup: backup.map { URL(string: $0)! }, apiKey: key,
                 session: FakeServer.session())
    }

    func testModelListSendsTheKey() async throws {
        FakeServer.reset()
        FakeServer.on("primary.test") { request, _ in
            XCTAssertEqual(request.url?.path, "/v1/models")
            XCTAssertEqual(request.httpMethod, "GET")
            return (200, modelsBody)
        }
        let list = try await client(key: "test-key").models()
        XCTAssertEqual(list.ids, ["test-careful", "test-embed", "test-quick"])
        XCTAssertFalse(list.usedBackup)
        XCTAssertEqual(FakeServer.requests.first?.request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
    }

    func testNoKeyMeansNoAuthorizationHeader() async throws {
        FakeServer.reset()
        FakeServer.on("primary.test") { _, _ in (200, modelsBody) }
        _ = try await client(key: nil).models()
        _ = try await client(key: "").models()
        for seen in FakeServer.requests {
            XCTAssertNil(seen.request.value(forHTTPHeaderField: "Authorization"))
        }
    }

    func testBackupAnswersWhenTheServerAddressDoesNot() async throws {
        FakeServer.reset()
        // Nothing is set up for primary.test, so it acts as if nothing is listening.
        FakeServer.on("backup.test") { request, _ in
            if request.url?.path == "/v1/models" { return (200, modelsBody) }
            return (200, chatBody("Fine."))
        }
        let ai = client(backup: "http://backup.test:8000/v1")
        let list = try await ai.models()
        XCTAssertTrue(list.usedBackup)
        let reply = try await ai.chat(ChatRequest(model: "test-quick", messages: [ChatMessage(.user, "Hi")]))
        XCTAssertEqual(reply.text, "Fine.")
        XCTAssertEqual(FakeServer.requests.last?.request.url?.host, "backup.test")
    }

    func testNoServerAnswering() async {
        FakeServer.reset()
        do {
            _ = try await client(backup: "http://backup.test/v1").models()
            XCTFail("expected an error")
        } catch let error as AIError {
            XCTAssertTrue(error.isConnectionProblem)
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testChatRequestAndThinkingIsDropped() async throws {
        FakeServer.reset()
        FakeServer.on("primary.test") { request, body in
            if request.url?.path == "/v1/models" { return (200, modelsBody) }
            XCTAssertEqual(request.url?.path, "/v1/chat/completions")
            let sent = try JSONDecoder().decode(JSONValue.self, from: body ?? Data())
            XCTAssertEqual(sent["model"]?.stringValue, "test-quick")
            XCTAssertEqual(sent["response_format"]?["type"]?.stringValue, "json_schema")
            XCTAssertEqual(sent["messages"]?[0]?["role"]?.stringValue, "system")
            return (200, chatBody("<think>Let me count the pixels.</think>\n{\"ok\": true}"))
        }
        let request = ChatRequest(model: "test-quick", messages: [ChatMessage(.system, "Be brief."), ChatMessage(.user, "Hi")],
                                  jsonSchema: (name: "answer", schema: ["type": "object"]))
        let reply = try await client().chat(request)
        XCTAssertEqual(reply.text, "{\"ok\": true}")
        XCTAssertEqual(reply.model, "test-quick")
        XCTAssertEqual(reply.promptTokens, 12)
    }

    func testContentAsPartsAndReasoningFieldIgnored() throws {
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(#"""
        {"choices": [{"message": {"role": "assistant", "reasoning_content": "secret thoughts",
          "content": [{"type": "text", "text": "Hello "}, {"type": "text", "text": "there"}]}}]}
        """#.utf8))
        let reply = try AIClient.parseChat(value, seconds: 0.1, requestedModel: "asked-for")
        XCTAssertEqual(reply.text, "Hello there")
        XCTAssertEqual(reply.model, "asked-for")
    }

    func testServerErrorMessageIsKept() async {
        FakeServer.reset()
        FakeServer.on("primary.test") { request, _ in
            if request.url?.path == "/v1/models" { return (200, modelsBody) }
            return (400, #"{"error": {"message": "response_format is not supported"}}"#)
        }
        do {
            _ = try await client().chat(ChatRequest(model: "test-quick", messages: [ChatMessage(.user, "Hi")]))
            XCTFail("expected an error")
        } catch let error as AIError {
            XCTAssertEqual(error, .http(status: 400, message: "response_format is not supported"))
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testEmbeddings() async throws {
        FakeServer.reset()
        FakeServer.on("primary.test") { request, body in
            if request.url?.path == "/v1/models" { return (200, modelsBody) }
            let sent = try JSONDecoder().decode(JSONValue.self, from: body ?? Data())
            XCTAssertEqual(sent["encoding_format"]?.stringValue, "float")
            return (200, #"{"data": [{"embedding": [0.1, 0.2, 0.3]}, {"embedding": [0.4, 0.5, 0.6]}]}"#)
        }
        let vectors = try await client().embed(["a", "b"], model: "test-embed")
        XCTAssertEqual(vectors.count, 2)
        XCTAssertEqual(vectors[1], [0.4, 0.5, 0.6])
    }
}

final class EndpointPolicyTests: XCTestCase {
    func testLocalAddressesAreAllowed() {
        for text in ["http://localhost:8000/v1", "http://127.0.0.1:4000", "http://192.168.1.20:8000/v1/",
                     "http://10.0.0.1/v1", "http://myserver:8000/v1", "http://myserver.local:8000/v1",
                     "http://[::1]:8000/v1", "https://ai.home.arpa/v1"] {
            if case .failure(let problem) = EndpointPolicy.check(text, allowPublic: false) {
                XCTFail("\(text): \(problem)")
            }
        }
    }

    func testV1IsAddedAndTheSlashDropped() {
        XCTAssertEqual(try? EndpointPolicy.check("http://localhost:4000", allowPublic: false).get().absoluteString,
                       "http://localhost:4000/v1")
        XCTAssertEqual(try? EndpointPolicy.check(" http://localhost:4000/v1/ ", allowPublic: false).get().absoluteString,
                       "http://localhost:4000/v1")
    }

    func testPublicAddressNeedsTheSwitch() {
        XCTAssertEqual(EndpointPolicy.check("https://api.example.com/v1", allowPublic: false),
                       .failure(.publicAddress("api.example.com")))
        XCTAssertEqual(EndpointPolicy.check("http://203.0.113.7/v1", allowPublic: false), .failure(.publicAddress("203.0.113.7")))
        XCTAssertTrue((try? EndpointPolicy.check("https://api.example.com/v1", allowPublic: true).get()) != nil)
    }

    func testBadAddresses() {
        XCTAssertEqual(EndpointPolicy.check("", allowPublic: false), .failure(.empty))
        XCTAssertEqual(EndpointPolicy.check("localhost:8000", allowPublic: false).isFailure, true)
        XCTAssertEqual(EndpointPolicy.check("ftp://localhost/v1", allowPublic: false), .failure(.unsupportedScheme("ftp")))
    }
}

final class ProfileTests: XCTestCase {
    func testExportLeavesTheKeyOutUnlessAsked() throws {
        let profile = ServerProfile(name: "Home", serverURL: "http://localhost:8000/v1", quickModel: "test-quick")
        let without = try ProfileExport.encode(profile, apiKey: "test-key", includeKey: false)
        XCTAssertFalse(String(decoding: without, as: UTF8.self).contains("test-key"))
        let with = try ProfileExport.encode(profile, apiKey: "test-key", includeKey: true)
        let read = try ProfileExport.decode(with)
        XCTAssertEqual(read.apiKey, "test-key")
        XCTAssertEqual(read.profile.serverURL, profile.serverURL)
        XCTAssertTrue(read.profile.id != profile.id)
    }

    func testOtherFilesAreRefused() {
        XCTAssertThrowsError(try ProfileExport.decode(Data(#"{"format": "something else", "version": 1, "profile": {}}"#.utf8)))
    }

    func testMissingFieldsGetDefaults() throws {
        let profile = try JSONDecoder().decode(ServerProfile.self, from: Data(#"{"serverURL": "http://localhost:4000"}"#.utf8))
        XCTAssertEqual(profile.imageLongEdge, 1024)
        XCTAssertFalse(profile.allowPublicAddress)
        XCTAssertFalse(profile.isUsable)
    }
}

private extension Result {
    var isFailure: Bool { if case .failure = self { return true } else { return false } }
}
