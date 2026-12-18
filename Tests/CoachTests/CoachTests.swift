import AIClient
import Coach
import Foundation
import ManualIndex

// MARK: Made-up frames and readings

/// An RGBA frame filled by `pixel(x, y)`.
private func frame(width: Int, height: Int, _ pixel: (Int, Int) -> (UInt8, UInt8, UInt8)) -> [UInt8] {
    var out = [UInt8](repeating: 255, count: width * height * 4)
    for y in 0..<height {
        for x in 0..<width {
            let (r, g, b) = pixel(x, y)
            let i = (y * width + x) * 4
            out[i] = r
            out[i + 1] = g
            out[i + 2] = b
        }
    }
    return out
}

private func readings(highlights: Double = 0, top: Double = 0, shadows: Double = 0, mean: Double = 120,
                      focus: Double = 0.05, cells: [Double]? = nil, tilt: Double? = nil, motion: Double? = 0,
                      starSize: Double? = nil) -> LiveReadings {
    LiveReadings(width: 720, height: 480, highlightsClipped: highlights, topThirdClipped: top, redClipped: highlights,
                 greenClipped: highlights, blueClipped: highlights, shadowsClipped: shadows, meanBrightness: mean,
                 darkEnd: 10, brightEnd: 250, focusCoverage: focus,
                 focusCells: cells ?? [0, 0, 0, 0, focus * 3, 0, 0, 0, 0],
                 tiltDegrees: tilt, motion: motion, starCount: starSize == nil ? nil : 40, starSize: starSize)
}

/// A K-1 in aperture priority: exposure compensation, ISO and white balance
/// change; aperture shows but is set on the camera's dial in this mode.
private func coachControls(whiteBalance: Bool = true) -> [CoachControl] {
    var out = [
        CoachControl(key: .exposureComp, code: 0x5010, current: 0,
                     options: [(-10, "-1.0"), (-7, "-0.7"), (-3, "-0.3"), (0, "±0.0"), (3, "+0.3"), (7, "+0.7")]
                        .map { CoachControl.Option(value: $0.0, label: $0.1) },
                     changeable: true),
        CoachControl(key: .aperture, code: 0x5007, current: 560,
                     options: [(400, "f/4"), (560, "f/5.6"), (800, "f/8")].map { CoachControl.Option(value: $0.0, label: $0.1) },
                     changeable: false),
        CoachControl(key: .shutter, code: 0xD00F, current: 1,
                     options: [(1, "1/250"), (2, "1/125"), (3, "2\"")].map { CoachControl.Option(value: $0.0, label: $0.1) },
                     changeable: true),
        CoachControl(key: .iso, code: 0xD01E, current: 100,
                     options: [(0, "ISO Auto"), (100, "ISO 100"), (800, "ISO 800")].map { CoachControl.Option(value: $0.0, label: $0.1) },
                     changeable: true),
    ]
    if whiteBalance, let wb = CoachControl.whiteBalance(current: 2, allowed: [2, 4, 6, 0x8010], writable: true) {
        out.append(wb)
    }
    return out
}

private func coachInput(_ r: LiveReadings = readings(highlights: 0.05, top: 0.15), mode: ShootingMode = .landscape,
                        frame: Data? = Data([0xFF, 0xD8, 0xFF, 0xD9])) -> CoachInput {
    CoachInput(body: "PENTAX K-1", mode: mode, readings: r,
               settings: [
                   CameraSetting(key: .exposureMode, value: "Av (aperture priority)", source: "status block", known: true),
                   CameraSetting(key: .whiteBalance, value: "Auto", source: "property 0x5005 = 2", known: true),
                   CameraSetting(key: .metering, value: "Camera code 0x0009", source: "property 0x500B = 9", known: false),
               ],
               controls: coachControls(), recentTips: ["Level the horizon, it drops to the right"],
               preferences: "I like dark shadows", frame: frame)
}

