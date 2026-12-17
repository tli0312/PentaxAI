import Foundation

/// A piece of one manual page, the unit that is searched and quoted.
public struct ManualChunk: Sendable, Equatable {
    public var page: Int
    public var printed: Int?
    public var heading: String
    /// The text, starting with the heading so the chunk still says
    /// "Astrotracer" when the word is two paragraphs up.
    public var text: String

    public init(page: Int, printed: Int?, heading: String, text: String) {
        self.page = page
        self.printed = printed
        self.heading = heading
        self.text = text
    }
}

/// Splits pages into chunks of about 300 words. A chunk never spans two
/// pages, so every chunk has one page to cite. 300 words with the heading
/// stays under the 512-token limit of embedding models like bge-base.
public enum Chunker {
    public static let maxWords = 300
    public static let overlapWords = 40

    public static func chunks(of pages: [ManualPage], maxWords: Int = maxWords, overlap: Int = overlapWords) -> [ManualChunk] {
        pages.flatMap { chunks(of: $0, maxWords: maxWords, overlap: overlap) }
    }

    public static func chunks(of page: ManualPage, maxWords: Int = maxWords, overlap: Int = overlapWords) -> [ManualChunk] {
        // Words, remembering which ones end a line, so menu lists keep their shape.
        var words: [(word: String, endsLine: Bool)] = []
        for line in page.text.components(separatedBy: "\n") {
            let parts = line.split(whereSeparator: \.isWhitespace).map(String.init)
            for (i, part) in parts.enumerated() {
                words.append((part, i == parts.count - 1))
            }
        }
        guard !words.isEmpty else { return [] }
        let heading = page.heading
        let headingWords = heading.split(whereSeparator: \.isWhitespace).count
        let budget = max(20, maxWords - headingWords)
        let step = max(1, budget - max(0, min(overlap, budget / 2)))
        var out: [ManualChunk] = []
        var start = 0
        while start < words.count {
            let end = min(words.count, start + budget)
            var text = ""
            for (i, w) in words[start..<end].enumerated() {
                text += w.word
                if start + i < end - 1 { text += w.endsLine ? "\n" : " " }
            }
            if !heading.isEmpty && !text.hasPrefix(heading) {
                text = heading + "\n" + text
            }
            out.append(ManualChunk(page: page.index, printed: page.printed, heading: heading, text: text))
            if end == words.count { break }
            start += step
        }
        return out
    }
}

/// Which body a manual is for.
public enum BodyTagger {
    /// The body of a file: your correction first, then the download list,
    /// then a body name in the file name, then one on the first pages.
    /// `knownBodies` are the names to look for, such as "K-1" and "KP".
    public static func tag(fileName: String, firstPagesText: String, catalog: ManualCatalog,
                           override: String?, knownBodies: [String]) -> String {
        if let override, !override.trimmingCharacters(in: .whitespaces).isEmpty { return override }
        if let entry = catalog.entry(forFileName: fileName) { return entry.body }
        // A PDF saved from Ricoh's page by hand keeps Ricoh's name, such as k-1-2.pdf.
        if let entry = catalog.downloads.first(where: {
            URL(string: $0.url)?.lastPathComponent.caseInsensitiveCompare(fileName) == .orderedSame
        }) { return entry.body }
        let names = Array(Set(knownBodies + catalog.downloads.map(\.body))).filter { !$0.isEmpty }
        let stem = (fileName as NSString).deletingPathExtension
        if let body = find(names, in: stem) { return body }
        if let body = find(names, in: firstPagesText) { return body }
        return ""
    }

    /// The longest body name that appears as a whole word, so "K-1 Mark II"
    /// wins over "K-1" and "K-1" isn't found in "K-10".
    static func find(_ names: [String], in text: String) -> String? {
        let sorted = names.sorted { $0.count > $1.count }
        for name in sorted {
            let escaped = NSRegularExpression.escapedPattern(for: name)
                .replacingOccurrences(of: "\\ ", with: "[\\s_]+")
                .replacingOccurrences(of: " ", with: "[\\s_]+")
            // No letter or digit right before or after, and "K-1" doesn't count
            // when followed by " Mark", which is another body, nor in "k-1-2"
            // (Ricoh's file name for the K-1 Mark II manual).
            let pattern = "(?<![\\p{L}\\p{N}])" + escaped + "(?![\\p{L}\\p{N}])(?!-\\p{N})(?![\\s_]+Mark)"
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            if regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil { return name }
        }
        return nil
    }
}

