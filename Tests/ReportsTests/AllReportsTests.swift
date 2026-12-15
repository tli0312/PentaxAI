import Foundation
import AIClient
import ImageKit
import ToolKit
@testable import Reports

// Made-up runs for the AF Fine-Tune, Lens Test, Star Focus and Camera Health
// reports. Body IDs and file names here are placeholders; the tests check
// that none of them reach a prompt.

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private let lens35 = "smc PENTAX-DA 35mm F2.4 AL"
private let bodyA = "body-a-placeholder"
private let bodyB = "body-b-placeholder"

private func day(_ offset: Double) -> Date { t0.addingTimeInterval(offset * 86400) }

private func gear(lens: String? = lens35, focal: Double? = 35, body: String? = bodyA) -> RunGear {
    RunGear(model: "PENTAX K-1", bodyID: body, lens: lens, focalLength: focal)
}

private func context(_ thresholds: ReportThresholds = .standard) -> ReportContext {
    var c = ReportContext.byModel
    c.thresholds = thresholds
    return c
}

private func prompt(_ report: BuiltReport, _ depth: ReportDepth = .quick) -> String {
    report.messages(depth: depth, schemaInWords: true).map(\.text).joined(separator: "\n")
}

// MARK: AF Fine-Tune

/// A series whose sharpness peaks at `peak`, two shots a setting, the
/// repeats `spread` apart (0.01 is 2%). Settings above the peak fall off a
/// little faster, so the runner-up is always the one just below it.
private func fineTune(peak: Int, values: ClosedRange<Int> = -4...4, at offset: Double = 0, spread: Double = 0.01,
                      gear g: RunGear = gear()) -> FineTuneRun {
    let settings = values.map { v -> FineTuneRun.Setting in
        let d = v - peak
        let base = 1000 - 40 * Double(d * d) - (d > 0 ? 15 : 0)
        return FineTuneRun.Setting(value: v, scores: [base * (1 + spread), base * (1 - spread)])
    }
    return FineTuneRun(fileStem: "ft-\(Int(offset))", date: day(offset), gear: g, settings: settings,
                       shotsPerValue: 2, defocusFirst: true)
}

final class FineTuneReportTests: XCTestCase {
    func testClearBestIsActedOn() {
        let run = fineTune(peak: 3)
        let report = FineTuneReport.build(run, all: [run], context: context())
        XCTAssertEqual(report.verdict, .act)
        XCTAssertTrue(report.verdictReason.contains("+3"), report.verdictReason)
        let input = FineTuneReport.makeInput(run, earlier: [], context: context(), earlierLimit: 3)
        XCTAssertEqual(input.bestSetting, 3)
        XCTAssertEqual(input.runnerUpSetting, 2)
        XCTAssertEqual(input.bestAheadOfRunnerUpPercent, 4)
        let best = input.settings.first(where: { $0.setting == 3 })
        XCTAssertEqual(best?.percentOfBest, 100)
        XCTAssertEqual(best?.repeatSpreadPercent, 2)
        XCTAssertTrue(report.verdictReason.contains("clearly"), report.verdictReason)
        XCTAssertNil(input.previousRun)
        XCTAssertEqual(fineTune(peak: 0).best?.value, 0)
        XCTAssertEqual(FineTuneReport.build(fineTune(peak: 0), all: [], context: context()).verdict, .pass)
    }

    func testBestAtTheEndOrNoisyRepeatsAreWatched() {
        let end = fineTune(peak: 6)
        let atEnd = FineTuneReport.build(end, all: [end], context: context())
        XCTAssertEqual(atEnd.verdict, .watch)
        XCTAssertTrue(atEnd.verdictReason.contains("end of the range"), atEnd.verdictReason)

        let noisy = fineTune(peak: 2, spread: 0.08)
        let report = FineTuneReport.build(noisy, all: [noisy], context: context())
        XCTAssertEqual(report.verdict, .watch)
        XCTAssertTrue(report.verdictReason.contains("repeat shots at +2 differ by 16%"), report.verdictReason)

        var strict = ReportThresholds.standard
        strict.fineTune.repeatSpreadPercent = 1
        XCTAssertEqual(FineTuneReport.build(fineTune(peak: 2), all: [], context: context(strict)).verdict, .watch)

        let short = fineTune(peak: 0, values: 0...1)
        XCTAssertEqual(FineTuneReport.build(short, all: [short], context: context()).verdict, .inconclusive)
    }

