import Foundation
import ImageKit
import ToolKit

/// What an AF Fine-Tune report tells the model, worked out in code from a
/// saved run and earlier runs of the same body and lens. Raw sharpness
/// scores are left out: they mean nothing outside their own run, so each
/// setting is given as a percentage of the best one.
public struct FineTuneReportInput: Codable, Sendable, Equatable {
    public struct Setting: Codable, Sendable, Equatable {
        public var setting: Int
        public var percentOfBest: Int
        public var shots: Int
        /// The spread between repeat shots, as a percentage of their average;
        /// nil with one shot.
        public var repeatSpreadPercent: Int?

        enum CodingKeys: String, CodingKey {
            case setting = "afFineAdjustment"
            case percentOfBest = "sharpnessPercentOfBestSetting"
            case shots = "shotsMeasured"
            case repeatSpreadPercent = "repeatShotsDifferByPercent"
        }
    }

    public struct Rival: Codable, Sendable, Equatable {
        public var setting: Int
        public var behindBestPercent: Int

        enum CodingKeys: String, CodingKey {
            case setting = "afFineAdjustment"
            case behindBestPercent = "sharpnessBehindBestByPercent"
        }
    }

    public struct Previous: Codable, Sendable, Equatable {
        public var date: String
        public var daysSince: Int
        public var bestSetting: Int
        public var stepsApart: Int

        enum CodingKeys: String, CodingKey {
            case date, daysSince
            case bestSetting = "bestAFFineAdjustment"
            case stepsApart = "stepsFromThisRunsBest"
        }
    }

    public struct Earlier: Codable, Sendable, Equatable {
        public var date: String
        public var bestSetting: Int

        enum CodingKeys: String, CodingKey {
            case date
            case bestSetting = "bestAFFineAdjustment"
        }
    }

    public var camera: String
    public var date: String
    public var lens: String?
    public var focalLengthMm: Double?
    public var shotsPerSetting: Int
    public var focusedFromScratchBeforeEachShot: Bool
    public var settings: [Setting]
    public var bestSetting: Int?
    public var peakBetweenSettings: Double?
    public var runnerUpSetting: Int?
    public var bestAheadOfRunnerUpPercent: Int?
    /// The closest setting that isn't next to the best, when it's close.
    public var rivalNotNextToBest: Rival?
    public var bestAtEndOfTestedRange: Bool
    public var previousRun: Previous?
    public var earlierRuns: [Earlier]
    public var verdict: Verdict
    public var verdictReason: String

    enum CodingKeys: String, CodingKey {
        case camera, date, lens, focalLengthMm, shotsPerSetting, focusedFromScratchBeforeEachShot, settings,
             bestAheadOfRunnerUpPercent, bestAtEndOfTestedRange, earlierRuns, verdict, verdictReason
        case bestSetting = "bestAFFineAdjustment"
        case peakBetweenSettings = "sharpnessPeaksAtAFFineAdjustment"
        case runnerUpSetting = "runnerUpAFFineAdjustment"
        case rivalNotNextToBest = "closestSettingNotNextToBest"
        case previousRun = "previousRunSameBodyAndLens"
        case earlierRuns = "earlierRunsSameBodyAndLens"
    }
}

/// Builds the AF Fine-Tune report.
public enum FineTuneReport {
    public static let test = "AF Fine-Tune"
    /// Bumped when the prompt or the input changes.
    public static let version = 1

    public static let background = """
    About this test: AF Fine Adjustment, in the Pentax custom menu, shifts where autofocus puts the focus, \
    from -10 to +10, to correct a lens that focuses a little in front of or behind what it aims at. It can be \
    set for all lenses or saved for one lens. The series took photos of a target at each setting and measured \
    sharpness at one spot. Sharpness is given as a percentage of this run's sharpest setting, so it can't be \
    compared between runs; only the best setting can. Repeat shots at one setting differ because autofocus never \
    lands in exactly the same place; a wide spread makes the result less sure. When the sharpest setting is at \
    the end of the range tested, the best may lie beyond it. sharpnessPeaksAtAFFineAdjustment is where the \
    curve peaks between whole settings; the camera takes whole settings only. Earlier runs are only those with \
    the same body and lens.
    """

    /// The setting as the camera shows it: "+3", "0", "-2".
    public static func signed(_ value: Int) -> String { value > 0 ? "+\(value)" : "\(value)" }

    struct Measured {
        var value: Int
        var average: Double
        var shots: Int
        var spread: Int?
    }

    static func measured(_ run: FineTuneRun) -> [Measured] {
        run.settings.compactMap { setting -> Measured? in
            let scores = setting.scores.filter { $0.isFinite && $0 > 0 }
            guard !scores.isEmpty else { return nil }
            let average = scores.reduce(0, +) / Double(scores.count)
            let spread = scores.count > 1 ? percent(scores.max()! - scores.min()!, of: average) : nil
            return Measured(value: setting.value, average: average, shots: scores.count, spread: spread)
        }.sorted { $0.value < $1.value }
    }