private let goodTip = #"{"tip": "Sky is clipping, try -0.7 EV", "reason": "Highlights clipped 5.0% of the frame", "priority": "exposure", "setting": "Exposure compensation", "value": "-0.7"}"#
private let madeUpTip = #"{"tip": "Try -1.7 EV", "reason": "Highlights at 47%", "priority": "exposure", "setting": "none", "value": ""}"#
private let fineTip = #"{"tip": "Exposure and focus look right", "reason": "Nothing clipped", "priority": "none", "setting": "none", "value": ""}"#

private func hasPicture(_ request: ChatRequest) -> Bool {
    request.messages.contains { m in m.parts.contains { if case .jpeg = $0 { return true } else { return false } } }
}

// MARK: Readings

final class LiveReadingsTests: XCTestCase {
    func testClippingAndBrightnessAreCounted() {
        // Top third white, middle grey, bottom third black.
        let rgba = frame(width: 30, height: 30) { _, y in
            y < 10 ? (255, 255, 255) : y < 20 ? (128, 128, 128) : (0, 0, 0)
        }
        let (r, _) = LiveAnalysis.analyse(rgba: rgba, width: 30, height: 30, previous: nil)
        XCTAssertEqual(Int((r.highlightsClipped * 1000).rounded()), 333)
        XCTAssertEqual(r.topThirdClipped, 1.0)
        XCTAssertEqual(Int((r.redClipped * 1000).rounded()), 333)
        XCTAssertEqual(Int((r.shadowsClipped * 1000).rounded()), 333)
        XCTAssertEqual(Int(r.meanBrightness.rounded()), 128)
        XCTAssertEqual(r.darkEnd, 0)
        XCTAssertEqual(r.brightEnd, 255)
        XCTAssertNil(r.motion)
    }

    func testOneClippedChannelCounts() {
        // A red sky: only the red channel reaches 255.
        let rgba = frame(width: 20, height: 20) { _, y in y < 10 ? (255, 90, 60) : (90, 90, 90) }
        let (r, _) = LiveAnalysis.analyse(rgba: rgba, width: 20, height: 20, previous: nil)
        XCTAssertEqual(r.redClipped, 0.5)
        XCTAssertEqual(r.greenClipped, 0)
        XCTAssertEqual(r.highlightsClipped, 0.5)
    }

    func testFocusPeakingFindsWhereTheSharpDetailIs() {
        // Flat grey with a fine checkerboard in the middle ninth.
        let rgba = frame(width: 60, height: 60) { x, y in
            guard (21..<39).contains(x), (21..<39).contains(y) else { return (100, 100, 100) }
            return (x / 2 + y / 2) % 2 == 0 ? (20, 20, 20) : (230, 230, 230)
        }
        let (r, _) = LiveAnalysis.analyse(rgba: rgba, width: 60, height: 60, previous: nil)
        XCTAssertTrue(r.focusCoverage > 0.05, "\(r.focusCoverage)")
        XCTAssertEqual(r.focusPlace, "centre")
        XCTAssertTrue(r.focusCells[4] > 0.5, "\(r.focusCells)")
        XCTAssertEqual(r.focusCells[0], 0)
        XCTAssertEqual(r.brightnessShape, "spread")
    }

    func testMotionComparesWithTheFrameBefore() {
        let a = frame(width: 64, height: 48) { _, _ in (100, 100, 100) }
        let b = frame(width: 64, height: 48) { _, _ in (140, 140, 140) }
        let (_, first) = LiveAnalysis.analyse(rgba: a, width: 64, height: 48, previous: nil)
        let (same, _) = LiveAnalysis.analyse(rgba: a, width: 64, height: 48, previous: first)
        XCTAssertEqual(same.motion, 0)
        let (moved, _) = LiveAnalysis.analyse(rgba: b, width: 64, height: 48, previous: first)
        XCTAssertEqual(Int(((moved.motion ?? 0) * 255).rounded()), 40)
    }