    func testComparesOnlyWithTheSameBodyAndLens() {
        let now = fineTune(peak: 3, at: 0)
        let sameLens = fineTune(peak: 0, at: -60)
        let otherLens = fineTune(peak: 3, at: -10, gear: gear(lens: "HD PENTAX-D FA 50mm F1.4 SDM AW", focal: 50))
        let otherBody = fineTune(peak: 3, at: -5, gear: gear(body: bodyB))
        let all = [now, sameLens, otherLens, otherBody]
        let report = FineTuneReport.build(now, all: all, context: context())
        let input = FineTuneReport.makeInput(now, earlier: FineTuneReport.comparable(now, in: all, context: context()),
                                             context: context(), earlierLimit: 3)
        XCTAssertEqual(input.previousRun?.bestSetting, 0)
        XCTAssertEqual(input.previousRun?.stepsApart, 3)
        XCTAssertEqual(input.previousRun?.daysSince, 60)
        XCTAssertEqual(report.verdict, .watch)
        XCTAssertTrue(report.verdictReason.contains(ReportPrompt.day(day(-60))), report.verdictReason)
    }

    func testPromptHoldsNoBodyIDOrRawScores() {
        let run = fineTune(peak: 3)
        let text = prompt(FineTuneReport.build(run, all: [run], context: context()))
        XCTAssertFalse(text.contains(bodyA))
        XCTAssertFalse(text.contains("bodyID"))
        XCTAssertFalse(text.contains(run.fileStem))
        XCTAssertFalse(text.contains("1010"), "raw sharpness scores aren't sent")
        XCTAssertTrue(text.contains("\"bestAFFineAdjustment\" : 3"))
        XCTAssertTrue(text.contains("\"sharpnessPercentOfBestSetting\" : 96"))
        XCTAssertTrue(text.contains("\"repeatShotsDifferByPercent\" : 2"))
    }

    func testChartsAndMoreHistoryInDepth() {
        let runs = [fineTune(peak: 3, at: 0)] + (1...8).map { fineTune(peak: 3, at: Double(-10 * $0)) }
        let report = FineTuneReport.build(runs[0], all: runs, context: context())
        XCTAssertEqual(report.charts.map(\.title), ["Sharpness at each setting", "Sharpest setting over time"])
        XCTAssertEqual(report.charts[1].series[0].points.count, 9)
        XCTAssertTrue(report.charts[1].series[0].points.last?.isCurrent ?? false)
        let quick = FineTuneReport.makeInput(runs[0], earlier: Array(runs.dropFirst()), context: context(), earlierLimit: 3)
        let careful = FineTuneReport.makeInput(runs[0], earlier: Array(runs.dropFirst()), context: context(), earlierLimit: 10)
        XCTAssertEqual(quick.earlierRuns.count, 3)
        XCTAssertEqual(careful.earlierRuns.count, 7)
        XCTAssertTrue(report.carefulFacts.count > report.quickFacts.count)
    }
}

// MARK: Lens Test

private func lensShot(_ aperture: String, f: Double, centre: Double = 2000, left: Double = 1600, right: Double = 1600,
                      paper: Double = 0.5, height: Int = 4000, pixelShift: Bool = false) -> LensTestRun.Shot {
    var zones = [LensTestRun.Zone(zone: .centre, mtf50: centre, brightness: 0.5)]
    for z in [LensZone.topLeftMiddle, .topRightMiddle, .bottomLeftMiddle, .bottomRightMiddle] {
        zones.append(.init(zone: z, mtf50: 1800, brightness: 0.45))
    }
    zones.append(.init(zone: .topLeft, mtf50: left, brightness: 0.35))
    zones.append(.init(zone: .bottomLeft, mtf50: left, brightness: 0.35))
    zones.append(.init(zone: .topRight, mtf50: right, brightness: 0.35))
    zones.append(.init(zone: .bottomRight, mtf50: right, brightness: 0.35))
    return LensTestRun.Shot(aperture: aperture, fNumber: f, pictureHeight: height, zones: zones, pixelShift: pixelShift,
                            paper: paper, failure: nil)
}

