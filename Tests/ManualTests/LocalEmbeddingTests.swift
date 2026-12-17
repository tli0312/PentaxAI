import AIClient
import Foundation
import ManualIndex

private func temporaryFolder() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("PentaxAITests-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// Writes the tiny model's three files, as the download leaves them.
private func tinyModelFolder() throws -> URL {
    let folder = temporaryFolder()
    try TinyModel.vocabulary.write(to: folder.appendingPathComponent("vocab.txt"), atomically: true, encoding: .utf8)
    try TinyModel.config.write(to: folder.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)
    try TinyModel.weights.write(to: folder.appendingPathComponent("model.safetensors"))
    return folder
}

/// A .safetensors file from raw little-endian bytes.
private func safetensors(_ tensors: [(name: String, type: String, shape: [Int], bytes: [UInt8])]) -> Data {
    var header: [String: Any] = ["__metadata__": ["format": "pt"]]
    var body = Data()
    for tensor in tensors {
        header[tensor.name] = ["dtype": tensor.type, "shape": tensor.shape,
                               "data_offsets": [body.count, body.count + tensor.bytes.count]]
        body.append(contentsOf: tensor.bytes)
    }
    let json = try! JSONSerialization.data(withJSONObject: header)
    return headerLength(UInt64(json.count)) + json + body
}

private func headerLength(_ length: UInt64) -> Data {
    Data((0..<8).map { UInt8(truncatingIfNeeded: length >> (8 * UInt64($0))) })
}

private func littleEndian(_ values: [UInt16]) -> [UInt8] {
    values.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
}

private func largestDifference(_ a: [Float], _ b: [Float]) -> Float {
    guard a.count == b.count else { return .infinity }
    return zip(a, b).map { abs($0 - $1) }.max() ?? 0
}

final class WordPieceTests: XCTestCase {
    func testTokensMatchHuggingFace() throws {
        let tokenizer = try WordPieceTokenizer(vocabulary: TinyModel.vocabulary)
        XCTAssertEqual(tokenizer.count, 103)
        XCTAssertEqual(tokenizer.cls, 3)
        XCTAssertEqual(tokenizer.sep, 4)
        XCTAssertEqual(tokenizer.unknown, 2)
        for (number, item) in TinyModel.tokenizerCases.enumerated() {
            XCTAssertEqual(tokenizer.encode(item.text), item.ids, "case \(number + 1): \(item.text.prefix(40))")
        }
        // Cut to the length given, still with [CLS] and [SEP].
        XCTAssertEqual(tokenizer.encode("the the the the", maxLength: 4), [3, 6, 6, 4])
        // Windows line ends in vocab.txt read the same.
        let windows = try WordPieceTokenizer(vocabulary: TinyModel.vocabulary.replacingOccurrences(of: "\n", with: "\r\n"))
        XCTAssertEqual(windows.encode("How do I turn on Astrotracer?"), TinyModel.tokenizerCases[0].ids)
    }

    func testAVocabularyWithoutItsMarkersIsRefused() {
        XCTAssertThrowsError(try WordPieceTokenizer(vocabulary: ""))
        XCTAssertThrowsError(try WordPieceTokenizer(vocabulary: "[CLS]\n[SEP]\nthe\n")) { error in
            XCTAssertEqual(error as? WordPieceTokenizer.Problem, .missingToken("[UNK]"))
        }
    }
}

final class SafeTensorsTests: XCTestCase {
    func testHalfAndBrainFloatNumbersAreRead() throws {
        let file = try SafeTensors(data: safetensors([
            ("half", "F16", [2, 4], littleEndian([0x3C00, 0xC000, 0x3555, 0x7BFF, 0x0001, 0x0200, 0x8000, 0x7C00])),
            ("brain", "BF16", [2], littleEndian([0x3F80, 0xC020])),
            ("plain", "F32", [2], [0, 0, 0x80, 0x3F, 0, 0, 0x20, 0xC0]),
            ("count", "I64", [1], [1, 0, 0, 0, 0, 0, 0, 0]),
        ]))
        XCTAssertEqual(try file.floats("half"), [1, -2, 0.333251953125, 65504, 0x1p-24, 0x1p-15, 0, .infinity])
        XCTAssertEqual(try file.floats("brain", shape: [2]), [1, -2.5])
        XCTAssertEqual(try file.floats("plain"), [1, -2.5])
        XCTAssertTrue(file.has("count"))
        XCTAssertFalse(file.has("__metadata__"))
        XCTAssertThrowsError(try file.floats("count")) { error in
            XCTAssertEqual(error as? SafeTensors.Problem, .unsupported(name: "count", type: "I64"))
        }
        XCTAssertThrowsError(try file.floats("brain", shape: [1, 2])) { error in
            XCTAssertEqual(error as? SafeTensors.Problem, .wrongShape(name: "brain", expected: [1, 2], found: [2]))
        }
        XCTAssertThrowsError(try file.floats("nothing")) { error in
            XCTAssertEqual(error as? SafeTensors.Problem, .missing("nothing"))
        }
    }

    func testBrokenFilesAreRefused() {
        XCTAssertThrowsError(try SafeTensors(data: Data([1, 2, 3]))) { error in
            XCTAssertEqual(error as? SafeTensors.Problem, .tooShort)
        }
        // A header longer than the file.
        XCTAssertThrowsError(try SafeTensors(data: headerLength(1000) + Data("{}".utf8)))
        // Not JSON.
        XCTAssertThrowsError(try SafeTensors(data: headerLength(4) + Data("nope".utf8)))
        // Data past the end of the file.
        let past = Data(#"{"a":{"dtype":"F32","shape":[4],"data_offsets":[0,16]}}"#.utf8)
        XCTAssertThrowsError(try SafeTensors(data: headerLength(UInt64(past.count)) + past + Data(count: 8)))
        // A shape that doesn't fit its bytes.
        let wrong = Data(#"{"a":{"dtype":"F32","shape":[3],"data_offsets":[0,8]}}"#.utf8)
        XCTAssertThrowsError(try SafeTensors(data: headerLength(UInt64(wrong.count)) + wrong + Data(count: 8)))
    }
}

final class BertEncoderTests: XCTestCase {
    func testTheTinyModelMatchesTheReference() throws {
        let encoder = try BertEncoder(tensors: SafeTensors(data: TinyModel.weights), heads: 2, layerNormEpsilon: 1e-12)
        let shape = encoder.shape
        XCTAssertEqual([shape.vocabulary, shape.hidden, shape.layers, shape.heads, shape.intermediate, shape.maxPositions],
                       [103, 16, 2, 2, 32, 64])
        let tokenizer = try WordPieceTokenizer(vocabulary: TinyModel.vocabulary)
        for item in TinyModel.encoderCases {
            XCTAssertEqual(tokenizer.encode(item.text), item.ids, item.text)
            let vector = try encoder.firstTokenVector(item.ids)
            let difference = largestDifference(vector, item.vector)
            XCTAssertTrue(difference < 1e-4, "\(item.text): off by \(difference)")
        }
        // Each text is worked out alone: the same text gives the same vector after another.
        let first = try encoder.firstTokenVector(TinyModel.encoderCases[2].ids)
        _ = try encoder.firstTokenVector(TinyModel.encoderCases[1].ids)
        XCTAssertEqual(try encoder.firstTokenVector(TinyModel.encoderCases[2].ids), first)
    }

    func testTokensTheModelCantTakeAreRefused() throws {
        let encoder = try BertEncoder(tensors: SafeTensors(data: TinyModel.weights), heads: 2, layerNormEpsilon: 1e-12)
        XCTAssertThrowsError(try encoder.firstTokenVector([]))
        XCTAssertThrowsError(try encoder.firstTokenVector([3, 103, 4]))
        XCTAssertThrowsError(try encoder.firstTokenVector([Int32](repeating: 6, count: 65)))
        XCTAssertEqual(try encoder.firstTokenVector([Int32](repeating: 6, count: 64)).count, 16)
        // Heads that don't divide the width.
        XCTAssertThrowsError(try BertEncoder(tensors: SafeTensors(data: TinyModel.weights), heads: 3, layerNormEpsilon: 1e-12))
    }
}

final class LocalEmbeddingModelTests: XCTestCase {
    func testTheModelOnThisMacGivesTheReferenceVectors() async throws {
        let folder = try tinyModelFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = LocalEmbeddingModel(folder: folder, name: "tiny-bge")
        let loadedBefore = await model.isLoaded
        XCTAssertFalse(loadedBefore)
        let vectors = try await model.embed(TinyModel.encoderCases.map { $0.text }, model: "tiny-bge", timeout: 5)
        XCTAssertEqual(vectors.count, TinyModel.encoderCases.count)
        for (vector, item) in zip(vectors, TinyModel.encoderCases) {
            let difference = largestDifference(vector.map { Float($0) }, item.vector)
            XCTAssertTrue(difference < 1e-4, "\(item.text): off by \(difference)")
        }
        let loaded = await model.isLoaded
        XCTAssertTrue(loaded)
        await model.unload()
        let unloaded = await model.isLoaded
        XCTAssertFalse(unloaded)

        // Through the Embedder the manual index uses: a question gets the
        // BGE search instruction, and every vector has length 1.
        let embedder = Embedder(client: model, model: "tiny-bge")
        let question = try await embedder.query("photograph stars without trails")
        let instructed = TinyModel.encoderCases[1].vector
        let length = instructed.reduce(Float(0)) { $0 + $1 * $1 }.squareRoot()
        XCTAssertTrue(largestDifference(question, instructed.map { $0 / length }) < 1e-4)
        let passages = try await embedder.passages(["shutter bulb", "camera"])
        for passage in passages {
            XCTAssertTrue(abs(passage.reduce(Float(0)) { $0 + $1 * $1 } - 1) < 1e-4)
        }
    }

    func testAMissingOrBrokenModelSaysHowToFixIt() async throws {
        let empty = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: empty) }
        do {
            _ = try await LocalEmbeddingModel(folder: empty, name: "x").embed(["a"], model: "x", timeout: 5)
            XCTFail("an empty folder gave vectors")
        } catch let error as AIError {
            XCTAssertTrue(error.description.contains("Settings > Manuals"), error.description)
        }

        let folder = try tinyModelFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("not a model".utf8).write(to: folder.appendingPathComponent("model.safetensors"))
        do {
            _ = try await LocalEmbeddingModel(folder: folder, name: "x").embed(["a"], model: "x", timeout: 5)
            XCTFail("a broken model gave vectors")
        } catch let error as AIError {
            XCTAssertTrue(error.description.contains("couldn't be loaded"), error.description)
        }
    }
}

final class SearchModelDownloadTests: XCTestCase {
    private static let config = #"{"hidden_size": 4}"# + "\n"
    private static let weights = "weights in a file"

    private let spec = LocalModelSpec(
        name: "test-model", maker: "Test", licence: "MIT", repository: "test/model", revision: "abc123",
        files: [
            LocalModelFile(name: "config.json", bytes: 19, check: .gitBlob("48e584d419f2d10930772dedc2235ff01de91984")),
            LocalModelFile(name: "model.safetensors", bytes: 17,
                           check: .sha256("00b2914a42e4f3e465e3321e421d60028a5f53a489dbc88d80cb71561fd4eb3f")),
        ])

    private func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeServer.self]
        return configuration
    }

    private func serve(_ files: [String: (Int, String)]) {
        FakeServer.reset()
        FakeServer.on("huggingface.co") { request, _ in
            files[request.url?.lastPathComponent ?? ""] ?? (404, "not found")
        }
    }

    private func problem(_ store: LocalModelStore) async -> ModelDownloadProblem? {
        do {
            try await store.download(configuration: configuration())
            return nil
        } catch {
            return error as? ModelDownloadProblem
        }
    }

    func testTheModelIsDownloadedCheckedAndDeleted() async throws {
        let root = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LocalModelStore(root: root, spec: spec)
        XCTAssertFalse(store.isInstalled)
        serve(["config.json": (200, Self.config), "model.safetensors": (200, Self.weights)])

        let seen = ProgressLog()
        try await store.download(configuration: configuration()) { seen.add($0) }
        XCTAssertTrue(store.isInstalled)
        XCTAssertEqual(store.bytesOnDisk, 36)
        XCTAssertEqual(seen.last, 36)
        XCTAssertEqual(try String(contentsOf: store.folder.appendingPathComponent("model.safetensors"), encoding: .utf8), Self.weights)
        // Only the pinned files, at the pinned version.
        XCTAssertEqual(FakeServer.requests.compactMap { $0.request.url?.absoluteString },
                       ["https://huggingface.co/test/model/resolve/abc123/config.json",
                        "https://huggingface.co/test/model/resolve/abc123/model.safetensors"])
        // Nothing is left half-done beside it.
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertEqual(names, ["test-model"])

        try store.delete()
        XCTAssertFalse(store.isInstalled)
        XCTAssertEqual(store.bytesOnDisk, 0)
    }

    func testABadDownloadLeavesNothing() async {
        let root = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LocalModelStore(root: root, spec: spec)

        // Same size, other bytes.
        serve(["config.json": (200, Self.config), "model.safetensors": (200, "weights in a fil!")])
        let changed = await problem(store)
        XCTAssertEqual(changed, .wrongChecksum(file: "model.safetensors"))
        serve(["config.json": (200, Self.config), "model.safetensors": (200, "short")])
        let short = await problem(store)
        XCTAssertEqual(short, .wrongSize(file: "model.safetensors", expected: 17, found: 5))
        serve(["config.json": (200, Self.config)])
        let missing = await problem(store)
        XCTAssertEqual(missing, .http(404))
        FakeServer.reset()
        let offline = await problem(store)
        if case .network = offline {} else { XCTFail("expected a network problem, got \(String(describing: offline))") }

        XCTAssertFalse(store.isInstalled)
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? ["?"], [])
    }

    func testOnlyHuggingFaceOverHTTPSIsAllowed() {
        XCTAssertTrue(LocalModelStore.isAllowed(URL(string: "https://huggingface.co/BAAI/bge-small-en-v1.5")!))
        XCTAssertTrue(LocalModelStore.isAllowed(URL(string: "https://cas-bridge.xethub.hf.co/xet-bridge/abc")!))
        XCTAssertTrue(LocalModelStore.isAllowed(URL(string: "https://cdn-lfs.huggingface.co/repos/abc")!))
        XCTAssertFalse(LocalModelStore.isAllowed(URL(string: "http://huggingface.co/BAAI/bge-small-en-v1.5")!))
        XCTAssertFalse(LocalModelStore.isAllowed(URL(string: "https://huggingface.co.example.com/x")!))
        XCTAssertFalse(LocalModelStore.isAllowed(URL(string: "https://nothf.co/x")!))
        XCTAssertFalse(LocalModelStore.isAllowed(URL(string: "https://example.com/x")!))
    }

    func testThePinnedModelIsBgeSmall() {
        let spec = LocalModelSpec.bgeSmall
        XCTAssertEqual(spec.name, "bge-small-en-v1.5")
        XCTAssertEqual(spec.files.map(\.name), ["config.json", "vocab.txt", "model.safetensors"])
        XCTAssertEqual(spec.totalBytes, 133_698_555)
        XCTAssertEqual(spec.url(of: spec.files[2]).absoluteString,
                       "https://huggingface.co/BAAI/bge-small-en-v1.5/resolve/5c38ec7c405ec4b44b94cc5a9bb96e735b38267a/model.safetensors")
        // Its name carries "bge", so questions get the search instruction.
        XCTAssertTrue(Embedder.queryText("q", model: spec.name).hasPrefix("Represent this sentence"))
    }
}

