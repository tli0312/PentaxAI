import Foundation
import AIClient
import ImageKit
@testable import Reports

private func pixels(_ count: Int, level: Int, offset: Int = 0) -> [HotPixel] {
    (0..<count).map { HotPixel(x: 10 + ($0 + offset) * 7 % 900, y: 20 + ($0 + offset) * 13 % 600, level: level) }
}

private func input(now: [HotPixel], before: [HotPixel]?, temperatures: (Int, Int) = (24, 25),
                   exposure: String = "30 s", levels: (Int, Int) = (40, 42),
                   thresholds: HotPixelThresholds = .standard) -> HotPixelReportInput {
    HotPixelReportInput.make(
        camera: "K-1", date: Date(timeIntervalSince1970: 1_800_000_000), exposure: exposure, iso: 1600,
        temperature: temperatures.0, shutterCount: 12345, width: 1000, height: 700, sensitivity: "Medium",
        threshold: levels.0, pixels: now, truncated: false,
        previous: before.map {
            (date: Date(timeIntervalSince1970: 1_800_000_000 - 30 * 86400), exposure: exposure, iso: 1600,
             temperature: temperatures.1, threshold: levels.1, pixels: $0)
        },
        earlier: [], thresholds: thresholds)
}

final class VerdictTests: XCTestCase {
    func testFewBrightPixelsPass() {
        let made = input(now: pixels(3, level: 220) + pixels(30, level: 60, offset: 50), before: nil)
        XCTAssertEqual(made.verdict, .pass)
        XCTAssertEqual(made.visible, 3)
        XCTAssertEqual(made.whereOnSensor.flatMap { $0 }.reduce(0, +), 33)
    }

    func testNewBrightPixelsAreWatchedThenActedOn() {
        let before = pixels(3, level: 220)
        XCTAssertEqual(input(now: before + pixels(2, level: 230, offset: 40), before: before).verdict, .watch)
        XCTAssertEqual(input(now: before + pixels(6, level: 230, offset: 40), before: before).verdict, .act)
    }

    func testUnfairComparisonDoesNotCountNewPixels() {
        let before = pixels(3, level: 220)
        let made = input(now: before + pixels(6, level: 230, offset: 40), before: before, temperatures: (40, 20))
        XCTAssertFalse(made.comparison?.fairComparison ?? true)
        XCTAssertEqual(made.verdict, .pass)
    }

    func testTotalThresholdsAreEditable() {
        let now = pixels(12, level: 220)
        XCTAssertEqual(input(now: now, before: nil).verdict, .watch)
        var strict = HotPixelThresholds.standard
        strict.actTotalBright = 10
        XCTAssertEqual(input(now: now, before: nil, thresholds: strict).verdict, .act)
    }

    func testPromptHoldsNoBodyIDOrFileName() {
        let made = input(now: pixels(3, level: 220), before: nil)
        let text = HotPixelPrompt.messages(for: made, schemaInWords: true).map(\.text).joined(separator: "\n")
        XCTAssertFalse(text.lowercased().contains("serial"))
        XCTAssertFalse(text.contains("bodyID"))
        XCTAssertFalse(text.contains(".PEF"))
        XCTAssertTrue(text.contains("\"verdict\" : \"pass\""))
    }

    func testPromptNamesWhichPixelsShowInPhotos() {
        let made = input(now: pixels(4, level: 220) + pixels(98, level: 150, offset: 20), before: nil)
        let text = HotPixelPrompt.messages(for: made, schemaInWords: false).map(\.text).joined(separator: "\n")
        XCTAssertTrue(text.contains("\"visibleInPhotos_level200plus\" : 4"))
        XCTAssertTrue(text.contains("\"mediumUsuallyHidden_level100to199\" : 98"))
        XCTAssertFalse(text.contains("veryBright"))
    }