    func testATinyFrameGivesEmptyReadings() {
        let (r, signature) = LiveAnalysis.analyse(rgba: [0, 0, 0, 255], width: 1, height: 1, previous: nil)
        XCTAssertEqual(r.focusCells.count, 9)
        XCTAssertEqual(signature.blocks.count, 0)
    }
}

// MARK: Warnings and text

final class CoachWarningTests: XCTestCase {
    private func kinds(_ r: LiveReadings, _ mode: ShootingMode) -> [CoachWarning.Kind] {
        CoachWarnings.make(r, mode: mode).map(\.kind)
    }

    func testWarningsFollowTheShootingMode() {
        let r = readings(highlights: 0.05, top: 0.12, shadows: 0.3, focus: 0.001, tilt: 2.0, motion: 0)
        XCTAssertEqual(kinds(r, .general), [.highlights, .shadows, .tilt, .focus])
        // Astro: a black sky and clipped stars are normal, and stars aren't edges.
        XCTAssertEqual(kinds(r, .astro), [.tilt])
        // Portrait and macro have no horizon to watch.
        XCTAssertEqual(kinds(r, .portrait), [.highlights, .shadows, .focus])
        XCTAssertEqual(kinds(r, .macro), [.highlights, .shadows, .focus])
        XCTAssertEqual(kinds(readings(motion: 0.1), .general), [.motion])
        XCTAssertEqual(kinds(readings(tilt: 0.6), .landscape), [])
        let top = CoachWarnings.make(r, mode: .landscape).first?.text ?? ""
        XCTAssertTrue(top.contains("5.0%") && top.contains("top third"), top)
    }

    func testTextIsWrittenTheSameWayOnScreenAndInThePrompt() {
        XCTAssertEqual(CoachText.percent(0.042), "4.2%")
        XCTAssertEqual(CoachText.percent(0.0003), "0.03%")
        XCTAssertEqual(CoachText.percent(0), "0.0%")
        XCTAssertEqual(CoachText.tilt(1.83), "1.8° (right side low)")
        XCTAssertEqual(CoachText.tilt(-2), "2.0° (left side low)")
        XCTAssertEqual(CoachText.tilt(0.01), "0.0° (level)")
        let lines = CoachText.lines(readings(tilt: nil, starSize: 1.84), mode: .astro)
        XCTAssertTrue(lines.contains("Horizon: none found"), "\(lines)")
        XCTAssertTrue(lines.contains { $0.hasPrefix("Stars found: 40, typical size 1.8 px") }, "\(lines)")
        XCTAssertFalse(CoachText.lines(readings(tilt: 3), mode: .portrait).contains { $0.hasPrefix("Horizon") })
    }

    func testFocusMovesAreSaidInPlainWords() {
        XCTAssertEqual(CoachText.focusMove(steps: -2), "Focus moved nearer 2 steps")
        XCTAssertEqual(CoachText.focusMove(steps: 1), "Focus moved farther 1 step")
        XCTAssertEqual(CoachText.focusMove(steps: 5), "Focus moved farther 5 steps")
        XCTAssertEqual(CoachText.focusMove(steps: 0), "Focus didn't move")
    }
}

// MARK: Changes

final class CoachChangeTests: XCTestCase {
    private func resolve(_ setting: String, _ value: String, whiteBalance: Bool = true) -> Result<CoachChange, CoachChangeProblem> {
        CoachChanges.resolve(setting: setting, value: value, controls: coachControls(whiteBalance: whiteBalance))
    }

