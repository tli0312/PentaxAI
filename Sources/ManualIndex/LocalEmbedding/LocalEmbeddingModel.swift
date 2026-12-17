import AIClient
import Foundation

/// The search model run on this Mac: reads a downloaded BERT model (such as
/// bge-small-en-v1.5) from its folder and turns text into vectors, so manual
/// search by meaning needs no AI server. It loads on first use and lets go
/// of its memory after a few idle minutes.
public actor LocalEmbeddingModel: EmbeddingAnswering {
    /// The model's name, recorded with each manual's vectors.
    public nonisolated let name: String
    /// The folder holding vocab.txt, config.json and model.safetensors.
    public nonisolated let folder: URL
    private let idleSeconds: TimeInterval

    private struct Loaded {
        let tokenizer: WordPieceTokenizer
        let encoder: BertEncoder
        let maxLength: Int
    }

    private var loaded: Loaded?
    private var unloadTask: Task<Void, Never>?

    public init(folder: URL, name: String, idleSeconds: TimeInterval = 300) {
        self.folder = folder
        self.name = name
        self.idleSeconds = idleSeconds
    }

    public var isLoaded: Bool { loaded != nil }

    /// One vector per text, each from the model's first token, in order.
    /// `model` and `timeout` are for servers; this runs here and ignores them.
    public func embed(_ texts: [String], model: String, timeout: TimeInterval) async throws -> [[Double]] {
        let ready = try load()
        var vectors: [[Double]] = []
        vectors.reserveCapacity(texts.count)
        for text in texts {
            if Task.isCancelled { throw AIError.cancelled }
            let tokens = ready.tokenizer.encode(text, maxLength: ready.maxLength)
            do {
                let vector = try ready.encoder.firstTokenVector(tokens)
                vectors.append(vector.map { Double($0) })
            } catch {
                throw AIError.notSetUp("The search model on this Mac couldn't read a passage (\(error)). Download it again under Settings > Manuals.")
            }
        }
        scheduleUnload()
        return vectors
    }

    /// Lets go of the model's memory now. It loads again when next used.
    public func unload() {
        loaded = nil
        unloadTask?.cancel()
        unloadTask = nil
    }

    private func load() throws -> Loaded {
        if let loaded { return loaded }
        do {
            let vocabulary = try String(contentsOf: folder.appendingPathComponent("vocab.txt"), encoding: .utf8)
            let tokenizer = try WordPieceTokenizer(vocabulary: vocabulary)
            let config = try Self.config(folder.appendingPathComponent("config.json"))
            let tensors = try SafeTensors(contentsOf: folder.appendingPathComponent("model.safetensors"))
            let encoder = try BertEncoder(tensors: tensors, heads: config.heads, layerNormEpsilon: config.epsilon)
            guard tokenizer.count <= encoder.shape.vocabulary else {
                throw BertEncoder.Problem.badShape("vocab.txt has more tokens than the model knows")
            }
            let ready = Loaded(tokenizer: tokenizer, encoder: encoder, maxLength: min(512, encoder.shape.maxPositions))
            loaded = ready
            return ready
        } catch {
            throw AIError.notSetUp("The search model on this Mac couldn't be loaded (\(Self.detail(error))). Download it again under Settings > Manuals.")
        }
    }

    private func scheduleUnload() {
        unloadTask?.cancel()
        let nanoseconds = UInt64(max(1, idleSeconds) * 1_000_000_000)
        unloadTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: nanoseconds)
            guard !Task.isCancelled else { return }
            await self?.unload()
        }
    }

    /// The numbers the weights don't carry: attention heads and the layer
    /// norm's epsilon. BERT's usual values are used where config.json is silent.
    static func config(_ url: URL) throws -> (heads: Int, epsilon: Float) {
        let data = try Data(contentsOf: url)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw BertEncoder.Problem.badShape("config.json isn't a JSON object")
        }
        let heads = (json["num_attention_heads"] as? NSNumber)?.intValue ?? 12
        let epsilon = (json["layer_norm_eps"] as? NSNumber)?.floatValue ?? 1e-12
        return (heads, epsilon)
    }

    private static func detail(_ error: Error) -> String {
        switch error {
        case let problem as WordPieceTokenizer.Problem: return problem.description
        case let problem as SafeTensors.Problem: return problem.description
        case let problem as BertEncoder.Problem: return problem.description
        default: return error.localizedDescription
        }
    }
}