private func lensRun(_ shots: [LensTestRun.Shot], at offset: Double = 0, gear g: RunGear = gear()) -> LensTestRun {
    LensTestRun(fileStem: "lt-\(Int(offset))", date: day(offset), gear: g, shots: shots)
}

final class LensReportTests: XCTestCase {
    func testSameSideTrailingAtTwoAperturesIsActedOn() {
        let run = lensRun([lensShot("f/4", f: 4, left: 1100), lensShot("f/8", f: 8, left: 1100)])
        let report = LensReport.build(run, all: [run], context: context())
        XCTAssertEqual(report.verdict, .act)
        XCTAssertTrue(report.verdictReason.contains("left corners trail the right by 31% at f/4 and 31% at f/8"),
                      report.verdictReason)
        let input = LensReport.makeInput(run, earlier: [], context: context(), earlierLimit: 3)
        XCTAssertEqual(input.apertures[0].weakerSide, "left")
        XCTAssertEqual(input.apertures[0].sideGapPercent, 31)
        XCTAssertEqual(input.apertures[0].centre, 2000)
        XCTAssertEqual(input.apertures[0].corners, 1350)
        XCTAssertEqual(input.apertures[0].cornersDarkerByStops, 0.5)
    }

    func testOneApertureOrSmallGapsAreNotActedOn() {
        let one = lensRun([lensShot("f/4", f: 4, left: 1100), lensShot("f/8", f: 8, left: 1550)])
        XCTAssertEqual(LensReport.build(one, all: [], context: context()).verdict, .watch)
        let small = lensRun([lensShot("f/4", f: 4, left: 1550), lensShot("f/8", f: 8, right: 1560)])
        let report = LensReport.build(small, all: [], context: context())
        XCTAssertEqual(report.verdict, .pass)
        XCTAssertTrue(report.verdictReason.contains("within 3%"), report.verdictReason)
    }

    func testTooDarkIsInconclusive() {
        let run = lensRun([lensShot("f/4", f: 4, paper: 0.05), lensShot("f/8", f: 8, paper: 0.05)])
        let report = LensReport.build(run, all: [run], context: context())
        XCTAssertEqual(report.verdict, .inconclusive)
        XCTAssertTrue(report.verdictReason.contains("too dark"))
        XCTAssertTrue(prompt(report).contains("\"tooDarkToMeasure\" : true"))
        XCTAssertFalse(prompt(report).contains("centreMTF50_lpph\" : 2000"))
    }

    func testComparesOnlyAtTheSameApertureHeightAndPixelShift() {
        let now = lensRun([lensShot("f/5.6", f: 5.6, centre: 2000)], at: 0)
        let before = lensRun([lensShot("f/5.6", f: 5.6, centre: 2400)], at: -30)
        let report = LensReport.build(now, all: [now, before], context: context())
        XCTAssertEqual(report.verdict, .watch)
        XCTAssertTrue(report.verdictReason.contains("17% softer at f/5.6"), report.verdictReason)

        let otherHeight = lensRun([lensShot("f/5.6", f: 5.6, centre: 2400, height: 6000)], at: -30)
        let shifted = lensRun([lensShot("f/5.6", f: 5.6, centre: 2400, pixelShift: true)], at: -20)
        let otherLens = lensRun([lensShot("f/5.6", f: 5.6, centre: 2400)], at: -10, gear: gear(lens: nil, focal: 35))
        let fair = LensReport.build(now, all: [now, otherHeight, shifted, otherLens], context: context())
        XCTAssertEqual(fair.verdict, .pass)
        let input = LensReport.makeInput(now, earlier: LensReport.comparable(now, in: [now, otherHeight, shifted, otherLens],
                                                                             context: context()),
                                         context: context(), earlierLimit: 3)
        XCTAssertEqual(input.previousRun?.changes.count, 0)
        XCTAssertEqual(input.earlierRuns.count, 0)
    }
}

// MARK: Star Focus

/// A V-shaped sweep with its bottom at `bottom`, 10 steps apart.
private func sweep(bottom: Int = 10, at offset: Double = 0, stars: Int = 30,
                   change: [Int: Double] = [:]) -> StarFocusRun {
    let points = stride(from: -40, through: 40, by: 10).map { p in
        StarFocusRun.Point(position: p, hfr: change[p] ?? 2.0 + Double(abs(p - bottom)) * 0.05, stars: stars)
    }
    return StarFocusRun(fileStem: "sf-\(Int(offset))", date: day(offset), gear: gear(lens: nil, focal: 35),
                        exposure: "10 s", iso: 3200, stepSize: 10, plannedShots: 9, points: points)
}

