import AIClient
import Foundation
import ImageKit

/// The verdict on a test, from fixed thresholds in code.
public enum Verdict: String, Codable, Sendable, CaseIterable {
    /// Nothing to do.
    case pass
    /// Worth keeping an eye on.
    case watch
    /// Worth doing something about.
    case act

    public var title: String {
        switch self {
        case .pass: return "All good"
        case .watch: return "Keep an eye on it"
        case .act: return "Worth acting on"
        }
    }
}

/// The thresholds a hot pixel check is judged by. Editable in Settings.
/// Only very bright hot pixels (level 200 and up) count, since those are
/// the ones that show as coloured dots in photos.
public struct HotPixelThresholds: Codable, Sendable, Equatable {
    /// New very bright pixels since the last check that make it "watch".
    public var watchNewBright: Int
    /// New very bright pixels since the last check that make it "act".
    public var actNewBright: Int
    /// Very bright pixels in all that make it "watch".
    public var watchTotalBright: Int
    /// Very bright pixels in all that make it "act".
    public var actTotalBright: Int
    /// A temperature difference (°C) above which two checks aren't a fair comparison.
    public var comparableTemperature: Int

    public init(watchNewBright: Int = 1, actNewBright: Int = 5, watchTotalBright: Int = 10, actTotalBright: Int = 40,
                comparableTemperature: Int = 8) {
        self.watchNewBright = watchNewBright
        self.actNewBright = actNewBright
        self.watchTotalBright = watchTotalBright
        self.actTotalBright = actTotalBright
        self.comparableTemperature = comparableTemperature
    }

    public static let standard = HotPixelThresholds()
}

/// Everything a hot pixel report says, worked out in code from one check
/// and the ones before it. This is all the model sees: no serial number, no
/// location, no file paths.
public struct HotPixelReportInput: Codable, Sendable, Equatable {
    public struct Pixel: Codable, Sendable, Equatable {
        public var x: Int
        public var y: Int
        public var level: Int
    }

    public struct Comparison: Codable, Sendable, Equatable {
        public var previousDate: String
        public var daysSincePrevious: Int
        public var new: Int
        public var newVeryBright: Int
        public var stillThere: Int
        public var gone: Int
        public var previousTemperatureC: Int?
        /// False when the two checks differ in exposure, ISO or temperature
        /// by more than the threshold, so the change may not be the sensor's.
        public var fairComparison: Bool
        public var whyNotFair: String?
    }

    public struct EarlierCheck: Codable, Sendable, Equatable {
        public var date: String
        public var hotPixels: Int
        public var veryBright: Int
        public var temperatureC: Int?
    }

    public var camera: String
    public var date: String
    public var exposure: String?
    public var iso: Int?
    public var temperatureC: Int?
    public var shutterCount: Int?
    public var imageWidth: Int
    public var imageHeight: Int
    public var sensitivity: String
    public var countedFromLevel: Int
    public var hotPixels: Int
    public var countStoppedAtMaximum: Bool
    public var veryBright: Int
    public var bright: Int
    public var faint: Int
    /// Where they are, in a 3 × 3 grid over the frame, top row first.
    public var whereOnSensor: [[Int]]
    public var brightest: [Pixel]
    public var comparison: Comparison?
    public var earlierChecks: [EarlierCheck]
    public var verdict: Verdict
    public var verdictReason: String

