import Foundation
import ImageKit
import ToolKit

/// What a Lens Test report tells the model, worked out in code from a saved
/// run and the last run of the same body and lens. Sharpness is compared
/// between runs only at the same aperture, picture height and Pixel Shift
/// setting, since MTF50 in lp/ph depends on all three.
public struct LensReportInput: Codable, Sendable, Equatable {
    public struct Aperture: Codable, Sendable, Equatable {
        public var aperture: String
        public var tooDark: Bool
        public var measured: Bool
        public var centre: Int?
        public var middle: Int?
        public var corners: Int?
        public var cornersPercentOfCentre: Int?
        /// "left", "right", "top" or "bottom": the side whose corners are softer.
        public var weakerSide: String?
        public var otherSide: String?
        public var sideGapPercent: Int?
        public var cornersDarkerByStops: Double?
        public var zonesWithoutCleanEdge: Int

        enum CodingKeys: String, CodingKey {
            case aperture, measured
            case tooDark = "tooDarkToMeasure"
            case centre = "centreMTF50_lpph"
            case middle = "middleZonesAverageMTF50_lpph"
            case corners = "cornersAverageMTF50_lpph"
            case cornersPercentOfCentre = "cornersSharpnessPercentOfCentre"
            case weakerSide = "softerCornersSide"
            case otherSide = "comparedWithSide"
            case sideGapPercent = "softerSideBehindByPercent"
            case cornersDarkerByStops = "cornersDarkerThanCentreByStops"
            case zonesWithoutCleanEdge = "zonesWithNoCleanEdge"
        }
    }

    public struct Change: Codable, Sendable, Equatable {
        public var aperture: String
        public var centreThen: Int
        public var centreNow: Int
        /// Negative when the centre is softer now.
        public var changePercent: Int

        enum CodingKeys: String, CodingKey {
            case aperture
            case centreThen = "centreMTF50_lpph_then"
            case centreNow = "centreMTF50_lpph_now"
            case changePercent = "centreChangePercent_negativeIsSofter"
        }
    }

    public struct Previous: Codable, Sendable, Equatable {
        public var date: String
        public var daysSince: Int
        public var changes: [Change]

        enum CodingKeys: String, CodingKey {
            case date, daysSince
            case changes = "sameApertureComparisons"
        }
    }

    public struct Earlier: Codable, Sendable, Equatable {
        public var date: String
        public var aperture: String
        public var centre: Int

        enum CodingKeys: String, CodingKey {
            case date, aperture
            case centre = "centreMTF50_lpph"
        }
    }

    public var camera: String
    public var date: String
    public var lens: String?
    public var focalLengthMm: Double?
    public var pictureHeightPx: Int
    public var pixelShift: Bool
    public var apertures: [Aperture]
    public var sharpestCentreAperture: String?
    public var previousRun: Previous?
    public var earlierRuns: [Earlier]
    public var verdict: Verdict
    public var verdictReason: String

    enum CodingKeys: String, CodingKey {
        case camera, date, lens, focalLengthMm, pictureHeightPx, pixelShift, apertures, verdict, verdictReason
        case sharpestCentreAperture = "sharpestCentreAtAperture"
        case previousRun = "previousRunSameBodyAndLens"
        case earlierRuns = "earlierRunsSameBodyLensAndSettings"
    }
}

/// Builds the Lens Test report.
public enum LensReport {
    public static let test = "Lens Test"
    public static let version = 1

    public static let background = """
    About this test: the Lens Test photographs a flat chart and measures sharpness in nine zones: the centre, \
    four middle zones and four corners. Sharpness is MTF50 in line pairs per picture height (lp/ph); higher is \
    sharper. It depends on the picture's height in pixels and on Pixel Shift, so runs are compared only with the \
    same lens at the same aperture, picture height and Pixel Shift setting. Corners softer than the centre are \
    normal, more so wide open. What matters is the two sides: when the corners on one side trail the other \
    side's at two or more apertures, the lens may be decentred (an element slightly off its axis). A chart that \
    isn't square to the camera does the same, so a retest with the camera squared up comes before blaming the \
    lens. Corners darker than the centre (vignetting) are normal wide open and lessen when stopped down. Shots \
    too dark to measure are left out. A zone with no clean edge has no sharpness reading.
    """

