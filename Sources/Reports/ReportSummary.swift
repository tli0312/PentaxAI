import AIClient
import Foundation

/// What the model writes for a test report. The verdict is not here: it
/// comes from fixed thresholds in code, so the model can't talk a bad
/// result into a good one.
public struct ReportSummary: Codable, Sendable, Equatable {
    public enum Confidence: String, Codable, Sendable, CaseIterable {
        case high, medium, low
    }

    /// One sentence.
    public var headline: String
    /// Up to three sentences.
    public var explanation: String
    /// One sentence, or nil when there's nothing to do.
    public var nextStep: String?
    public var confidence: Confidence
    /// The numbers the model says it used, checked against the input.
    public var numbersCited: [Double]

    public init(headline: String, explanation: String, nextStep: String?, confidence: Confidence, numbersCited: [Double]) {
        self.headline = headline
        self.explanation = explanation
        self.nextStep = nextStep
        self.confidence = confidence
        self.numbersCited = numbersCited
    }

    enum CodingKeys: String, CodingKey {
        case headline, explanation
        case nextStep = "next_step"
        case confidence
        case numbersCited = "numbers_cited"
    }

    /// The JSON schema sent with the request, when the server passes it on.
    public static let schema: JSONValue = schemaFor(.quick)

    /// The schema for a quick summary or an in-depth explanation.
    public static func schemaFor(_ depth: ReportDepth) -> JSONValue {
        let explanation: JSONValue = depth == .careful
            ? ["type": "string", "description": "Up to eight sentences: what the numbers mean for this camera, how they compare with earlier runs, and what limits the result."]
            : ["type": "string", "description": "Up to three sentences: what the numbers mean for this camera."]
        return [
        "type": "object",
        "additionalProperties": false,
        "required": ["headline", "explanation", "next_step", "confidence", "numbers_cited"],
        "properties": [
            "headline": ["type": "string", "description": "One sentence: the result in plain words."],
            "explanation": explanation,
            "next_step": ["type": ["string", "null"], "description": "One sentence suggesting what to do next, or null."],
            "confidence": ["type": "string", "enum": ["high", "medium", "low"]],
            "numbers_cited": ["type": "array", "items": ["type": "number"],
                              "description": "Every number used in the text above, copied from the input."],
        ],
        ]
    }

    /// The same, said in words, for servers that don't pass the schema on.
    public static let schemaInWords = schemaInWordsFor(.quick)

    public static func schemaInWordsFor(_ depth: ReportDepth) -> String {
        let length = depth == .careful ? "up to eight sentences" : "up to three sentences"
        return """
        Reply with one JSON object and nothing else, with exactly these keys:
        "headline" (string, one sentence), "explanation" (string, \(length)),
        "next_step" (string with one sentence, or null), "confidence" ("high", "medium" or "low"),
        "numbers_cited" (array of every number you used, copied from the input).
        """
    }

    /// Reads a reply. Accepts a JSON object on its own, inside a ```json
    /// block, or with words around it.
    public static func decode(_ text: String) throws -> ReportSummary {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end else {
            throw ReportProblem.notJSON
        }
        let json = String(text[start...end])
        do {
            let summary = try JSONDecoder().decode(ReportSummary.self, from: Data(json.utf8))
            return summary.trimmed()
        } catch {
            throw ReportProblem.notJSON
        }
    }

    func trimmed() -> ReportSummary {
        var copy = self
        copy.headline = headline.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.explanation = explanation.trimmingCharacters(in: .whitespacesAndNewlines)
        let step = nextStep?.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.nextStep = (step?.isEmpty ?? true) ? nil : step
        return copy
    }

    /// All the text a person reads.
    public var allText: String {
        [headline, explanation, nextStep ?? ""].joined(separator: "\n")
    }
}

/// Why a model's reply wasn't used.
public enum ReportProblem: Error, Equatable, CustomStringConvertible {
    case notJSON
    case empty
    case numbersNotGiven([String])

    public var description: String {
        switch self {
        case .notJSON: return "the reply wasn't the JSON asked for"
        case .empty: return "the reply had no headline"
        case .numbersNotGiven(let numbers): return "the reply used numbers it wasn't given: \(numbers.joined(separator: ", "))"
        }
    }
}

/// Checks that a model used only the numbers it was given.
public enum NumberCheck {
    /// The numbers in a piece of text, as written. A hyphen counts as a
    /// minus sign only when it doesn't follow a letter or digit, so "K-1"
    /// gives 1 and "2026-12-15" gives 2026, 12 and 15.
    public static func numbers(in text: String) -> [String] {
        let pattern = #"(?<![\p{L}\p{N}.])-?\d+(?:[.,]\d+)?|(?<=[\p{L}\p{N}])\d+(?:\.\d+)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        var out: [String] = []
        for match in regex.matches(in: text, range: range) {
            if let r = Range(match.range, in: text) { out.append(String(text[r])) }
        }
        // "1,500" written with a thousands comma is one number.
        return out
    }

    static func value(_ written: String) -> Double? {
        var text = written
        // 1,500 is fifteen hundred; 1,5 (a decimal comma) is one and a half.
        if let comma = text.firstIndex(of: ",") {
            let after = text[text.index(after: comma)...]
            text = after.count == 3 ? text.replacingOccurrences(of: ",", with: "") : text.replacingOccurrences(of: ",", with: ".")
        }
        return Double(text).map(abs)
    }

    /// The numbers in `reply` (and the cited list) that aren't among the
    /// numbers in `given`. A number counts as given when it matches one
    /// exactly, or is one rounded to a whole number or one decimal place.
    public static func unexpected(in summary: ReportSummary, given: String) -> [String] {
        let allowed = Set(numbers(in: given).compactMap(value))
        let rounded = Set(allowed.map { $0.rounded() } + allowed.map { ($0 * 10).rounded() / 10 })
        func ok(_ x: Double) -> Bool { allowed.contains(x) || rounded.contains(x) }
        var bad: [String] = []
        for written in numbers(in: summary.allText) {
            guard let x = value(written) else { continue }
            if !ok(x) && !bad.contains(written) { bad.append(written) }
        }
        for x in summary.numbersCited where !ok(abs(x)) {
            let written = x == x.rounded() ? String(Int(x)) : String(x)
            if !bad.contains(written) { bad.append(written) }
        }
        return bad
    }
}