/// Progress reports, which arrive from the download's own thread.
private final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Int64] = []

    func add(_ value: Int64) {
        lock.lock(); values.append(value); lock.unlock()
    }

    var last: Int64? {
        lock.lock(); defer { lock.unlock() }
        return values.last
    }
}

/// Runs only on a Mac where the search model has been downloaded in the app:
/// checks the real bge-small-en-v1.5 end to end.
final class RealSearchModelTests: XCTestCase {
    func testTheDownloadedModelFindsTheRightPassage() async throws {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PentaxAI/Models", isDirectory: true)
        let store = LocalModelStore(root: root)
        guard store.isInstalled else {
            print("  skipped: the search model isn't downloaded on this Mac (Settings > Manuals)")
            return
        }
        let model = LocalEmbeddingModel(folder: store.folder, name: store.spec.name)
        let embedder = Embedder(client: model, model: store.spec.name)
        let passages = try await embedder.passages([
            "Astrotracer: the camera moves the image sensor to follow the night sky, so stars stay points during long exposures.",
            "Bulb: the shutter stays open for as long as the shutter release button is held down.",
            "Wireless LAN: connect the camera to a smartphone with Image Sync to copy pictures.",
        ])
        XCTAssertEqual(passages.map(\.count), [384, 384, 384])
        func best(_ question: String) async throws -> Int {
            let q = try await embedder.query(question)
            let scores = passages.map { zip(q, $0).reduce(Float(0)) { $0 + $1.0 * $1.1 } }
            return scores.firstIndex(of: scores.max()!)!
        }
        let stars = try await best("How do I photograph stars without trails?")
        XCTAssertEqual(stars, 0)
        let open = try await best("How can I keep the shutter open for a minute?")
        XCTAssertEqual(open, 1)
        let phone = try await best("Can I send photos to my phone?")
        XCTAssertEqual(phone, 2)

        let clock = ContinuousClock()
        let start = clock.now
        _ = try await embedder.passages([String](repeating: String(repeating: "The shutter release button. ", count: 40), count: 8))
        print("  eight long passages took \(start.duration(to: clock.now))")
    }
}