    /// Earlier runs that may be compared with `run`: the same body and lens, newest first.
    public static func comparable(_ run: FineTuneRun, in runs: [FineTuneRun], context: ReportContext) -> [FineTuneRun] {
        let key = context.bodyKey(run.model, run.bodyID)
        return runs.filter {
            $0.fileStem != run.fileStem && $0.date < run.date
                && context.bodyKey($0.model, $0.bodyID) == key && $0.gear.sameLens(as: run.gear)
        }.sorted { $0.date > $1.date }
    }

    public static func makeInput(_ run: FineTuneRun, earlier: [FineTuneRun], context: ReportContext,
                                 earlierLimit: Int) -> FineTuneReportInput {
        let t = context.thresholds.fineTune
        let list = measured(run)
        let bestValue = run.best?.value
        let top = list.first { $0.value == bestValue }
        let topAverage = top?.average ?? 0
        let settings = list.map {
            FineTuneReportInput.Setting(setting: $0.value, percentOfBest: percent($0.average, of: topAverage) ?? 0,
                                        shots: $0.shots, repeatSpreadPercent: $0.spread)
        }
        let index = list.firstIndex { $0.value == bestValue }
        let others = list.filter { $0.value != bestValue }.sorted { $0.average > $1.average }
        let runnerUp = others.first
        let ahead = runnerUp.flatMap { percent(topAverage - $0.average, of: topAverage) }
        var rival: FineTuneReportInput.Rival?
        if let index {
            let neighbours = Set([index - 1, index + 1].filter { list.indices.contains($0) }.map { list[$0].value })
            if let r = others.first(where: { !neighbours.contains($0.value) }),
               let behind = percent(topAverage - r.average, of: topAverage) {
                rival = .init(setting: r.value, behindBestPercent: behind)
            }
        }
        let atEnd = list.count >= 3 && (index == 0 || index == list.count - 1)
        let previous = earlier.first.flatMap { before -> FineTuneReportInput.Previous? in
            guard let b = before.best?.value, let bestValue else { return nil }
            return .init(date: ReportPrompt.day(before.date), daysSince: ReportPrompt.days(from: before.date, to: run.date),
                         bestSetting: b, stepsApart: abs(b - bestValue))
        }
        let (verdict, reason) = judge(count: list.count, best: bestValue, atEnd: atEnd,
                                      spreads: [(bestValue, top?.spread), (runnerUp?.value, runnerUp?.spread)],
                                      rival: rival, runnerUp: runnerUp?.value, ahead: ahead, previous: previous,
                                      thresholds: t)
        return FineTuneReportInput(
            camera: context.cameraName(run.model, run.bodyID), date: ReportPrompt.day(run.date),
            lens: run.gear.lens, focalLengthMm: run.gear.focalLength.map(oneDecimal),
            shotsPerSetting: run.shotsPerValue, focusedFromScratchBeforeEachShot: run.defocusFirst,
            settings: settings, bestSetting: bestValue, peakBetweenSettings: run.best.map { oneDecimal($0.peak) },
            runnerUpSetting: runnerUp?.value, bestAheadOfRunnerUpPercent: ahead,
            rivalNotNextToBest: (rival.map { $0.behindBestPercent < t.clearMarginPercent * 2 } ?? false) ? rival : nil,
            bestAtEndOfTestedRange: atEnd, previousRun: previous,
            earlierRuns: earlier.dropFirst().prefix(max(0, earlierLimit)).compactMap { e in
                e.best.map { FineTuneReportInput.Earlier(date: ReportPrompt.day(e.date), bestSetting: $0.value) }
            },
            verdict: verdict, verdictReason: reason)
    }

    /// The verdict, from the thresholds alone.
    static func judge(count: Int, best: Int?, atEnd: Bool, spreads: [(Int?, Int?)],
                      rival: FineTuneReportInput.Rival?, runnerUp: Int? = nil, ahead: Int? = nil,
                      previous: FineTuneReportInput.Previous?,
                      thresholds t: FineTuneThresholds) -> (Verdict, String) {
        guard count >= 3, let best else {
            return (.inconclusive, "only \(count) settings were measured; finding the sharpest needs 3 or more")
        }
        if atEnd {
            return (.watch, "the sharpest setting, \(signed(best)), is at the end of the range tested, "
                    + "so the best may lie beyond it")
        }
        for (value, spread) in spreads {
            if let value, let spread, spread > t.repeatSpreadPercent {
                return (.watch, "repeat shots at \(signed(value)) differ by \(spread)%, so the series is too "
                        + "uneven to trust")
            }
        }
        if let rival, rival.behindBestPercent < t.clearMarginPercent {
            return (.watch, "\(signed(best)) and \(signed(rival.setting)) aren't next to each other but score within "
                    + "\(rival.behindBestPercent)%, so the series can't pick one")
        }
        if let previous, previous.stepsApart >= t.disagreeSteps {
            return (.watch, "the sharpest setting, \(signed(best)), is \(previous.stepsApart) steps from "
                    + "\(signed(previous.bestSetting)) in the run on \(previous.date)")
        }
        if best == 0 {
            return (.pass, "0 is the sharpest setting, so no adjustment is needed")
        }
        if let runnerUp, let ahead, ahead < t.clearMarginPercent {
            return (.act, "\(signed(best)) is the sharpest setting, \(ahead)% ahead of \(signed(runnerUp)) next to it, "
                    + "so set AF Fine Adjustment to \(signed(best))")
        }
        return (.act, "\(signed(best)) is clearly the sharpest setting, so set AF Fine Adjustment to \(signed(best))")
    }

