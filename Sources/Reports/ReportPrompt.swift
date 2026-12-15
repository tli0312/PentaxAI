import AIClient
import Foundation

/// How much the model writes: a quick summary on the quick model, or an
/// in-depth explanation on the careful model, only when asked for.
public enum ReportDepth: String, Codable, Sendable, CaseIterable {
    case quick, careful
}

/// The prompt every test report shares: the same system message, the test's
/// background, its results as JSON and what to write.
public enum ReportPrompt {
    public static let system = """
    You explain Pentax camera test results to the camera's owner. Use only the numbers given; \
    don't work out new ones such as percentages or averages. Plain words, no jargon without a short gloss. \
    The verdict is already decided; explain it, don't change it.
    """

    /// The results as the model sees them: pretty JSON with sorted keys, so
    /// the same results always give the same prompt.
    public static func json<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    /// What to write. The quick wording is the one the Hot Pixel Report has
    /// always used, so its saved summaries stay current.
    public static func instruction(verdict: Verdict, depth: ReportDepth) -> String {
        switch depth {
        case .quick:
            return """
            Write a headline (one sentence), an explanation (up to three sentences) and one suggested next step \
            (or null if nothing needs doing), for the verdict "\(verdict.rawValue)".
            """
        case .careful:
            return """
            Write a headline (one sentence), an explanation (up to eight sentences) and one suggested next step \
            (or null if nothing needs doing), for the verdict "\(verdict.rawValue)". In the explanation, say what \
            the numbers mean for this camera, how they compare with the earlier runs given (if any are given), and \
            what limits the result. Still use only numbers from the results; if no earlier runs are given, don't \
            compare.
            """
        }
    }

    public static func messages(test: String, background: String, facts: String, verdict: Verdict,
                                depth: ReportDepth, schemaInWords: Bool) -> [ChatMessage] {
        var user = """
        Test: \(test)
        \(background)

        Results (JSON):
        \(facts)

        \(instruction(verdict: verdict, depth: depth))
        """
        if schemaInWords { user += "\n\n" + ReportSummary.schemaInWordsFor(depth) }
        return [ChatMessage(.system, system), ChatMessage(.user, user)]
    }

    /// A date as the prompt gives it: "2026-12-15".
    public static func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// Whole days from one date to another, never below zero.
    public static func days(from a: Date, to b: Date) -> Int {
        max(0, Calendar(identifier: .gregorian).dateComponents([.day], from: a, to: b).day ?? 0)
    }
}

/// One decimal place, so the prompt and the screen show the same number.
func oneDecimal(_ x: Double) -> Double { (x * 10).rounded() / 10 }

/// Two decimal places, for small values such as star sizes in pixels.
func twoDecimals(_ x: Double) -> Double { (x * 100).rounded() / 100 }

/// A whole percentage.
func percent(_ part: Double, of whole: Double) -> Int? {
    guard whole > 0, part.isFinite else { return nil }
    return Int((part / whole * 100).rounded())
}

// MARK: A report ready to show

/// A line of the report's table: what it is and its value, as shown.
public struct FactRow: Sendable, Equatable, Identifiable {
    public var label: String
    public var value: String
    public var id: String { label }

    public init(_ label: String, _ value: String) {
        self.label = label
        self.value = value
    }
}

/// A chart of how something changed: one or more lines of points. `x` is a
/// date (seconds since 1970) when `xIsDate`, otherwise a plain number such as
/// an AF Fine-Tune setting.
public struct ReportChart: Sendable, Equatable, Identifiable {
    public struct Point: Sendable, Equatable {
        public var x: Double
        public var y: Double
        /// True for the run the report is about, so the chart can mark it.
        public var isCurrent: Bool

        public init(x: Double, y: Double, isCurrent: Bool = false) {
            self.x = x
            self.y = y
            self.isCurrent = isCurrent
        }
    }

    public struct Series: Sendable, Equatable {
        public var name: String
        public var points: [Point]

        public init(name: String, points: [Point]) {
            self.name = name
            self.points = points
        }
    }

    public var title: String
    public var xTitle: String
    public var yTitle: String
    public var xIsDate: Bool
    public var series: [Series]
    /// A short line under the chart, such as what limits a comparison.
    public var note: String?
    public var id: String { title }

    public init(title: String, xTitle: String, yTitle: String, xIsDate: Bool, series: [Series], note: String? = nil) {
        self.title = title
        self.xTitle = xTitle
        self.yTitle = yTitle
        self.xIsDate = xIsDate
        self.series = series
        self.note = note
    }

    /// Whether there's anything worth drawing: two or more points in a line.
    public var hasLine: Bool { series.contains { $0.points.count >= 2 } }
}

/// Everything one report shows and sends: worked out in code from saved
/// runs, before the model is asked anything.
public struct BuiltReport: Sendable, Equatable {
    /// The test's name, like "AF Fine-Tune".
    public var test: String
    /// Names the saved summaries of this run.
    public var stem: String
    public var camera: String
    public var date: Date
    public var verdict: Verdict
    public var verdictReason: String
    public var rows: [FactRow]
    public var charts: [ReportChart]
    public var background: String
    /// The results as JSON for a quick summary (the last few runs) and for an
    /// in-depth explanation (more of the history).
    public var quickFacts: String
    public var carefulFacts: String

    public init(test: String, stem: String, camera: String, date: Date, verdict: Verdict, verdictReason: String,
                rows: [FactRow], charts: [ReportChart], background: String, quickFacts: String, carefulFacts: String) {
        self.test = test
        self.stem = stem
        self.camera = camera
        self.date = date
        self.verdict = verdict
        self.verdictReason = verdictReason
        self.rows = rows
        self.charts = charts
        self.background = background
        self.quickFacts = quickFacts
        self.carefulFacts = carefulFacts
    }

    public func messages(depth: ReportDepth, schemaInWords: Bool) -> [ChatMessage] {
        ReportPrompt.messages(test: test, background: background,
                              facts: depth == .careful ? carefulFacts : quickFacts,
                              verdict: verdict, depth: depth, schemaInWords: schemaInWords)
    }

    /// The verdict's title for this test. "Too short to judge" is the Hot
    /// Pixel Report's; the other tests can't judge for other reasons.
    public var verdictTitle: String {
        verdict == .inconclusive ? "Can't judge this run" : verdict.title
    }
}

/// Which earlier runs a report may compare with: same body, and where the
/// lens matters, the same lens. Given as closures so the reports don't
/// depend on where body names are kept.
public struct ReportContext: Sendable {
    /// Which history a camera belongs to; two runs compare only when equal.
    public var bodyKey: @Sendable (_ model: String, _ bodyID: String?) -> String
    /// The camera's name as the owner sees it: a nickname or the model.
    public var cameraName: @Sendable (_ model: String, _ bodyID: String?) -> String
    public var thresholds: ReportThresholds

    public init(bodyKey: @escaping @Sendable (String, String?) -> String,
                cameraName: @escaping @Sendable (String, String?) -> String,
                thresholds: ReportThresholds = .standard) {
        self.bodyKey = bodyKey
        self.cameraName = cameraName
        self.thresholds = thresholds
    }

    /// For tests and for runs with no body directory: the model alone.
    public static let byModel = ReportContext(
        bodyKey: { model, bodyID in bodyID.map { "body:" + $0 } ?? "model:" + model.uppercased() },
        cameraName: { model, _ in model })

    /// How many earlier runs go in a quick summary and in an in-depth one.
    public static let quickEarlier = 3
    public static let carefulEarlier = 10
}