    func testShortFrameIsTooShortToJudge() {
        let made = input(now: [], before: nil, exposure: "1/50 s")
        XCTAssertEqual(made.verdict, .inconclusive)
        XCTAssertTrue(made.verdictReason.contains("1/50 s"))
        XCTAssertEqual(input(now: [], before: nil, exposure: "1 s").verdict, .pass)
        var lenient = HotPixelThresholds.standard
        lenient.shortestExposure = 60
        XCTAssertEqual(input(now: [], before: nil, thresholds: lenient).verdict, .inconclusive)
    }

    func testDifferentCountingLevelsAreNotAFairComparison() {
        let before = pixels(3, level: 220)
        // Faint pixels between the two levels show only in the frame counted from the lower one.
        let now = before + pixels(50, level: 60, offset: 40)
        let made = input(now: now, before: before, levels: (40, 77))
        XCTAssertFalse(made.comparison?.fairComparison ?? true)
        XCTAssertTrue(made.comparison?.whyNotFair?.contains("40 and 77") ?? false)
        XCTAssertEqual(made.comparison?.comparedFromLevel, 77)
        XCTAssertEqual(made.comparison?.new, 0)
        XCTAssertEqual(made.comparison?.stillThere, 3)
        XCTAssertTrue(input(now: now, before: before, levels: (40, 50)).comparison?.fairComparison ?? false)
    }

    func testExposureTimesAreRead() {
        XCTAssertEqual(ExposureTime.seconds("30 s"), 30)
        XCTAssertEqual(ExposureTime.seconds("1/50 s"), 0.02)
        XCTAssertEqual(ExposureTime.seconds("2.5 s"), 2.5)
        XCTAssertEqual(ExposureTime.seconds("1/4"), 0.25)
        XCTAssertNil(ExposureTime.seconds("bulb"))
        XCTAssertNil(ExposureTime.seconds(nil))
        XCTAssertTrue(HotPixelThresholds.standard.longEnough(nil))
    }

    func testOlderSavedThresholdsStillLoad() throws {
        let old = #"{"watchNewBright": 2, "actNewBright": 5, "watchTotalBright": 10, "actTotalBright": 40, "comparableTemperature": 8}"#
        let loaded = try JSONDecoder().decode(HotPixelThresholds.self, from: Data(old.utf8))
        XCTAssertEqual(loaded.watchNewBright, 2)
        XCTAssertEqual(loaded.shortestExposure, 1)
        XCTAssertEqual(loaded.comparableLevel, 15)
    }
}

final class NumberCheckTests: XCTestCase {
    private func summary(_ text: String, cited: [Double] = []) -> ReportSummary {
        ReportSummary(headline: text, explanation: "", nextStep: nil, confidence: .high, numbersCited: cited)
    }

    func testGivenNumbersPass() {
        let given = "veryBright: 12, temperature 24.6, K-1, 2026-12-15, 1,500 in all"
        XCTAssertEqual(NumberCheck.unexpected(in: summary("12 very bright at 25 °C on the K-1, 1,500 in all", cited: [12, 24.6]),
                                              given: given), [])
    }

    func testNewNumbersAreCaught() {
        let given = "veryBright: 12, hotPixels: 340"
        XCTAssertEqual(NumberCheck.unexpected(in: summary("About 3.5% of 340 are very bright"), given: given), ["3.5"])
        XCTAssertEqual(NumberCheck.unexpected(in: summary("12 very bright", cited: [99]), given: given), ["99"])
    }

    func testNumbersAreFoundAsWritten() {
        XCTAssertEqual(NumberCheck.numbers(in: "K-1 at -5 °C, 2026-12-15"), ["1", "-5", "2026", "12", "15"])
    }
}

