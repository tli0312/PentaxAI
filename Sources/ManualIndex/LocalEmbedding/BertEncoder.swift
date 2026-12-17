import Accelerate
import Foundation

/// A BERT encoder, such as bge-small-en-v1.5, run with Apple's Accelerate
/// framework: embeddings, then attention and feed-forward layers, giving the
/// vector of the first token ([CLS]), which BGE models use as the text's
/// vector. The weights come from the model's .safetensors file as published.
public final class BertEncoder: @unchecked Sendable {
    // Read only after init, so one encoder can serve several tasks.

    public struct Shape: Sendable, Equatable {
        public var vocabulary: Int
        public var hidden: Int
        public var layers: Int
        public var heads: Int
        public var intermediate: Int
        public var maxPositions: Int
    }

    public enum Problem: Error, Equatable, CustomStringConvertible {
        case badShape(String)
        case badTokens(String)

        public var description: String {
            switch self {
            case .badShape(let why): return why
            case .badTokens(let why): return why
            }
        }
    }

    /// One layer's weights. Each dense layer's matrix is kept turned round
    /// (inputs × outputs), so y = x · W is one plain multiply.
    struct Layer {
        var query: [Float], queryBias: [Float]
        var key: [Float], keyBias: [Float]
        var value: [Float], valueBias: [Float]
        var attentionOut: [Float], attentionOutBias: [Float]
        var attentionNorm: [Float], attentionNormBias: [Float]
        var intermediate: [Float], intermediateBias: [Float]
        var output: [Float], outputBias: [Float]
        var outputNorm: [Float], outputNormBias: [Float]
    }

    public let shape: Shape
    let epsilon: Float
    let words: [Float]
    let positions: [Float]
    let tokenType: [Float]
    let embeddingNorm: [Float]
    let embeddingNormBias: [Float]
    let layers: [Layer]

    /// Reads the weights. Names follow Hugging Face's BertModel, with or
    /// without a "bert." prefix. `heads` and `layerNormEpsilon` come from the
    /// model's config.json, since the weights don't say.
    public init(tensors: SafeTensors, heads: Int, layerNormEpsilon: Float) throws {
        let prefix = tensors.has("bert.embeddings.word_embeddings.weight") ? "bert." : ""
        func name(_ base: String) -> String { prefix + base }
        guard let wordEntry = tensors.entries[name("embeddings.word_embeddings.weight")], wordEntry.shape.count == 2,
              let positionEntry = tensors.entries[name("embeddings.position_embeddings.weight")], positionEntry.shape.count == 2,
              let interEntry = tensors.entries[name("encoder.layer.0.intermediate.dense.weight")], interEntry.shape.count == 2 else {
            throw Problem.badShape("the model file isn't a BERT model")
        }
        let vocabulary = wordEntry.shape[0]
        let hidden = wordEntry.shape[1]
        let intermediate = interEntry.shape[0]
        var layerCount = 0
        while tensors.has(name("encoder.layer.\(layerCount).attention.self.query.weight")) { layerCount += 1 }
        guard hidden > 0, heads > 0, hidden % heads == 0, intermediate > 0, positionEntry.shape[1] == hidden else {
            throw Problem.badShape("the model's sizes don't fit together")
        }
        shape = Shape(vocabulary: vocabulary, hidden: hidden, layers: layerCount, heads: heads,
                      intermediate: intermediate, maxPositions: positionEntry.shape[0])
        epsilon = layerNormEpsilon

        // Older checkpoints call a layer norm's weights gamma and beta.
        func norm(_ base: String) throws -> (weight: [Float], bias: [Float]) {
            if tensors.has(name(base + ".weight")) {
                return (try tensors.floats(name(base + ".weight"), shape: [hidden]),
                        try tensors.floats(name(base + ".bias"), shape: [hidden]))
            }
            return (try tensors.floats(name(base + ".gamma"), shape: [hidden]),
                    try tensors.floats(name(base + ".beta"), shape: [hidden]))
        }
        words = try tensors.floats(name("embeddings.word_embeddings.weight"), shape: [vocabulary, hidden])
        positions = try tensors.floats(name("embeddings.position_embeddings.weight"), shape: [shape.maxPositions, hidden])
        // Only the first token type is used: every token is in sentence A.
        let types = try tensors.floats(name("embeddings.token_type_embeddings.weight"))
        guard types.count >= hidden else { throw Problem.badShape("the token type table is too small") }
        tokenType = Array(types[0..<hidden])
        let embedding = try norm("embeddings.LayerNorm")
        embeddingNorm = embedding.weight
        embeddingNormBias = embedding.bias

        var layers: [Layer] = []
        for i in 0..<layerCount {
            let base = "encoder.layer.\(i)."
            func weight(_ part: String, _ dims: [Int]) throws -> [Float] {
                try tensors.floats(name(base + part), shape: dims)
            }
            /// A dense layer's matrix, stored by PyTorch as outputs × inputs.
            func matrix(_ part: String, outputs: Int, inputs: Int) throws -> [Float] {
                BertEncoder.turned(try weight(part, [outputs, inputs]), rows: outputs, columns: inputs)
            }
            let attentionNorm = try norm(base + "attention.output.LayerNorm")
            let outputNorm = try norm(base + "output.LayerNorm")
            layers.append(try Layer(
                query: matrix("attention.self.query.weight", outputs: hidden, inputs: hidden),
                queryBias: weight("attention.self.query.bias", [hidden]),
                key: matrix("attention.self.key.weight", outputs: hidden, inputs: hidden),
                keyBias: weight("attention.self.key.bias", [hidden]),
                value: matrix("attention.self.value.weight", outputs: hidden, inputs: hidden),
                valueBias: weight("attention.self.value.bias", [hidden]),
                attentionOut: matrix("attention.output.dense.weight", outputs: hidden, inputs: hidden),
                attentionOutBias: weight("attention.output.dense.bias", [hidden]),
                attentionNorm: attentionNorm.weight, attentionNormBias: attentionNorm.bias,
                intermediate: matrix("intermediate.dense.weight", outputs: intermediate, inputs: hidden),
                intermediateBias: weight("intermediate.dense.bias", [intermediate]),
                output: matrix("output.dense.weight", outputs: hidden, inputs: intermediate),
                outputBias: weight("output.dense.bias", [hidden]),
                outputNorm: outputNorm.weight, outputNormBias: outputNorm.bias))
        }
        guard !layers.isEmpty else { throw Problem.badShape("the model file has no layers") }
        self.layers = layers
    }