    /// Builds the input from a check, the check before it of the same body
    /// (if any), and up to three earlier checks of that body.
    public static func make(camera: String, date: Date, exposure: String?, iso: Int?, temperature: Int?,
                            shutterCount: Int?, width: Int, height: Int, sensitivity: String, threshold: Int,
                            pixels: [HotPixel], truncated: Bool,
                            previous: (date: Date, exposure: String?, iso: Int?, temperature: Int?, pixels: [HotPixel])?,
                            earlier: [(date: Date, pixels: [HotPixel], temperature: Int?)],
                            thresholds: HotPixelThresholds = .standard) -> HotPixelReportInput {
        let bands = HotPixelBands(pixels)
        var grid = [[0, 0, 0], [0, 0, 0], [0, 0, 0]]
        for p in pixels {
            let col = min(2, max(0, p.x * 3 / max(1, width)))
            let row = min(2, max(0, p.y * 3 / max(1, height)))
            grid[row][col] += 1
        }
        let brightest = pixels.sorted { $0.level > $1.level }.prefix(8).map { Pixel(x: $0.x, y: $0.y, level: $0.level) }

        var comparison: Comparison?
        if let previous {
            let result = HotPixelFinder.compare(pixels, with: previous.pixels)
            var reasons: [String] = []
            if previous.exposure != exposure || previous.iso != iso { reasons.append("different exposure or ISO") }
            if let a = temperature, let b = previous.temperature, abs(a - b) > thresholds.comparableTemperature {
                reasons.append("camera temperature differs by \(abs(a - b)) °C")
            }
            let days = Calendar(identifier: .gregorian).dateComponents([.day], from: previous.date, to: date).day ?? 0
            comparison = Comparison(previousDate: day(previous.date), daysSincePrevious: max(0, days),
                                    new: result.new.count, newVeryBright: HotPixelBands(result.new).bright,
                                    stillThere: result.still.count, gone: result.gone.count,
                                    previousTemperatureC: previous.temperature,
                                    fairComparison: reasons.isEmpty,
                                    whyNotFair: reasons.isEmpty ? nil : reasons.joined(separator: "; "))
        }

        let (verdict, reason) = judge(veryBright: bands.bright, comparison: comparison, thresholds: thresholds)
        return HotPixelReportInput(
            camera: camera, date: day(date), exposure: exposure, iso: iso, temperatureC: temperature,
            shutterCount: shutterCount, imageWidth: width, imageHeight: height, sensitivity: sensitivity,
            countedFromLevel: threshold, hotPixels: pixels.count, countStoppedAtMaximum: truncated,
            veryBright: bands.bright, bright: bands.middle, faint: bands.faint, whereOnSensor: grid,
            brightest: Array(brightest), comparison: comparison,
            earlierChecks: earlier.prefix(3).map {
                EarlierCheck(date: day($0.date), hotPixels: $0.pixels.count, veryBright: HotPixelBands($0.pixels).bright,
                             temperatureC: $0.temperature)
            },
            verdict: verdict, verdictReason: reason)
    }

    /// The verdict, from the thresholds alone.
    public static func judge(veryBright: Int, comparison: Comparison?, thresholds: HotPixelThresholds) -> (Verdict, String) {
        if let comparison, comparison.fairComparison {
            if comparison.newVeryBright >= thresholds.actNewBright {
                return (.act, "\(comparison.newVeryBright) new very bright hot pixels since the last check")
            }
        }
        if veryBright >= thresholds.actTotalBright {
            return (.act, "\(veryBright) very bright hot pixels in all")
        }
        if let comparison, comparison.fairComparison, comparison.newVeryBright >= thresholds.watchNewBright {
            return (.watch, "\(comparison.newVeryBright) new very bright hot pixels since the last check")
        }
        if veryBright >= thresholds.watchTotalBright {
            return (.watch, "\(veryBright) very bright hot pixels in all")
        }
        if let comparison, !comparison.fairComparison {
            return (.pass, "few very bright hot pixels; the comparison with the last check isn't a fair one")
        }
        return (.pass, "few very bright hot pixels" + (comparison == nil ? "" : " and none new"))
    }

    static func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

/// The prompt for a hot pixel report.
public enum HotPixelPrompt {
    public static let system = """
    You explain Pentax camera test results to the camera's owner. Use only the numbers given; \
    don't work out new ones such as percentages or averages. Plain words, no jargon without a short gloss. \
    The verdict is already decided; explain it, don't change it.
    """

    public static let background = """
    About this test: a hot pixel is a sensor pixel that glows on its own, so it shows as a coloured dot in \
    long exposures and night shots. The check reads a dark frame (a photo taken with the lens cap on). \
    "Very bright" means level 200 or more out of 255: those are the dots you'd see in a photo. Faint ones \
    usually stay hidden in the noise. Heat and long exposures bring out more. Pentax bodies can map hot \
    pixels out with Pixel Mapping in the camera's setup menu; a check before and after shows what it changed. \
    A comparison is fair only at similar exposure, ISO and camera temperature.
    """

    public static func messages(for input: HotPixelReportInput, schemaInWords: Bool) -> [ChatMessage] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let facts = (try? encoder.encode(input)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        var user = """
        Test: Hot Pixel Check
        \(background)

        Results (JSON):
        \(facts)

        Write a headline (one sentence), an explanation (up to three sentences) and one suggested next step \
        (or null if nothing needs doing), for the verdict "\(input.verdict.rawValue)".
        """
        if schemaInWords { user += "\n\n" + ReportSummary.schemaInWords }
        return [ChatMessage(.system, system), ChatMessage(.user, user)]
    }
}