    func testChangesAreFoundOnTheCamerasOwnList() throws {
        let ev = try resolve("Exposure compensation", "−0.7 EV").get()
        XCTAssertEqual(ev.option.value, -7)
        XCTAssertEqual(ev.code, 0x5010)
        XCTAssertEqual(ev.from, "±0.0")
        XCTAssertEqual(ev.title, "Exposure compensation −0.7 EV")
        XCTAssertEqual(try resolve("EV", "+0.3").get().option.value, 3)
        let aperture = try resolve("Aperture", "F8").get()
        XCTAssertEqual(aperture.option.value, 800)
        XCTAssertFalse(aperture.changeable)
        XCTAssertEqual(try resolve("Shutter speed", "1/125 s").get().option.value, 2)
        XCTAssertEqual(try resolve("Shutter speed", "2 seconds").get().option.value, 3)
        XCTAssertEqual(try resolve("ISO", "800").get().option.value, 800)
        XCTAssertEqual(try resolve("ISO", "Auto ISO").get().option.value, 0)
        let wb = try resolve("White balance", "Sunny daylight").get()
        XCTAssertEqual(wb.option.label, "Daylight")
        XCTAssertEqual(wb.code, 0x5005)
        XCTAssertEqual(wb.title, "White balance Daylight")
    }

    func testAChangeTheCameraDoesNotListIsRefused() {
        XCTAssertEqual(resolve("Exposure compensation", "-1.3"),
                       .failure(.notOnList(setting: "Exposure compensation", value: "-1.3")))
        XCTAssertEqual(resolve("Exposure compensation", "0"), .failure(.sameAsNow(setting: "Exposure compensation")))
        XCTAssertEqual(resolve("ISO", "6400"), .failure(.notOnList(setting: "ISO", value: "6400")))
        // Fluorescent isn't among this camera's listed values; Pentax's own
        // values (0x8010 here) have no names, so they're never offered.
        XCTAssertEqual(resolve("White balance", "Fluorescent"), .failure(.notOnList(setting: "White balance", value: "Fluorescent")))
        XCTAssertEqual(resolve("White balance", "Auto", whiteBalance: false), .failure(.notListed(setting: "White balance")))
        XCTAssertEqual(resolve("Focus", "AF"), .failure(.unknownSetting("Focus")))
        XCTAssertEqual(CoachControl.whiteBalance(current: 0x8010, allowed: [0x8010, 0x8011], writable: true), nil)
    }

    func testApplyChecksTheCameraAsItIsNow() throws {
        let change = try CoachChanges.resolve(setting: "Shutter speed", value: "1/125", controls: coachControls()).get()
        XCTAssertNil(CoachChanges.problem(applying: change, controls: coachControls()))
        // The dial was turned since the tip: the camera already has the value.
        var turned = coachControls()
        turned[2].current = 2
        XCTAssertEqual(CoachChanges.problem(applying: change, controls: turned), .sameAsNow(setting: "Shutter speed"))
        // The mode changed and shutter speed is now the camera's to set.
        var locked = coachControls()
        locked[2].changeable = false
        XCTAssertEqual(CoachChanges.problem(applying: change, controls: locked), .notChangeable(setting: "Shutter speed"))
        // The camera's list changed and no longer has the value.
        var shorter = coachControls()
        shorter[2].options.removeAll { $0.value == 2 }
        XCTAssertEqual(CoachChanges.problem(applying: change, controls: shorter), .notOnList(setting: "Shutter speed", value: "1/125"))
        XCTAssertEqual(CoachChanges.problem(applying: change, controls: []), .notListed(setting: "Shutter speed"))
        XCTAssertEqual(CoachChangeProblem.sameAsNow(setting: "ISO").description, "ISO is already set that way")
    }
}

// MARK: Prompt and tips