    /// The vector of the first token for one text's token numbers, from
    /// the last layer, not yet scaled to length 1.
    public func firstTokenVector(_ tokens: [Int32]) throws -> [Float] {
        let count = tokens.count
        guard count > 0 else { throw Problem.badTokens("no tokens") }
        guard count <= shape.maxPositions else {
            throw Problem.badTokens("\(count) tokens is more than the model's \(shape.maxPositions)")
        }
        guard tokens.allSatisfy({ $0 >= 0 && Int($0) < shape.vocabulary }) else {
            throw Problem.badTokens("a token number is outside the vocabulary")
        }
        let hidden = shape.hidden
        let inner = shape.intermediate
        let headSize = hidden / shape.heads

        // Scratch memory for this pass, freed when it ends.
        let x = Self.zeros(count * hidden)
        let q = Self.zeros(count * hidden)
        let k = Self.zeros(count * hidden)
        let v = Self.zeros(count * hidden)
        let context = Self.zeros(count * hidden)
        let scratch = Self.zeros(count * hidden)
        let scores = Self.zeros(count * count)
        let middle = Self.zeros(count * inner)
        // One head's queries, keys (and keys turned round), values and result.
        let headQ = Self.zeros(count * headSize)
        let headK = Self.zeros(count * headSize)
        let headKTurned = Self.zeros(headSize * count)
        let headV = Self.zeros(count * headSize)
        let headContext = Self.zeros(count * headSize)
        defer {
            for buffer in [x, q, k, v, context, scratch, scores, middle, headQ, headK, headKTurned, headV, headContext] {
                buffer.deallocate()
            }
        }

        // Word + position + token type, then layer norm.
        words.withUnsafeBufferPointer { w in
            positions.withUnsafeBufferPointer { p in
                tokenType.withUnsafeBufferPointer { t in
                    for (row, token) in tokens.enumerated() {
                        let out = x + row * hidden
                        let word = w.baseAddress! + Int(token) * hidden
                        let position = p.baseAddress! + row * hidden
                        for j in 0..<hidden { out[j] = word[j] + position[j] + t[j] }
                    }
                }
            }
        }
        layerNorm(x, rows: count, embeddingNorm, embeddingNormBias)

        let scale = 1 / Float(headSize).squareRoot()
        for layer in layers {
            linear(x, rows: count, inputs: hidden, layer.query, layer.queryBias, outputs: hidden, into: q)
            linear(x, rows: count, inputs: hidden, layer.key, layer.keyBias, outputs: hidden, into: k)
            linear(x, rows: count, inputs: hidden, layer.value, layer.valueBias, outputs: hidden, into: v)
            var headScale = scale
            for head in 0..<shape.heads {
                let offset = head * headSize
                // This head's columns of Q, K and V, side by side in their own rows.
                for row in 0..<count {
                    (headQ + row * headSize).update(from: q + row * hidden + offset, count: headSize)
                    (headK + row * headSize).update(from: k + row * hidden + offset, count: headSize)
                    (headV + row * headSize).update(from: v + row * hidden + offset, count: headSize)
                }
                // scores = Q_h · K_hᵀ / √d, each row a softmax; context_h = scores · V_h.
                vDSP_mtrans(headK, 1, headKTurned, 1, vDSP_Length(headSize), vDSP_Length(count))
                vDSP_mmul(headQ, 1, headKTurned, 1, scores, 1,
                          vDSP_Length(count), vDSP_Length(count), vDSP_Length(headSize))
                vDSP_vsmul(scores, 1, &headScale, scores, 1, vDSP_Length(count * count))
                Self.softmaxRows(scores, rows: count, columns: count)
                vDSP_mmul(scores, 1, headV, 1, headContext, 1,
                          vDSP_Length(count), vDSP_Length(headSize), vDSP_Length(count))
                for row in 0..<count {
                    (context + row * hidden + offset).update(from: headContext + row * headSize, count: headSize)
                }
            }
            linear(context, rows: count, inputs: hidden, layer.attentionOut, layer.attentionOutBias,
                   outputs: hidden, into: scratch)
            vDSP_vadd(scratch, 1, x, 1, x, 1, vDSP_Length(count * hidden))
            layerNorm(x, rows: count, layer.attentionNorm, layer.attentionNormBias)

            linear(x, rows: count, inputs: hidden, layer.intermediate, layer.intermediateBias,
                   outputs: inner, into: middle)
            Self.gelu(middle, count: count * inner)
            linear(middle, rows: count, inputs: inner, layer.output, layer.outputBias,
                   outputs: hidden, into: scratch)
            vDSP_vadd(scratch, 1, x, 1, x, 1, vDSP_Length(count * hidden))
            layerNorm(x, rows: count, layer.outputNorm, layer.outputNormBias)
        }
        return Array(UnsafeBufferPointer(start: x, count: hidden))
    }