    public static func build(_ run: FineTuneRun, all runs: [FineTuneRun], context: ReportContext) -> BuiltReport {
        let earlier = comparable(run, in: runs, context: context)
        let quick = makeInput(run, earlier: earlier, context: context, earlierLimit: ReportContext.quickEarlier)
        let careful = makeInput(run, earlier: earlier, context: context, earlierLimit: ReportContext.carefulEarlier)

        var rows = [FactRow("Camera", quick.camera)]
        rows.append(FactRow("Lens", lensText(run.gear)))
        rows.append(FactRow("Shots", "\(run.shotsPerValue) at each of \(quick.settings.count) settings"
                            + (run.defocusFirst ? ", focusing from scratch each time" : "")))
        if let best = quick.bestSetting {
            var text = signed(best)
            if let peak = quick.peakBetweenSettings, abs(peak - Double(best)) >= 0.1 {
                text += " (the curve peaks at \(String(format: "%+.1f", peak)))"
            }
            rows.append(FactRow("Sharpest setting", text))
        }
        if let r = quick.runnerUpSetting, let ahead = quick.bestAheadOfRunnerUpPercent {
            rows.append(FactRow("Runner-up", "\(signed(r)), \(ahead)% behind"))
        }
        let spreads = quick.settings.compactMap(\.repeatSpreadPercent)
        if let widest = spreads.max() { rows.append(FactRow("Repeat shots", "differ by up to \(widest)%")) }
        if let p = quick.previousRun { rows.append(FactRow("Last run", "\(signed(p.bestSetting)) on \(p.date)")) }

        var charts: [ReportChart] = []
        var series = [ReportChart.Series(name: "This run", points: quick.settings.map {
            ReportChart.Point(x: Double($0.setting), y: Double($0.percentOfBest), isCurrent: $0.setting == quick.bestSetting)
        })]
        if let before = earlier.first {
            let list = measured(before)
            if let top = list.map(\.average).max() {
                series.append(.init(name: "Run on \(ReportPrompt.day(before.date))", points: list.map {
                    ReportChart.Point(x: Double($0.value), y: Double(percent($0.average, of: top) ?? 0))
                }))
            }
        }
        charts.append(ReportChart(title: "Sharpness at each setting", xTitle: "AF Fine Adjustment",
                                  yTitle: "% of the sharpest", xIsDate: false, series: series))
        let history = ([run] + earlier.prefix(ReportContext.carefulEarlier)).reversed().compactMap { r -> ReportChart.Point? in
            r.best.map { ReportChart.Point(x: r.date.timeIntervalSince1970, y: Double($0.value), isCurrent: r.fileStem == run.fileStem) }
        }
        let trend = ReportChart(title: "Sharpest setting over time", xTitle: "Date", yTitle: "AF Fine Adjustment",
                                xIsDate: true, series: [.init(name: "Sharpest setting", points: history)],
                                note: "Runs with this body and lens only.")
        if trend.hasLine { charts.append(trend) }

        return BuiltReport(test: test, stem: run.fileStem, camera: quick.camera, date: run.date,
                           verdict: quick.verdict, verdictReason: quick.verdictReason, rows: rows, charts: charts,
                           background: background, quickFacts: ReportPrompt.json(quick),
                           carefulFacts: ReportPrompt.json(careful))
    }

    /// One line for the list of runs.
    public static func listLine(_ run: FineTuneRun) -> String {
        run.best.map { "sharpest at \(signed($0.value))" } ?? "no sharpness measured"
    }
}

/// The lens as shown: its name and focal length, or what's known.
func lensText(_ gear: RunGear) -> String {
    let focal = gear.focalLength.map { $0 == $0.rounded() ? "\(Int($0)) mm" : String(format: "%.1f mm", $0) }
    switch (gear.lens, focal) {
    case let (lens?, focal?) where !lens.contains("mm"): return "\(lens), at \(focal)"
    case let (lens?, _): return lens
    case let (nil, focal?): return "Unnamed lens at \(focal)"
    default: return "Not named in the photo"
    }
}