final class CoachTipTests: XCTestCase {
    func testThePromptCarriesReadingsAndRangesButNoCodes() {
        let input = coachInput()
        let text = CoachPrompt.userText(input, inWords: false)
        XCTAssertTrue(text.contains("Camera: PENTAX K-1"))
        XCTAssertTrue(text.contains("Shooting: a landscape"))
        XCTAssertTrue(text.contains("- Highlights clipped: 5.0% of the frame (top third 15.0%"), text)
        XCTAssertTrue(text.contains("- Exposure compensation can be set to: -1.0 to +0.7 (changeable)"), text)
        XCTAssertTrue(text.contains("- Aperture can be set to: f/4 to f/8 (not changeable"), text)
        XCTAssertTrue(text.contains("- White balance can be set to: Auto, Daylight, Tungsten (changeable)"), text)
        XCTAssertTrue(text.contains("- White balance: Auto"))
        XCTAssertTrue(text.contains("The photographer's own notes: I like dark shadows"))
        XCTAssertTrue(text.contains("- Level the horizon, it drops to the right"))
        // The camera's own codes and settings with no known meaning stay out.
        XCTAssertFalse(text.contains("0x"), text)
        XCTAssertFalse(text.contains("Metering"), text)
        XCTAssertFalse(text.contains("Reply with one JSON object"))
        XCTAssertTrue(CoachPrompt.userText(input, inWords: true).contains("Reply with one JSON object"))
        XCTAssertTrue(hasPicture(ChatRequest(model: "m", messages: CoachPrompt.messages(input, picture: true, inWords: false))))
        XCTAssertFalse(hasPicture(ChatRequest(model: "m", messages: CoachPrompt.messages(input, picture: false, inWords: false))))
    }

    func testThePromptLeadsWithTheProblemsTheAppFound() {
        let clipped = CoachPrompt.userText(coachInput(), inWords: false)
        XCTAssertTrue(clipped.contains("Problems the app found:\n- Highlights clipping: 5.0% of the frame, most of it in the top third"), clipped)
        XCTAssertTrue(clipped.contains("Your last tips on this view, newest first"))
        let fine = CoachPrompt.userText(coachInput(readings(highlights: 0, top: 0)), inWords: false)
        XCTAssertTrue(fine.contains("Problems the app found:\n- None: exposure, focus and level are within the limits."), fine)
        XCTAssertTrue(CoachPrompt.system.contains("never reverse a setting you just suggested"))
    }

