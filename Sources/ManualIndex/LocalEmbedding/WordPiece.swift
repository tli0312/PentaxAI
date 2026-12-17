import Foundation

/// BERT's tokenizer: splits text into the word pieces of the model's
/// vocab.txt and gives their numbers, as Hugging Face's BertTokenizer does
/// for an uncased model (lower case, accents removed, Chinese characters
/// apart, punctuation apart, then longest-match word pieces).
public struct WordPieceTokenizer: Sendable {
    public enum Problem: Error, Equatable, CustomStringConvertible {
        case missingToken(String)
        case empty

        public var description: String {
            switch self {
            case .missingToken(let token): return "the vocabulary has no \(token) token"
            case .empty: return "the vocabulary is empty"
            }
        }
    }

    public let count: Int
    public let cls: Int32
    public let sep: Int32
    public let unknown: Int32
    private let ids: [String: Int32]

    /// A word longer than this is one unknown token, as in BERT.
    static let longestWord = 100

    /// Reads vocab.txt: one token per line, its number is its line.
    public init(vocabulary text: String) throws {
        // Split on the scalar, so a Windows line end ("\r\n", one Character
        // in Swift) splits too.
        var lines = text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false)
        if lines.last?.isEmpty == true { lines.removeLast() }
        guard !lines.isEmpty else { throw Problem.empty }
        var ids: [String: Int32] = [:]
        ids.reserveCapacity(lines.count)
        for (number, line) in lines.enumerated() {
            let scalars = line.last == "\r" ? line.dropLast() : line
            let token = String(String.UnicodeScalarView(scalars))
            // A token listed twice keeps its last line, as in Hugging Face's loader.
            ids[token] = Int32(number)
        }
        func id(_ token: String) throws -> Int32 {
            guard let found = ids[token] else { throw Problem.missingToken(token) }
            return found
        }
        cls = try id("[CLS]")
        sep = try id("[SEP]")
        unknown = try id("[UNK]")
        count = lines.count
        self.ids = ids
    }

    /// The token numbers for a text: [CLS], the word pieces, [SEP], cut to
    /// `maxLength` tokens in all.
    public func encode(_ text: String, maxLength: Int = 512) -> [Int32] {
        let room = max(0, maxLength - 2)
        var pieces: [Int32] = []
        for word in Self.words(text) {
            if pieces.count >= room { break }
            wordPieces(word, into: &pieces)
        }
        if pieces.count > room { pieces.removeLast(pieces.count - room) }
        return [cls] + pieces + [sep]
    }

    /// The words of a text, before word pieces: each a list of Unicode
    /// scalars, lower case and without accents.
    static func words(_ text: String) -> [[Unicode.Scalar]] {
        // Control characters go, white space splits, and each Chinese
        // character is a word of its own.
        var spaced: [[Unicode.Scalar]] = []
        var current: [Unicode.Scalar] = []
        func flush() {
            if !current.isEmpty { spaced.append(current); current = [] }
        }
        for scalar in text.unicodeScalars {
            let value = scalar.value
            if value == 0 || value == 0xFFFD || isControl(scalar) { continue }
            if isWhitespace(scalar) {
                flush()
            } else if isChinese(value) {
                flush()
                spaced.append([scalar])
            } else {
                current.append(scalar)
            }
        }
        flush()

        // Lower case, accents off, and punctuation as words of their own.
        var words: [[Unicode.Scalar]] = []
        for word in spaced {
            var lower = ""
            for scalar in word {
                lower += scalar.properties.lowercaseMapping
            }
            var part: [Unicode.Scalar] = []
            for scalar in lower.decomposedStringWithCanonicalMapping.unicodeScalars {
                if scalar.properties.generalCategory == .nonspacingMark { continue }
                if isPunctuation(scalar) {
                    Self.endWord(&part, in: &words)
                    words.append([scalar])
                } else if isWhitespace(scalar) {
                    Self.endWord(&part, in: &words)
                } else {
                    part.append(scalar)
                }
            }
            Self.endWord(&part, in: &words)
        }
        return words
    }

    private static func endWord(_ part: inout [Unicode.Scalar], in words: inout [[Unicode.Scalar]]) {
        if !part.isEmpty {
            words.append(part)
            part = []
        }
    }

    /// Longest match first, left to right; later pieces carry "##". A word
    /// with a part that matches nothing is one unknown token.
    private func wordPieces(_ word: [Unicode.Scalar], into out: inout [Int32]) {
        if word.count > Self.longestWord {
            out.append(unknown)
            return
        }
        var found: [Int32] = []
        var start = 0
        while start < word.count {
            var end = word.count
            var match: Int32?
            while start < end {
                var piece = start > 0 ? "##" : ""
                piece.unicodeScalars.append(contentsOf: word[start..<end])
                if let id = ids[piece] {
                    match = id
                    break
                }
                end -= 1
            }
            guard let match else {
                out.append(unknown)
                return
            }
            found.append(match)
            start = end
        }
        out.append(contentsOf: found)
    }

    // MARK: Character classes, as BERT defines them

    static func isWhitespace(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x20, 0x09, 0x0A, 0x0D: return true
        default: return scalar.properties.generalCategory == .spaceSeparator
        }
    }

    static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x09, 0x0A, 0x0D: return false
        default:
            switch scalar.properties.generalCategory {
            case .control, .format, .surrogate, .privateUse, .unassigned: return true
            default: return false
            }
        }
    }

    static func isPunctuation(_ scalar: Unicode.Scalar) -> Bool {
        let value = scalar.value
        if (33...47).contains(value) || (58...64).contains(value) || (91...96).contains(value) || (123...126).contains(value) {
            return true
        }
        switch scalar.properties.generalCategory {
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation,
             .initialPunctuation, .finalPunctuation, .otherPunctuation:
            return true
        default:
            return false
        }
    }

    static func isChinese(_ value: UInt32) -> Bool {
        (0x4E00...0x9FFF).contains(value) || (0x3400...0x4DBF).contains(value)
            || (0x20000...0x2A6DF).contains(value) || (0x2A700...0x2B73F).contains(value)
            || (0x2B740...0x2B81F).contains(value) || (0x2B820...0x2CEAF).contains(value)
            || (0xF900...0xFAFF).contains(value) || (0x2F800...0x2FA1F).contains(value)
    }
}
