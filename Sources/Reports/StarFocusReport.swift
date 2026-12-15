import Foundation
import ImageKit
import ToolKit

/// What a Star Focus report tells the model: one sweep only. Focus positions
/// count from wherever focus was when the sweep began, and star size depends
/// on the sky as much as on focus, so no number is compared between sweeps.
public struct StarFocusReportInput: Codable, Sendable, Equatable {
    public struct Point: Codable, Sendable, Equatable {
        public var position: Int
        public var starSize: Double
        public var stars: Int

        enum CodingKeys: String, CodingKey {
            case position = "focusPosition"
            case starSize = "starSizeHFR_px"
            case stars = "starsFound"
        }
    }

    public var camera: String
    public var date: String
    public var lens: String?
    public var focalLengthMm: Double?
    public var exposure: String?
    public var iso: Int?
    public var stepSize: Int
    public var shotsPlanned: Int
    public var points: [Point]
    public var bestPosition: Double?
    public var smallestStarSize: Double?
    public var bestAtEndOfSweep: Bool
    public var pointsBreakingVShape: Int
    public var fewestStars: Int?
    public var verdict: Verdict
    public var verdictReason: String

    enum CodingKeys: String, CodingKey {
        case camera, date, lens, focalLengthMm, exposure, iso, shotsPlanned, points, bestAtEndOfSweep, verdict,
             verdictReason
        case stepSize = "focusStepsBetweenShots"
        case bestPosition = "bestFocusPosition"
        case smallestStarSize = "smallestStarSizeHFR_px"
        case pointsBreakingVShape = "pointsBreakingTheVShape"
        case fewestStars = "fewestStarsInAShot"
    }
}

/// Builds the Star Focus report.
public enum StarFocusReport {
    public static let test = "Star Focus"
    public static let version = 1

    public static let background = """
    About this test: Star Focus Meter photographs stars at a series of focus positions and measures how big \
    they look: the half-flux radius (HFR) in pixels, where smaller is sharper. Against focus position the sizes \
    make a V or U shape whose bottom is best focus. Focus positions count focus steps from where focus was when \
    the sweep began, so they mean nothing outside this sweep and can't be compared with other nights. Star size \
    also depends on how steady the air is, the exposure and the lens, so it isn't compared between sweeps either. \
    When the smallest stars are at either end of the sweep, best focus may lie beyond it. Points that break the \
    V shape usually mean the air or thin cloud changed during the sweep. Focus can drift as the lens cools at \
    night, so it's worth checking again later in a long session.
    """

    struct Curve {
        var points: [StarFocusReportInput.Point]
        var averaged: [(position: Int, hfr: Double)]
        var outOfOrder: Int
    }

    static func curve(_ run: StarFocusRun, tolerancePercent: Int) -> Curve {
        let usable = run.points.filter { $0.hfr.isFinite && $0.hfr > 0 && $0.stars > 0 }
        var byPosition: [Int: [Double]] = [:]
        for p in usable { byPosition[p.position, default: []].append(p.hfr) }
        let averaged = byPosition.keys.sorted().map { (position: $0, hfr: byPosition[$0]!.reduce(0, +) / Double(byPosition[$0]!.count)) }
        var outOfOrder = 0
        if let low = averaged.indices.min(by: { averaged[$0].hfr < averaged[$1].hfr }) {
            let tolerance = Double(tolerancePercent) / 100
            for i in averaged.indices.dropFirst() {
                let before = averaged[i - 1].hfr, now = averaged[i].hfr
                // Shrinking up to the bottom, growing after it.
                if i <= low, now > before * (1 + tolerance) { outOfOrder += 1 }
                if i > low, now < before * (1 - tolerance) { outOfOrder += 1 }
            }
        }
        let points = usable.map { StarFocusReportInput.Point(position: $0.position, starSize: twoDecimals($0.hfr), stars: $0.stars) }
        return Curve(points: points, averaged: averaged, outOfOrder: outOfOrder)
    }

    /// A focus position as shown: whole when it is one.
    static func position(_ x: Double) -> String {
        let r = oneDecimal(x)
        return r == r.rounded() ? "\(Int(r))" : String(format: "%.1f", r)
    }