    func testRepliesAreReadWithWordsAroundThem() throws {
        let reply = try CoachReply.decode("Here you go:\n```json\n" + goodTip + "\n```")
        XCTAssertEqual(reply.setting, "Exposure compensation")
        XCTAssertFalse(reply.noChange)
        XCTAssertTrue(try CoachReply.decode(fineTip).noChange)
        XCTAssertThrowsError(try CoachReply.decode("Sky is clipping."))
        XCTAssertThrowsError(try CoachReply.decode(#"{"tip": "", "reason": "x"}"#))
    }

    func testAGoodTipComesWithItsChange() async {
        let chat = ScriptedChat([.success(goodTip)])
        let outcome = await CoachTipper.ask(coachInput(), model: "test-fast", client: chat, timeout: 5)
        guard case .tip(let tip) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(tip.priority, .exposure)
        XCTAssertEqual(tip.change?.option.value, -7)
        XCTAssertNil(tip.changeNote)
        XCTAssertTrue(tip.sawPicture)
        let sent = await chat.requests
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent.first?.maxTokens, CoachPrompt.maxTokens)
        XCTAssertTrue(sent.first?.jsonSchema != nil)
        XCTAssertTrue(sent.first.map(hasPicture) ?? false)
    }

    func testANumberFromNowhereGetsOneMoreTry() async {
        let chat = ScriptedChat([.success(madeUpTip), .success(goodTip)])
        let outcome = await CoachTipper.ask(coachInput(), model: "test-fast", client: chat, timeout: 5)
        guard case .tip(let tip) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(tip.tip, "Sky is clipping, try -0.7 EV")
        let sent = await chat.requests
        XCTAssertEqual(sent.count, 2)
        let retry = sent.last?.messages.last?.text ?? ""
        XCTAssertTrue(retry.contains("1.7") && retry.contains("47"), retry)
    }

    func testTwoBadRepliesMeanNoTip() async {
        let chat = ScriptedChat([.success(madeUpTip), .success("Not JSON")])
        let outcome = await CoachTipper.ask(coachInput(), model: "test-fast", client: chat, timeout: 5)
        guard case .unavailable(let why) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertTrue(why.hasPrefix("No usable tip"), why)
    }

    func testAChangeOffTheListIsLeftOffAndTheTipKept() async {
        let reply = #"{"tip": "Raise ISO to 6400 for a faster shutter", "reason": "The view is moving", "priority": "stability", "setting": "ISO", "value": "6400"}"#
        let chat = ScriptedChat([.success(reply)])
        let outcome = await CoachTipper.ask(coachInput(readings(motion: 0.1)), model: "test-fast", client: chat, timeout: 5)
        guard case .tip(let tip) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertNil(tip.change)
        XCTAssertTrue(tip.changeNote?.contains("isn't on the camera's list") ?? false, tip.changeNote ?? "")
        XCTAssertEqual(tip.priority, .stability)
    }

    func testServerRefusalsDropThePictureThenTheSchema() async {
        let chat = ScriptedChat([.failure(.http(status: 400, message: "no images")),
                                 .failure(.http(status: 422, message: "no schema")),
                                 .success(fineTip)])
        let outcome = await CoachTipper.ask(coachInput(), model: "test-fast", client: chat, timeout: 5)
        guard case .tip(let tip) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(tip.priority, .fine)
        XCTAssertFalse(tip.sawPicture)
        let sent = await chat.requests
        XCTAssertEqual(sent.count, 3)
        XCTAssertTrue(hasPicture(sent[0]) && sent[0].jsonSchema != nil)
        XCTAssertTrue(!hasPicture(sent[1]) && sent[1].jsonSchema != nil)
        XCTAssertTrue(sent[2].jsonSchema == nil)
        XCTAssertTrue(sent[2].messages.last?.text.contains("Reply with one JSON object") ?? false)
    }

    func testNoQuickModelOrNoServerMeansNoTip() async {
        let chat = ScriptedChat([.success(goodTip)])
        guard case .unavailable = await CoachTipper.ask(coachInput(), model: " ", client: chat, timeout: 5) else {
            return XCTFail("a tip with no model")
        }
        let down = ScriptedChat([.failure(.http(status: 500, message: "down"))])
        guard case .unavailable = await CoachTipper.ask(coachInput(), model: "test-fast", client: down, timeout: 5) else {
            return XCTFail("a tip from a server that's down")
        }
    }

    func testNumbersCanBeRoundedButNotMadeUp() {
        let given = CoachNumbers.find(in: "Highlights clipped: 4.2% of the frame, average 118 of 255")
        XCTAssertEqual(given, ["4.2", "118", "255"])
        XCTAssertEqual(CoachNumbers.unknown(in: "About 4% clipped, average 118", given: given), [])
        XCTAssertEqual(CoachNumbers.unknown(in: "Open up 2 stops", given: given), [])
        XCTAssertEqual(CoachNumbers.unknown(in: "9% clipped at 1/500", given: given), ["9", "500"])
    }
}

// MARK: When to ask, and the saved sessions

final class CoachSchedulerTests: XCTestCase {
    func testAutoTipsWaitForASteadyViewAndAChange() {
        var s = CoachScheduler()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let r = readings(highlights: 0.05)
        s.observe(r, at: t0)
        XCTAssertFalse(s.shouldAsk(r, settings: "a", mode: .general, at: t0.addingTimeInterval(1)))
        XCTAssertTrue(s.shouldAsk(r, settings: "a", mode: .general, at: t0.addingTimeInterval(2.1)))
        s.asked(r, settings: "a", mode: .general, at: t0.addingTimeInterval(2.1))
        // Nothing changed: no new tip, however long it stays still.
        XCTAssertFalse(s.shouldAsk(r, settings: "a", mode: .general, at: t0.addingTimeInterval(60)))
        let brighter = readings(highlights: 0.05, mean: 140)
        XCTAssertFalse(s.shouldAsk(brighter, settings: "a", mode: .general, at: t0.addingTimeInterval(4)), "within 5 seconds")
        XCTAssertTrue(s.shouldAsk(brighter, settings: "a", mode: .general, at: t0.addingTimeInterval(8)))
        XCTAssertTrue(s.shouldAsk(r, settings: "b", mode: .general, at: t0.addingTimeInterval(8)), "a setting changed")
        XCTAssertTrue(s.shouldAsk(r, settings: "a", mode: .astro, at: t0.addingTimeInterval(8)), "the mode changed")
        // Moving: wait for it to be steady again.
        let moving = readings(highlights: 0.05, mean: 140, motion: 0.1)
        s.observe(moving, at: t0.addingTimeInterval(9))
        XCTAssertFalse(s.isSteady(moving))
        XCTAssertFalse(s.shouldAsk(brighter, settings: "a", mode: .general, at: t0.addingTimeInterval(10)))
        s.observe(brighter, at: t0.addingTimeInterval(10))
        XCTAssertTrue(s.shouldAsk(brighter, settings: "a", mode: .general, at: t0.addingTimeInterval(12.1)))
    }