/// Replies in order from a list, for testing the writer without a server.
private actor ScriptedChat: ChatAnswering {
    private var replies: [Result<String, AIError>]
    private(set) var requests: [ChatRequest] = []

    init(_ replies: [Result<String, AIError>]) { self.replies = replies }

    func chat(_ request: ChatRequest, timeout: TimeInterval) async throws -> ChatReply {
        requests.append(request)
        guard !replies.isEmpty else { throw AIError.badReply("no more replies") }
        switch replies.removeFirst() {
        case .success(let text): return ChatReply(text: text, model: request.model, seconds: 0.1)
        case .failure(let error): throw error
        }
    }
}

private let good = #"{"headline": "3 very bright hot pixels, nothing new.", "explanation": "All fine.", "next_step": null, "confidence": "high", "numbers_cited": [3]}"#
private let madeUp = #"{"headline": "7 very bright hot pixels.", "explanation": "", "next_step": null, "confidence": "low", "numbers_cited": []}"#
private let prompt = [ChatMessage(.system, "Explain."), ChatMessage(.user, "veryBright: 3")]
private let promptInWords = [ChatMessage(.system, "Explain."), ChatMessage(.user, "veryBright: 3\nReply with JSON.")]

final class ReportWriterTests: XCTestCase {
    func testAGoodReplyIsUsed() async {
        let chat = ScriptedChat([.success("<think>hmm</think>" + good)])
        let outcome = await ReportWriter.write(messages: prompt, fallbackMessages: promptInWords, model: "test-quick",
                                               kind: "hot-pixels", client: chat, timeout: 5)
        guard case .written(let saved) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(saved.summary.numbersCited, [3])
        let sent = await chat.requests
        XCTAssertTrue(sent.first?.jsonSchema != nil)
    }

    func testMadeUpNumberGetsOneMoreTry() async {
        let chat = ScriptedChat([.success(madeUp), .success(good)])
        let outcome = await ReportWriter.write(messages: prompt, fallbackMessages: promptInWords, model: "test-quick",
                                               kind: "hot-pixels", client: chat, timeout: 5)
        guard case .written = outcome else { return XCTFail("\(outcome)") }
        let sent = await chat.requests
        XCTAssertEqual(sent.count, 2)
        XCTAssertTrue(sent[1].messages.last?.text.contains("7") ?? false)
    }

    func testTwoBadRepliesMeanNoSummary() async {
        let chat = ScriptedChat([.success(madeUp), .success("not JSON at all")])
        let outcome = await ReportWriter.write(messages: prompt, fallbackMessages: promptInWords, model: "test-quick",
                                               kind: "hot-pixels", client: chat, timeout: 5)
        guard case .unavailable(let why) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertTrue(why.hasPrefix("AI summary unavailable"))
    }

    func testServerWithoutSchemaSupportIsAskedInWords() async {
        let chat = ScriptedChat([.failure(.http(status: 400, message: "response_format not supported")), .success(good)])
        let outcome = await ReportWriter.write(messages: prompt, fallbackMessages: promptInWords, model: "test-quick",
                                               kind: "hot-pixels", client: chat, timeout: 5)
        guard case .written = outcome else { return XCTFail("\(outcome)") }
        let sent = await chat.requests
        XCTAssertEqual(sent.count, 2)
        XCTAssertTrue(sent[1].jsonSchema == nil)
        XCTAssertTrue(sent[1].messages.last?.text.contains("Reply with JSON") ?? false)
    }

    func testServerDownMeansNoSummary() async {
        let chat = ScriptedChat([.failure(.unreachable("nothing is listening"))])
        let outcome = await ReportWriter.write(messages: prompt, fallbackMessages: promptInWords, model: "test-quick",
                                               kind: "hot-pixels", client: chat, timeout: 5)
        guard case .unavailable = outcome else { return XCTFail("\(outcome)") }
    }

    func testNoModelChosen() async {
        let chat = ScriptedChat([])
        let outcome = await ReportWriter.write(messages: prompt, fallbackMessages: promptInWords, model: " ",
                                               kind: "hot-pixels", client: chat, timeout: 5)
        XCTAssertEqual(outcome, .unavailable("No model is chosen in Settings."))
    }
}
