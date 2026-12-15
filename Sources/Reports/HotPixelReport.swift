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
    /// The test can't say, such as a dark frame too short to show hot pixels.
    case inconclusive

    public var title: String {
        switch self {
        case .pass: return "All good"
        case .watch: return "Keep an eye on it"
        case .act: return "Worth acting on"
        case .inconclusive: return "Too short to judge"
        }
    }
}

/// The thresholds a hot pixel check is judged by. Editable in Settings.
/// Only hot pixels visible in photos (level 200 and up) count.
public struct HotPixelThresholds: Codable, Sendable, Equatable {
    /// New visible pixels since the last check that make it "watch".
    public var watchNewBright: Int
    /// New visible pixels since the last check that make it "act".
    public var actNewBright: Int
    /// Visible pixels in all that make it "watch".
    public var watchTotalBright: Int
    /// Visible pixels in all that make it "act".
    public var actTotalBright: Int
    /// A temperature difference (°C) above which two checks aren't a fair comparison.
    public var comparableTemperature: Int
    /// The shortest dark frame, in seconds, that can show hot pixels. Shorter
    /// ones are "too short to judge" and aren't used for comparisons.
    public var shortestExposure: Int
    /// A difference in counting level above which two checks aren't a fair
    /// comparison. The level adapts to each frame's noise.
    public var comparableLevel: Int

    public init(watchNewBright: Int = 1, actNewBright: Int = 5, watchTotalBright: Int = 10, actTotalBright: Int = 40,
                comparableTemperature: Int = 8, shortestExposure: Int = 1, comparableLevel: Int = 15) {
        self.watchNewBright = watchNewBright
        self.actNewBright = actNewBright
        self.watchTotalBright = watchTotalBright
        self.actTotalBright = actTotalBright
        self.comparableTemperature = comparableTemperature
        self.shortestExposure = shortestExposure
        self.comparableLevel = comparableLevel
    }

    public static let standard = HotPixelThresholds()

    // Thresholds saved by an older version lack the newer fields.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = HotPixelThresholds()
        watchNewBright = try c.decodeIfPresent(Int.self, forKey: .watchNewBright) ?? d.watchNewBright
        actNewBright = try c.decodeIfPresent(Int.self, forKey: .actNewBright) ?? d.actNewBright
        watchTotalBright = try c.decodeIfPresent(Int.self, forKey: .watchTotalBright) ?? d.watchTotalBright
        actTotalBright = try c.decodeIfPresent(Int.self, forKey: .actTotalBright) ?? d.actTotalBright
        comparableTemperature = try c.decodeIfPresent(Int.self, forKey: .comparableTemperature) ?? d.comparableTemperature
        shortestExposure = try c.decodeIfPresent(Int.self, forKey: .shortestExposure) ?? d.shortestExposure
        comparableLevel = try c.decodeIfPresent(Int.self, forKey: .comparableLevel) ?? d.comparableLevel
    }

    /// Whether a dark frame with this exposure is long enough to judge.
    /// An exposure that can't be read counts as long enough.
    public func longEnough(_ exposure: String?) -> Bool {
        guard let seconds = ExposureTime.seconds(exposure) else { return true }
        return seconds >= Double(shortestExposure)
    }
}

/// Reads exposure times as the photo's facts give them: "30 s", "1/50 s", "2.5 s".
public enum ExposureTime {
    public static func seconds(_ text: String?) -> Double? {
        guard var text = text?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        for suffix in ["sec", "s", "\"", "″"] where text.hasSuffix(suffix) {
            text = String(text.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
            break
        }
        let parts = text.split(separator: "/")
        if parts.count == 2, let a = Double(parts[0]), let b = Double(parts[1]), b > 0 { return a / b }
        if parts.count == 1, let value = Double(text) { return value }
        return nil
    }
}

/// Everything a hot pixel report says, worked out in code from one check
/// and the ones before it. This is all the model sees: no serial number, no
/// location, no file paths. The JSON names say what each count means, so
/// the model can't take medium ones for the dots you'd see in photos.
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
        public var newVisible: Int
        public var stillThere: Int
        public var gone: Int
        public var previousExposure: String?
        public var previousTemperatureC: Int?
        public var previousCountedFromLevel: Int
        /// New, still there and gone are counted from the higher of the two
        /// counting levels, so a lower cutoff doesn't show up as new pixels.
        public var comparedFromLevel: Int
        /// False when the two checks differ in exposure, ISO or temperature
        /// by more than the threshold, so the change may not be the sensor's.
        public var fairComparison: Bool
        public var whyNotFair: String?