    // MARK: Steps

    /// y = x · W + b, with W already turned round to inputs × outputs.
    private func linear(_ x: UnsafeMutablePointer<Float>, rows: Int, inputs: Int, _ weight: [Float], _ bias: [Float],
                        outputs: Int, into y: UnsafeMutablePointer<Float>) {
        weight.withUnsafeBufferPointer { w in
            vDSP_mmul(x, 1, w.baseAddress!, 1, y, 1, vDSP_Length(rows), vDSP_Length(outputs), vDSP_Length(inputs))
        }
        bias.withUnsafeBufferPointer { b in
            for row in 0..<rows {
                let out = y + row * outputs
                vDSP_vadd(out, 1, b.baseAddress!, 1, out, 1, vDSP_Length(outputs))
            }
        }
    }

    /// Each row scaled to mean 0 and variance 1, then by the weights.
    private func layerNorm(_ x: UnsafeMutablePointer<Float>, rows: Int, _ weight: [Float], _ bias: [Float]) {
        let width = shape.hidden
        for row in 0..<rows {
            let values = x + row * width
            var sum: Double = 0
            for j in 0..<width { sum += Double(values[j]) }
            let mean = sum / Double(width)
            var squares: Double = 0
            for j in 0..<width {
                let d = Double(values[j]) - mean
                squares += d * d
            }
            let inverse = 1 / (squares / Double(width) + Double(epsilon)).squareRoot()
            for j in 0..<width {
                values[j] = Float((Double(values[j]) - mean) * inverse) * weight[j] + bias[j]
            }
        }
    }

    /// A rows × columns matrix turned round to columns × rows.
    static func turned(_ matrix: [Float], rows: Int, columns: Int) -> [Float] {
        var out = [Float](repeating: 0, count: matrix.count)
        for r in 0..<rows {
            for c in 0..<columns {
                out[c * rows + r] = matrix[r * columns + c]
            }
        }
        return out
    }

    private static func softmaxRows(_ x: UnsafeMutablePointer<Float>, rows: Int, columns: Int) {
        var length = Int32(columns)
        for row in 0..<rows {
            let values = x + row * columns
            var largest: Float = 0
            vDSP_maxv(values, 1, &largest, vDSP_Length(columns))
            var shift = -largest
            vDSP_vsadd(values, 1, &shift, values, 1, vDSP_Length(columns))
            vvexpf(values, values, &length)
            var sum: Float = 0
            vDSP_sve(values, 1, &sum, vDSP_Length(columns))
            var inverse = 1 / sum
            vDSP_vsmul(values, 1, &inverse, values, 1, vDSP_Length(columns))
        }
    }

    private static func zeros(_ count: Int) -> UnsafeMutablePointer<Float> {
        let pointer = UnsafeMutablePointer<Float>.allocate(capacity: max(1, count))
        pointer.initialize(repeating: 0, count: max(1, count))
        return pointer
    }

    /// BERT's GELU, the exact form with erf.
    private static func gelu(_ x: UnsafeMutablePointer<Float>, count: Int) {
        let root = Float(0.5).squareRoot()
        for i in 0..<count {
            let value = x[i]
            x[i] = 0.5 * value * (1 + erff(value * root))
        }
    }
}