    struct Reading {
        var label: String
        var shot: LensTestRun.Shot
        var centre: Double?
        var middle: Double?
        var corners: Double?
        var side: (weaker: String, other: String, gap: Int)?
        var falloff: Double?
        var usable: Bool
    }

    static func label(_ shot: LensTestRun.Shot, index: Int) -> String {
        if let a = shot.aperture?.trimmingCharacters(in: .whitespaces), !a.isEmpty { return a }
        if let f = shot.fNumber { return f == f.rounded() ? "f/\(Int(f))" : String(format: "f/%.1f", f) }
        return "Shot \(index + 1)"
    }

    static func average(_ values: [Double?]) -> Double? {
        let v = values.compactMap { $0 }.filter { $0.isFinite && $0 > 0 }
        return v.isEmpty ? nil : v.reduce(0, +) / Double(v.count)
    }

    static func read(_ shot: LensTestRun.Shot, index: Int) -> Reading {
        var mtf: [LensZone: Double] = [:]
        var light: [LensZone: Double] = [:]
        for z in shot.zones {
            if let m = z.mtf50, m.isFinite, m > 0 { mtf[z.zone] = m }
            light[z.zone] = z.brightness
        }
        let centre = mtf[.centre]
        let middle = average([mtf[.topLeftMiddle], mtf[.topRightMiddle], mtf[.bottomLeftMiddle], mtf[.bottomRightMiddle]])
        let corners = average([mtf[.topLeft], mtf[.topRight], mtf[.bottomLeft], mtf[.bottomRight]])
        // Each side needs both its corners, so one missing edge can't tip it.
        func pair(_ a: LensZone, _ b: LensZone) -> Double? {
            guard let x = mtf[a], let y = mtf[b] else { return nil }
            return (x + y) / 2
        }
        var side: (String, String, Int)?
        for (one, two) in [(("left", pair(.topLeft, .bottomLeft)), ("right", pair(.topRight, .bottomRight))),
                           (("top", pair(.topLeft, .topRight)), ("bottom", pair(.bottomLeft, .bottomRight)))] {
            guard let a = one.1, let b = two.1 else { continue }
            let weaker = a < b ? one.0 : two.0
            let other = a < b ? two.0 : one.0
            guard let gap = percent(abs(a - b), of: max(a, b)) else { continue }
            if side == nil || gap > side!.2 { side = (weaker, other, gap) }
        }
        let cornerLight = average([light[.topLeft], light[.topRight], light[.bottomLeft], light[.bottomRight]])
        let falloff = light[.centre].flatMap { c in cornerLight.flatMap { LensZone.falloff(centre: c, value: $0) } }
        let usable = shot.failure == nil && !shot.isTooDark && centre != nil
        return Reading(label: label(shot, index: index), shot: shot, centre: centre, middle: middle, corners: corners,
                       side: side.map { (weaker: $0.0, other: $0.1, gap: $0.2) }, falloff: falloff, usable: usable)
    }

    static func readings(_ run: LensTestRun) -> [Reading] {
        run.shots.enumerated().map { read($0.element, index: $0.offset) }
    }

    /// The same aperture, measured the same way, in an earlier run.
    static func match(_ r: Reading, in earlier: [Reading]) -> Reading? {
        guard r.shot.aperture != nil || r.shot.fNumber != nil else { return nil }
        return earlier.last {
            $0.usable && $0.label == r.label && $0.shot.pictureHeight == r.shot.pictureHeight
                && $0.shot.pixelShift == r.shot.pixelShift
        }
    }

    public static func comparable(_ run: LensTestRun, in runs: [LensTestRun], context: ReportContext) -> [LensTestRun] {
        let key = context.bodyKey(run.model, run.bodyID)
        return runs.filter {
            $0.fileStem != run.fileStem && $0.date < run.date
                && context.bodyKey($0.model, $0.bodyID) == key && $0.gear.sameLens(as: run.gear)
        }.sorted { $0.date > $1.date }
    }