final class StarFocusReportTests: XCTestCase {
    func testCleanCurvePasses() {
        let run = sweep()
        let report = StarFocusReport.build(run, all: [run], context: context())
        XCTAssertEqual(report.verdict, .pass)
        XCTAssertTrue(report.verdictReason.contains("position 10"), report.verdictReason)
        let input = StarFocusReport.makeInput(run, context: context())
        XCTAssertEqual(input.pointsBreakingVShape, 0)
        XCTAssertEqual(input.smallestStarSize, 2.0)
        XCTAssertFalse(input.bestAtEndOfSweep)
    }

    func testEdgeBrokenCurveAndFewStarsAreWatched() {
        XCTAssertEqual(StarFocusReport.build(sweep(bottom: 60), all: [], context: context()).verdict, .watch)
        let broken = sweep(change: [-20: 5.0, 30: 2.3])
        let report = StarFocusReport.build(broken, all: [], context: context())
        XCTAssertEqual(report.verdict, .watch)
        XCTAssertTrue(report.verdictReason.hasPrefix("2 points break the V shape"), report.verdictReason)
        XCTAssertEqual(StarFocusReport.build(sweep(stars: 3), all: [], context: context()).verdict, .watch)
        let empty = StarFocusRun(fileStem: "sf-x", date: t0, gear: gear(), exposure: nil, iso: nil, stepSize: 10,
                                 plannedShots: 9, points: [.init(position: 0, hfr: 2, stars: 10)])
        XCTAssertEqual(StarFocusReport.build(empty, all: [], context: context()).verdict, .inconclusive)
    }

    func testSweepsAreNeverComparedInThePrompt() {
        let runs = [sweep(at: 0), sweep(bottom: -10, at: -1), sweep(bottom: 0, at: -2)]
        let report = StarFocusReport.build(runs[0], all: runs, context: context())
        XCTAssertEqual(report.quickFacts, report.carefulFacts)
        XCTAssertFalse(report.carefulFacts.contains("earlier"))
        XCTAssertFalse(report.carefulFacts.contains("previous"))
        XCTAssertTrue(prompt(report, .careful).contains("\"focusPosition\" : -40"))
        XCTAssertEqual(report.charts.map(\.title), ["Star size at each focus position", "Smallest stars by sweep"])
    }
}

// MARK: Camera Health

private func entry(_ offset: Double, _ source: HealthEntry.Source = .photo, shutter: Int? = nil, body: String? = bodyA,
                   dust: Int? = nil, dark: Int? = nil, hot: Int? = nil, firmware: String? = nil,
                   battery: Int? = nil) -> HealthEntry {
    HealthEntry(id: "e\(offset)-\(body ?? "none")", date: day(offset), model: "PENTAX K-1", source: source,
                shutterCount: shutter, temperature: shutter == nil ? nil : 24, firmware: firmware,
                batteryPercent: battery, hotPixels: hot, dustSpots: dust, darkDustSpots: dark,
                detail: "IMGP1234.PEF", bodyID: body)
}

final class HealthReportTests: XCTestCase {
    private let log = [
        entry(-40, shutter: 10000), entry(-30, shutter: 10500),
        entry(-1, .cameraInfo, firmware: "1.40", battery: 80), entry(0, shutter: 12640),
        entry(-2, shutter: 500, body: bodyB),
    ]

    func testShutterCountSinceLastMonth() {
        let groups = HealthReport.groups(log, context: context())
        XCTAssertEqual(groups.count, 2)
        let report = HealthReport.build(groups[0], context: context())
        XCTAssertEqual(report.verdict, .pass)
        XCTAssertTrue(report.verdictReason.contains("went up 2140 since \(ReportPrompt.day(day(-30)))"), report.verdictReason)
        let input = HealthReport.makeInput(groups[0], context: context())
        XCTAssertEqual(input.shotsSinceFirstEntry, 2640)
        XCTAssertEqual(input.batteryChargePercent, 80)
        XCTAssertEqual(input.firmware, "1.40")
        XCTAssertEqual(input.entriesInLog, 4)
    }