        enum CodingKeys: String, CodingKey {
            case previousDate, daysSincePrevious, stillThere, gone, previousExposure, previousTemperatureC,
                 previousCountedFromLevel, fairComparison, whyNotFair
            case comparedFromLevel = "newStillThereAndGoneCountedFromLevel"
            case new = "newHotPixelsAnyLevel"
            case newVisible = "newVisibleInPhotos_level200plus"
        }
    }

    public struct EarlierCheck: Codable, Sendable, Equatable {
        public var date: String
        public var exposure: String?
        public var hotPixels: Int
        public var visible: Int
        public var temperatureC: Int?

        enum CodingKeys: String, CodingKey {
            case date, exposure, temperatureC
            case hotPixels = "allHotPixels"
            case visible = "visibleInPhotos_level200plus"
        }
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
    /// Level 200 and up: the dots that show in photos.
    public var visible: Int
    /// Level 100 to 199: usually hidden, but can show in a pushed photo.
    public var medium: Int
    /// Below 100: hidden in the noise.
    public var faint: Int
    /// Where they are, in a 3 × 3 grid over the frame, top row first.
    public var whereOnSensor: [[Int]]
    public var brightest: [Pixel]
    public var comparison: Comparison?
    public var earlierChecks: [EarlierCheck]
    public var verdict: Verdict
    public var verdictReason: String

    enum CodingKeys: String, CodingKey {
        case camera, date, exposure, iso, temperatureC, shutterCount, imageWidth, imageHeight, sensitivity,
             countedFromLevel, countStoppedAtMaximum, brightest, comparison, earlierChecks, verdict, verdictReason
        case hotPixels = "allHotPixels"
        case visible = "visibleInPhotos_level200plus"
        case medium = "mediumUsuallyHidden_level100to199"
        case faint = "faintHidden_below100"
        case whereOnSensor = "allHotPixelsIn3x3Grid_topRowFirst"
    }

    /// Builds the input from a check, the check before it of the same body
    /// (if any), and up to three earlier checks of that body.
    public static func make(camera: String, date: Date, exposure: String?, iso: Int?, temperature: Int?,
                            shutterCount: Int?, width: Int, height: Int, sensitivity: String, threshold: Int,
                            pixels: [HotPixel], truncated: Bool,
                            previous: (date: Date, exposure: String?, iso: Int?, temperature: Int?, threshold: Int,
                                       pixels: [HotPixel])?,
                            earlier: [(date: Date, exposure: String?, pixels: [HotPixel], temperature: Int?)],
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
            let level = comparedLevel(threshold, previous.threshold)
            let result = HotPixelFinder.compare(pixels.filter { $0.level >= level },
                                                with: previous.pixels.filter { $0.level >= level })
            var reasons: [String] = []
            if previous.exposure != exposure || previous.iso != iso { reasons.append("different exposure or ISO") }
            if let a = temperature, let b = previous.temperature, abs(a - b) > thresholds.comparableTemperature {
                reasons.append("camera temperature differs by \(abs(a - b)) °C")
            }
            if abs(threshold - previous.threshold) > thresholds.comparableLevel {
                reasons.append("counted from different levels (\(threshold) and \(previous.threshold))")
            }
            let days = Calendar(identifier: .gregorian).dateComponents([.day], from: previous.date, to: date).day ?? 0
            comparison = Comparison(previousDate: day(previous.date), daysSincePrevious: max(0, days),
                                    new: result.new.count, newVisible: HotPixelBands(result.new).bright,
                                    stillThere: result.still.count, gone: result.gone.count,
                                    previousExposure: previous.exposure,
                                    previousTemperatureC: previous.temperature,
                                    previousCountedFromLevel: previous.threshold, comparedFromLevel: level,
                                    fairComparison: reasons.isEmpty,
                                    whyNotFair: reasons.isEmpty ? nil : reasons.joined(separator: "; "))
        }

        let (verdict, reason) = judge(visible: bands.bright, exposure: exposure, comparison: comparison,
                                      thresholds: thresholds)
        return HotPixelReportInput(
            camera: camera, date: day(date), exposure: exposure, iso: iso, temperatureC: temperature,
            shutterCount: shutterCount, imageWidth: width, imageHeight: height, sensitivity: sensitivity,
            countedFromLevel: threshold, hotPixels: pixels.count, countStoppedAtMaximum: truncated,
            visible: bands.bright, medium: bands.middle, faint: bands.faint, whereOnSensor: grid,
            brightest: Array(brightest), comparison: comparison,
            earlierChecks: earlier.prefix(3).map {
                EarlierCheck(date: day($0.date), exposure: $0.exposure, hotPixels: $0.pixels.count,
                             visible: HotPixelBands($0.pixels).bright, temperatureC: $0.temperature)
            },
            verdict: verdict, verdictReason: reason)
    }

    /// The verdict, from the thresholds alone.
    public static func judge(visible: Int, exposure: String?, comparison: Comparison?,
                             thresholds: HotPixelThresholds) -> (Verdict, String) {
        if !thresholds.longEnough(exposure), let exposure {
            return (.inconclusive, "a \(exposure) exposure is too short to show hot pixels; "
                    + "take the dark frame at \(thresholds.shortestExposure) s or longer")
        }
        if let comparison, comparison.fairComparison {
            if comparison.newVisible >= thresholds.actNewBright {
                return (.act, "\(comparison.newVisible) new hot pixels visible in photos since the last check")
            }
        }
        if visible >= thresholds.actTotalBright {
            return (.act, "\(visible) hot pixels visible in photos")
        }
        if let comparison, comparison.fairComparison, comparison.newVisible >= thresholds.watchNewBright {
            return (.watch, "\(comparison.newVisible) new hot pixels visible in photos since the last check")
        }
        if visible >= thresholds.watchTotalBright {
            return (.watch, "\(visible) hot pixels visible in photos")
        }
        let few = visible == 0 ? "no hot pixels visible in photos" : "only \(visible) hot pixels visible in photos"
        if let comparison, !comparison.fairComparison {
            return (.pass, few + "; the comparison with the last check isn't a fair one")
        }
        return (.pass, few + (comparison == nil ? "" : " and none new"))
    }

    /// The level two checks are compared from: the higher of their two
    /// counting levels, so both counted every pixel at that level and up.
    public static func comparedLevel(_ a: Int, _ b: Int) -> Int { max(a, b) }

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

    /// Bumped when the prompt changes, so summaries written for an older
    /// prompt are written again rather than shown.
    public static let version = 3

    public static let background = """
    About this test: a hot pixel is a sensor pixel that glows on its own, so it shows as a coloured dot in \
    long exposures and night shots. The check reads a dark frame (a photo taken with the lens cap on). \
    Only the count named visibleInPhotos_level200plus (level 200 or more out of 255) is dots you'd see in a \
    photo. The medium ones (level 100 to 199) usually stay hidden and show only in a photo pushed hard in \
    editing; the faint ones stay hidden in the noise. Never call medium or faint ones visible, very bright \
    or dots in photos. Heat and long exposures bring out more, and a dark frame shorter than about a \
    second shows almost none, so it can't vouch for the sensor. Pentax bodies can map hot pixels out with \
    Pixel Mapping in the camera's setup menu; a check before and after shows what it changed. A comparison \
    is fair only at similar exposure, ISO and camera temperature. The level a pixel has to reach to be \
    counted (countedFromLevel) adapts to each frame's noise, so a lower level counts many more faint ones; \
    totals counted from different levels can't be compared, and new, still there and gone are counted from \
    the higher of the two levels.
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