/// Turns a question into a full-text query: each word on its own, quoted,
/// so menu names like "AF.S" or "Custom Image" match exactly, joined with OR
/// and ranked by how well the chunk matches.
public enum FTSQuery {
    static let stopWords: Set<String> = [
        "a", "an", "and", "are", "as", "at", "be", "by", "can", "do", "does", "for", "from", "how", "i", "in", "is",
        "it", "its", "me", "my", "of", "on", "or", "the", "to", "what", "when", "where", "which", "who", "why", "with",
        "you", "your", "this", "that", "there", "should", "would", "could", "will", "camera", "pentax", "manual",
        "set", "use", "using", "get", "make", "want", "if", "about", "into", "than", "then", "so", "any", "all",
    ]

    /// Short names that manuals usually spell out, or explain under another
    /// heading: "How do I turn on MF?" also searches for "manual focus" and
    /// "focus mode", which is where the K-1 manual explains the switch.
    static let expansions: [String: [String]] = [
        "mf": ["manual focus", "focus mode"],
        "af": ["autofocus", "focus mode"],
        "wb": ["white balance"],
        "awb": ["white balance"],
        "ev": ["exposure compensation"],
        "sr": ["shake reduction"],
        "lv": ["live view"],
    ]

    public static func make(_ question: String) -> String? {
        let cleaned = searchTerms(question).map { $0.replacingOccurrences(of: "\"", with: "\"\"") }
        guard !cleaned.isEmpty else { return nil }
        return cleaned.map { "\"\($0)\"" }.joined(separator: " OR ")
    }

    /// The search words of a question, in lower case.
    public static func words(_ question: String) -> [String] {
        searchTerms(question).map { $0.lowercased() }
    }

    /// The question's terms, then the spelled-out forms of its short names.
    static func searchTerms(_ question: String) -> [String] {
        var out = terms(question)
        for term in out {
            for extra in expansions[term.lowercased()] ?? [] where !out.contains(where: { $0.lowercased() == extra }) {
                out.append(extra)
            }
        }
        return out
    }

    /// The words and quoted phrases of a question, without the common
    /// words that every page has.
    static func terms(_ question: String) -> [String] {
        var terms: [String] = []
        // Text in quotes is kept as one phrase.
        var rest = question
        let quoted = try? NSRegularExpression(pattern: "\"([^\"]+)\"|“([^”]+)”")
        if let quoted {
            let range = NSRange(question.startIndex..., in: question)
            for match in quoted.matches(in: question, range: range) {
                for g in 1...2 {
                    if let r = Range(match.range(at: g), in: question) {
                        terms.append(String(question[r]))
                    }
                }
            }
            rest = quoted.stringByReplacingMatches(in: question, range: range, withTemplate: " ")
        }
        for raw in rest.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == "?" || $0 == "!" || $0 == ";" || $0 == "(" || $0 == ")" }) {
            var word = String(raw)
            while let last = word.last, ".:'’".contains(last) { word.removeLast() }
            while let first = word.first, "'‘".contains(first) { word.removeFirst() }
            if word.hasSuffix("'s") || word.hasSuffix("’s") { word = String(word.dropLast(2)) }
            let lower = word.lowercased()
            guard !lower.isEmpty, !stopWords.contains(lower) else { continue }
            // Single letters mean nothing alone, except digits like "3".
            if word.count == 1 && !word.allSatisfy(\.isNumber) { continue }
            if !terms.contains(where: { $0.lowercased() == lower }) { terms.append(word) }
        }
        return terms.filter { $0.contains(where: { $0.isLetter || $0.isNumber }) }
    }
}