    func testPromptHoldsNoNotesOrBodyID() {
        let group = HealthReport.groups(log, context: context())[0]
        let report = HealthReport.build(group, context: context())
        let text = prompt(report)
        XCTAssertFalse(text.contains("IMGP1234"))
        XCTAssertFalse(text.contains(bodyA))
        XCTAssertFalse(report.stem.contains(bodyA))
        XCTAssertTrue(text.contains("\"batteryChargePercent_notBatteryHealth\" : 80"))
        XCTAssertTrue(text.contains("\"shotsTakenSince\" : 2140"))
    }

    func testShutterCountGoingDownOrMoreDustIsWatched() {
        let down = HealthReport.groups(log + [entry(1, shutter: 12000)], context: context())[0]
        let report = HealthReport.build(down, context: context())
        XCTAssertEqual(report.verdict, .watch)
        XCTAssertTrue(report.verdictReason.contains("from 12640 to 12000"), report.verdictReason)

        let dusty = HealthReport.groups(log + [entry(-5, .dustCheck, dust: 4, dark: 0), entry(-2, .dustCheck, dust: 8, dark: 0)],
                                        context: context())[0]
        XCTAssertEqual(HealthReport.build(dusty, context: context()).verdict, .watch)
        let darker = HealthReport.groups(log + [entry(-5, .dustCheck, dust: 4, dark: 0), entry(-2, .dustCheck, dust: 5, dark: 1)],
                                         context: context())[0]
        XCTAssertEqual(HealthReport.build(darker, context: context()).verdict, .watch)
        var lenient = ReportThresholds.standard
        lenient.health.darkDustIncrease = 2
        XCTAssertEqual(HealthReport.build(darker, context: context(lenient)).verdict, .pass)
    }
}

// MARK: Prompts, depth and the fake server

final class ReportPromptTests: XCTestCase {
    func testHotPixelQuickPromptIsUnchangedAndDepthAddsMore() {
        let input = HotPixelReportInput.make(
            camera: "K-1", date: t0, exposure: "30 s", iso: 1600, temperature: 24, shutterCount: 100, width: 100,
            height: 100, sensitivity: "Medium", threshold: 40, pixels: [], truncated: false, previous: nil, earlier: [])
        // The prompt as version 3 built it, word for word, so saved summaries stay current.
        let system: String = "You explain Pentax camera test results to the camera's owner. Use only the numbers given; "
            + "don't work out new ones such as percentages or averages. Plain words, no jargon without a short gloss. "
            + "The verdict is already decided; explain it, don't change it."
        let schemaInWords = """
        Reply with one JSON object and nothing else, with exactly these keys:
        "headline" (string, one sentence), "explanation" (string, up to three sentences),
        "next_step" (string with one sentence, or null), "confidence" ("high", "medium" or "low"),
        "numbers_cited" (array of every number you used, copied from the input).
        """
        let user: String = "Test: Hot Pixel Check\n" + HotPixelPrompt.background + "\n\nResults (JSON):\n"
            + ReportPrompt.json(input) + "\n\nWrite a headline (one sentence), an explanation (up to three sentences) "
            + "and one suggested next step (or null if nothing needs doing), for the verdict \"\(input.verdict.rawValue)\"."
        let quick = HotPixelPrompt.messages(for: input, schemaInWords: true)
        XCTAssertEqual(HotPixelPrompt.version, 3)
        XCTAssertEqual(quick.map(\.text), [system, user + "\n\n" + schemaInWords])
        XCTAssertEqual(HotPixelPrompt.messages(for: input, schemaInWords: false).map(\.text), [system, user])
        let careful = HotPixelPrompt.messages(for: input, schemaInWords: true, depth: .careful)
        XCTAssertTrue(careful[1].text.contains("up to eight sentences"))
        XCTAssertTrue(careful[1].text.contains("\"explanation\" (string, up to eight sentences)"))
    }