    func testWhatCountsAsAChange() {
        let base = readings(highlights: 0.002, focus: 0.05, tilt: 0.5, starSize: 1.5)
        XCTAssertFalse(CoachScheduler.changed(base, readings(highlights: 0.0025, mean: 125, focus: 0.052, tilt: 1.0, starSize: 1.6)))
        XCTAssertTrue(CoachScheduler.changed(base, readings(highlights: 0.02, focus: 0.05, tilt: 0.5, starSize: 1.5)))
        XCTAssertTrue(CoachScheduler.changed(base, readings(highlights: 0.002, focus: 0.05, tilt: 2.0, starSize: 1.5)))
        XCTAssertTrue(CoachScheduler.changed(base, readings(highlights: 0.002, focus: 0.05, tilt: nil, starSize: 1.5)))
        XCTAssertTrue(CoachScheduler.changed(base, readings(highlights: 0.002, focus: 0.05, tilt: 0.5, starSize: 2.0)))
        XCTAssertTrue(CoachScheduler.changed(base, readings(highlights: 0.002, focus: 0.05,
                                                            cells: [0.2, 0, 0, 0, 0, 0, 0, 0, 0], tilt: 0.5, starSize: 1.5)))
    }

    func testSessionsAreSavedWithTheirRatings() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CoachTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = CoachHistoryStore(folder: folder)
        let started = Date(timeIntervalSince1970: 1_800_000_000)
        func tip(_ text: String, _ seconds: Double) -> CoachTip {
            CoachTip(at: started.addingTimeInterval(seconds), mode: .landscape, tip: text, reason: "r", priority: .exposure,
                     change: nil, changeNote: nil, model: "test-fast", seconds: 0.5, sawPicture: true)
        }
        var session = CoachSession(started: started, body: "PENTAX K-1")
        XCTAssertNil(session.ratingSummary)
        session.entries.append(.init(tip: tip("One", 10), readings: readings(), settings: ["ISO: 100"], useful: true))
        session.entries.append(.init(tip: tip("Two", 20), readings: readings(tilt: 1.5), settings: [], useful: false))
        session.entries.append(.init(tip: tip("Three", 30), readings: readings(), settings: []))
        XCTAssertEqual(session.ratingSummary, "1 of 2 rated useful")
        let thumb = try store.saveThumbnail(Data([1, 2, 3]), for: session, tip: session.entries[0].id)
        XCTAssertTrue(thumb.hasPrefix(session.name + "/"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(thumb).path))
        session.entries[0].thumbnail = thumb
        try store.save(session)
        let loaded = try store.load(folder.appendingPathComponent(session.name + ".json"))
        XCTAssertEqual(loaded, session)
        XCTAssertEqual(loaded.promptVersion, CoachPrompt.version)
    }
}