    public static func makeInput(_ run: LensTestRun, earlier: [LensTestRun], context: ReportContext,
                                 earlierLimit: Int) -> LensReportInput {
        let list = readings(run)
        let apertures = list.map { r in
            LensReportInput.Aperture(
                aperture: r.label, tooDark: r.shot.isTooDark, measured: r.usable,
                centre: r.usable ? r.centre.map { Int($0.rounded()) } : nil,
                middle: r.usable ? r.middle.map { Int($0.rounded()) } : nil,
                corners: r.usable ? r.corners.map { Int($0.rounded()) } : nil,
                cornersPercentOfCentre: r.usable ? r.corners.flatMap { c in r.centre.flatMap { percent(c, of: $0) } } : nil,
                weakerSide: r.usable ? r.side?.weaker : nil, otherSide: r.usable ? r.side?.other : nil,
                sideGapPercent: r.usable ? r.side?.gap : nil,
                cornersDarkerByStops: r.usable ? r.falloff.map { oneDecimal(max(0, -$0)) } : nil,
                zonesWithoutCleanEdge: r.shot.failure != nil ? 9 : max(0, 9 - r.shot.zones.filter { $0.mtf50 != nil }.count))
        }
        let usable = list.filter(\.usable)
        let sharpest = usable.max { ($0.centre ?? 0) < ($1.centre ?? 0) }?.label

        var previous: LensReportInput.Previous?
        if let before = earlier.first {
            let then = readings(before)
            let changes = usable.compactMap { r -> LensReportInput.Change? in
                guard let m = match(r, in: then), let now = r.centre, let old = m.centre,
                      let change = percent(now - old, of: old) else { return nil }
                return .init(aperture: r.label, centreThen: Int(old.rounded()), centreNow: Int(now.rounded()),
                             changePercent: change)
            }
            previous = .init(date: ReportPrompt.day(before.date),
                             daysSince: ReportPrompt.days(from: before.date, to: run.date), changes: changes)
        }
        var earlierRows: [LensReportInput.Earlier] = []
        for e in earlier.dropFirst().prefix(max(0, earlierLimit)) {
            let then = readings(e)
            for r in usable {
                if let m = match(r, in: then), let c = m.centre {
                    earlierRows.append(.init(date: ReportPrompt.day(e.date), aperture: r.label, centre: Int(c.rounded())))
                }
            }
        }
        let (verdict, reason) = judge(list, previous: previous, thresholds: context.thresholds.lens)
        let first = run.shots.first
        return LensReportInput(
            camera: context.cameraName(run.model, run.bodyID), date: ReportPrompt.day(run.date), lens: run.gear.lens,
            focalLengthMm: run.gear.focalLength.map(oneDecimal), pictureHeightPx: first?.pictureHeight ?? 0,
            pixelShift: first?.pixelShift ?? false, apertures: apertures, sharpestCentreAperture: sharpest,
            previousRun: previous, earlierRuns: earlierRows, verdict: verdict, verdictReason: reason)
    }

    /// The verdict, from the thresholds alone.
    static func judge(_ list: [Reading], previous: LensReportInput.Previous?,
                      thresholds t: LensThresholds) -> (Verdict, String) {
        let usable = list.filter(\.usable)
        guard !usable.isEmpty else {
            if !list.isEmpty && list.allSatisfy({ $0.shot.isTooDark }) {
                return (.inconclusive, "every shot was too dark to measure; light the chart more brightly")
            }
            return (.inconclusive, "no shot could be measured")
        }
        let sided = usable.compactMap { r in r.side.map { (label: r.label, side: $0) } }
        guard !sided.isEmpty else {
            return (.inconclusive, "no corners had clean edges, so the two sides can't be compared")
        }
        func joined(_ items: [(label: String, side: (weaker: String, other: String, gap: Int))]) -> String {
            let parts = items.map { "\($0.side.gap)% at \($0.label)" }
            return parts.count <= 1 ? parts.joined() : parts.dropLast().joined(separator: ", ") + " and " + parts.last!
        }
        // The same side trailing a lot at two or more apertures.
        let big = sided.filter { $0.side.gap >= t.actSideGapPercent }
        for side in ["left", "right", "top", "bottom"] {
            let same = big.filter { $0.side.weaker == side }
            if same.count >= 2 {
                return (.act, "the \(side) corners trail the \(same[0].side.other) by \(joined(same)), a sign the lens "
                        + "may be decentred")
            }
        }
        if let worst = sided.max(by: { $0.side.gap < $1.side.gap }), worst.side.gap >= t.watchSideGapPercent {
            let only = sided.count == 1 ? ", the only aperture measured on both sides" : ""
            return (.watch, "the \(worst.side.weaker) corners trail the \(worst.side.other) by \(worst.side.gap)% "
                    + "at \(worst.label)\(only)")
        }
        if let previous, let drop = previous.changes.min(by: { $0.changePercent < $1.changePercent }),
           -drop.changePercent >= t.dropWatchPercent {
            return (.watch, "the centre is \(-drop.changePercent)% softer at \(drop.aperture) than on \(previous.date)")
        }
        let widest = sided.map(\.side.gap).max() ?? 0
        return (.pass, "the corners match side to side within \(widest)% at every aperture measured")
    }