    public static func makeInput(_ run: StarFocusRun, context: ReportContext) -> StarFocusReportInput {
        let t = context.thresholds.star
        let c = curve(run, tolerancePercent: t.tolerancePercent)
        let best = FocusCurve.best(c.averaged)
        let fewest = c.points.map(\.stars).min()
        let (verdict, reason) = judge(positions: c.averaged.count, best: best, outOfOrder: c.outOfOrder,
                                      fewest: fewest, thresholds: t)
        return StarFocusReportInput(
            camera: context.cameraName(run.model, run.bodyID), date: ReportPrompt.day(run.date), lens: run.gear.lens,
            focalLengthMm: run.gear.focalLength.map(oneDecimal), exposure: run.exposure, iso: run.iso,
            stepSize: run.stepSize, shotsPlanned: run.plannedShots, points: c.points,
            bestPosition: best.map { oneDecimal($0.position) }, smallestStarSize: best.map { twoDecimals($0.hfr) },
            bestAtEndOfSweep: best?.atEdge ?? false, pointsBreakingVShape: c.outOfOrder, fewestStars: fewest,
            verdict: verdict, verdictReason: reason)
    }

    /// The verdict, from the thresholds alone.
    static func judge(positions: Int, best: FocusCurve.Best?, outOfOrder: Int, fewest: Int?,
                      thresholds t: StarThresholds) -> (Verdict, String) {
        guard positions >= 3, let best else {
            return (.inconclusive, "only \(positions) focus positions found stars; a sweep needs 3 or more")
        }
        if best.atEdge {
            return (.watch, "the smallest stars are at the end of the sweep, so best focus may lie beyond it")
        }
        if outOfOrder > t.maxOutOfOrder {
            return (.watch, "\(outOfOrder) points break the V shape, so the air or thin cloud may have changed "
                    + "during the sweep")
        }
        if let fewest, fewest < t.fewestStars {
            return (.watch, "one shot found only \(fewest) stars, too few for a steady star size")
        }
        return (.pass, "best focus is at position \(position(best.position)) in this sweep, and the curve is clean")
    }

    public static func build(_ run: StarFocusRun, all runs: [StarFocusRun], context: ReportContext) -> BuiltReport {
        let input = makeInput(run, context: context)
        var rows = [FactRow("Camera", input.camera), FactRow("Lens", lensText(run.gear))]
        let taken = [run.exposure, run.iso.map { "ISO \($0)" }].compactMap { $0 }.joined(separator: ", ")
        if !taken.isEmpty { rows.append(FactRow("Exposure", taken)) }
        rows.append(FactRow("Sweep", "\(input.points.count) of \(run.plannedShots) shots with stars, "
                            + "\(run.stepSize) focus steps apart"))
        if let b = input.bestPosition, let s = input.smallestStarSize {
            rows.append(FactRow("Best focus", "position \(position(b)), stars \(String(format: "%.2f", s)) px across (HFR)"))
        }
        rows.append(FactRow("Curve", input.pointsBreakingVShape == 0 ? "a clean V shape"
                            : "\(input.pointsBreakingVShape) points break the V shape"))
        if let f = input.fewestStars { rows.append(FactRow("Fewest stars in a shot", "\(f)")) }

        var charts: [ReportChart] = []
        let c = curve(run, tolerancePercent: context.thresholds.star.tolerancePercent)
        let lowest = c.averaged.min { $0.hfr < $1.hfr }?.position
        let sweep = ReportChart(title: "Star size at each focus position", xTitle: "Focus position",
                                yTitle: "Star size, HFR (px)", xIsDate: false,
                                series: [.init(name: "This sweep", points: c.averaged.map {
                                    ReportChart.Point(x: Double($0.position), y: twoDecimals($0.hfr),
                                                      isCurrent: $0.position == lowest)
                                })])
        if sweep.hasLine { charts.append(sweep) }
        let key = context.bodyKey(run.model, run.bodyID)
        let nights = runs.filter {
            $0.date <= run.date && context.bodyKey($0.model, $0.bodyID) == key && $0.gear.sameLens(as: run.gear)
        }.sorted { $0.date < $1.date }.suffix(ReportContext.carefulEarlier + 1)
        let trend = ReportChart(title: "Smallest stars by sweep", xTitle: "Date", yTitle: "Star size, HFR (px)",
                                xIsDate: true,
                                series: [.init(name: "Smallest stars", points: nights.compactMap { r in
                                    r.best.map { ReportChart.Point(x: r.date.timeIntervalSince1970, y: twoDecimals($0.hfr),
                                                                   isCurrent: r.fileStem == run.fileStem) }
                                })],
                                note: "Star size depends on the sky and the exposure as much as on focus, so this is a rough guide only.")
        if trend.hasLine { charts.append(trend) }

        let facts = ReportPrompt.json(input)
        return BuiltReport(test: test, stem: run.fileStem, camera: input.camera, date: run.date,
                           verdict: input.verdict, verdictReason: input.verdictReason, rows: rows, charts: charts,
                           background: background, quickFacts: facts, carefulFacts: facts)
    }

    public static func listLine(_ run: StarFocusRun) -> String {
        guard let best = run.best else { return "no stars measured" }
        return "best at position \(position(best.position))"
    }
}