    func testExplainInDepthAsksForMoreRoom() async {
        let run = fineTune(peak: 3)
        let report = FineTuneReport.build(run, all: [run], context: context())
        let reply = #"{"headline": "Set +3.", "explanation": "It leads by 4%.", "next_step": null, "confidence": "high", "numbers_cited": [3, 4]}"#
        let chat = ScriptedChat([.success(reply)])
        let outcome = await ReportWriter.write(messages: report.messages(depth: .careful, schemaInWords: false),
                                               fallbackMessages: report.messages(depth: .careful, schemaInWords: true),
                                               model: "test-careful", kind: "careful", client: chat, timeout: 5,
                                               depth: .careful)
        guard case .written(let saved) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(saved.kind, "careful")
        let sent = await chat.requests
        XCTAssertEqual(sent.first?.maxTokens, 4000)
        XCTAssertTrue(sent.first?.messages.last?.text.contains("up to eight sentences") ?? false)
    }

    func testOlderSavedReportThresholdsStillLoad() throws {
        let empty = try JSONDecoder().decode(ReportThresholds.self, from: Data("{}".utf8))
        XCTAssertEqual(empty, .standard)
        let partial = try JSONDecoder().decode(ReportThresholds.self, from: Data(#"{"lens": {"watchSideGapPercent": 12}}"#.utf8))
        XCTAssertEqual(partial.lens.watchSideGapPercent, 12)
        XCTAssertEqual(partial.lens.actSideGapPercent, 25)
        XCTAssertEqual(partial.health, HealthThresholds())
    }

    /// Every report, through the real client against a fake server: a reply
    /// with a number the report didn't give is turned down and asked again;
    /// a reply with only given numbers is used.
    func testEachReportCitesOnlyNumbersItWasGiven() async throws {
        let ft = fineTune(peak: 3)
        let lens = lensRun([lensShot("f/4", f: 4, left: 1100), lensShot("f/8", f: 8, left: 1100)])
        let star = sweep()
        let group = HealthReport.groups([entry(-30, shutter: 10500), entry(0, shutter: 12640)], context: context())[0]
        let cases: [(BuiltReport, String, Int)] = [
            (FineTuneReport.build(ft, all: [ft], context: context()), "Set AF Fine Adjustment to +3.", 3),
            (LensReport.build(lens, all: [lens], context: context()), "The left corners trail by 31%.", 31),
            (StarFocusReport.build(star, all: [star], context: context()), "Best focus is at position 10.", 10),
            (HealthReport.build(group, context: context()), "The shutter count went up 2140.", 2140),
        ]
        for (report, headline, number) in cases {
            FakeServer.reset()
            let good = #"{"headline": "\#(headline)", "explanation": "From the results.", "next_step": null, "confidence": "high", "numbers_cited": [\#(number)]}"#
            let madeUp = #"{"headline": "About 987654 of them.", "explanation": "", "next_step": null, "confidence": "low", "numbers_cited": [987654]}"#
            FakeServer.on("reports.test") { request, _ in
                if request.url?.path == "/v1/models" {
                    return (200, #"{"object": "list", "data": [{"id": "test-quick"}]}"#)
                }
                let chats = FakeServer.requests.filter { $0.request.url?.path == "/v1/chat/completions" }.count
                return (200, chatBody(chats == 1 ? madeUp : good))
            }
            let client = AIClient(primary: URL(string: "http://reports.test:8000/v1")!, backup: nil, apiKey: nil,
                                  session: FakeServer.session())
            let outcome = await ReportWriter.write(messages: report.messages(depth: .quick, schemaInWords: false),
                                                   fallbackMessages: report.messages(depth: .quick, schemaInWords: true),
                                                   model: "test-quick", kind: "quick", client: client, timeout: 5)
            guard case .written(let saved) = outcome else {
                XCTFail("\(report.test): \(outcome)")
                continue
            }
            XCTAssertEqual(saved.summary.headline, headline, report.test)
            let chats = FakeServer.requests.filter { $0.request.url?.path == "/v1/chat/completions" }
            XCTAssertEqual(chats.count, 2, report.test)
            let body = try JSONDecoder().decode(JSONValue.self, from: chats.last?.body ?? Data())
            XCTAssertEqual(body["response_format"]?["type"]?.stringValue, "json_schema", report.test)
            let user = body["messages"]?[1]?["content"]?.stringValue ?? ""
            XCTAssertTrue(user.hasPrefix("Test: \(report.test)\n"), report.test)
            XCTAssertFalse(user.contains(bodyA), report.test)
        }
    }
}