    public static func build(_ run: LensTestRun, all runs: [LensTestRun], context: ReportContext) -> BuiltReport {
        let earlier = comparable(run, in: runs, context: context)
        let quick = makeInput(run, earlier: earlier, context: context, earlierLimit: ReportContext.quickEarlier)
        let careful = makeInput(run, earlier: earlier, context: context, earlierLimit: ReportContext.carefulEarlier)
        let measured = quick.apertures.filter(\.measured)

        var rows = [FactRow("Camera", quick.camera), FactRow("Lens", lensText(run.gear))]
        rows.append(FactRow("Apertures", "\(measured.count) measured"
                            + (quick.apertures.count > measured.count ? " of \(quick.apertures.count)" : "")
                            + (quick.pixelShift ? ", Pixel Shift" : "")))
        for a in measured {
            var text = a.centre.map { "centre \($0)" } ?? "centre not measured"
            if let c = a.corners { text += ", corners \(c)" }
            if let w = a.weakerSide, let o = a.otherSide, let g = a.sideGapPercent { text += "; \(w) \(g)% behind \(o)" }
            if let s = a.cornersDarkerByStops, s >= 0.1 { text += "; corners \(String(format: "%.1f", s)) stops darker" }
            rows.append(FactRow(a.aperture, text))
        }
        if let p = quick.previousRun {
            let text = p.changes.isEmpty ? "on \(p.date), at other settings"
                : "on \(p.date): " + p.changes.map { "\($0.aperture) \($0.changePercent >= 0 ? "+" : "")\($0.changePercent)%" }
                    .joined(separator: ", ")
            rows.append(FactRow("Last run", text))
        }

        var charts: [ReportChart] = []
        let points = readings(run).filter(\.usable)
        let byF = points.allSatisfy { $0.shot.fNumber != nil }
        func x(_ r: Reading, _ i: Int) -> Double { byF ? r.shot.fNumber! : Double(i + 1) }
        let zones = ReportChart(
            title: "Centre and corners at each aperture", xTitle: byF ? "f-number" : "Shot", yTitle: "MTF50 (lp/ph)",
            xIsDate: false,
            series: [
                .init(name: "Centre", points: points.enumerated().compactMap { i, r in r.centre.map { ReportChart.Point(x: x(r, i), y: $0.rounded()) } }),
                .init(name: "Corners", points: points.enumerated().compactMap { i, r in r.corners.map { ReportChart.Point(x: x(r, i), y: $0.rounded()) } }),
            ])
        if zones.hasLine { charts.append(zones) }
        let history = Array(earlier.prefix(ReportContext.carefulEarlier).reversed())
        let trendSeries = points.map { r -> ReportChart.Series in
            var line = history.compactMap { e -> ReportChart.Point? in
                match(r, in: readings(e))?.centre.map { ReportChart.Point(x: e.date.timeIntervalSince1970, y: $0.rounded()) }
            }
            if let c = r.centre { line.append(ReportChart.Point(x: run.date.timeIntervalSince1970, y: c.rounded(), isCurrent: true)) }
            return .init(name: r.label, points: line)
        }
        let trend = ReportChart(title: "Centre sharpness over time", xTitle: "Date", yTitle: "MTF50 (lp/ph)",
                                xIsDate: true, series: trendSeries.filter { $0.points.count >= 2 },
                                note: "Same body and lens, at the same aperture, picture height and Pixel Shift setting.")
        if trend.hasLine { charts.append(trend) }

        return BuiltReport(test: test, stem: run.fileStem, camera: quick.camera, date: run.date,
                           verdict: quick.verdict, verdictReason: quick.verdictReason, rows: rows, charts: charts,
                           background: background, quickFacts: ReportPrompt.json(quick),
                           carefulFacts: ReportPrompt.json(careful))
    }

    public static func listLine(_ run: LensTestRun) -> String {
        let measured = readings(run).filter(\.usable).count
        return "\(measured) of \(run.shots.count) apertures measured"
    }
}
