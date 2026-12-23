import AIClient
import Coach
import Foundation
import ManualIndex

/// A sample bag: three D FA zooms' worth of range, a DA* 300, a macro, two
/// Limited primes, a fast 85, an M42 Takumar, and a 1.4x teleconverter that
/// fits the 70-200 and the 300.
private func sampleBag(adapter: Bool = false) -> LensBag {
    var bag = LensBag()
    for name in ["HD PENTAX-D FA 15-30mm F2.8 ED SDM WR", "HD PENTAX-D FA 24-70mm F2.8 ED SDM WR",
                 "HD PENTAX-D FA* 70-200mm F2.8 ED DC AW", "smc PENTAX-DA* 300mm F4 ED [IF] SDM",
                 "smc PENTAX-D FA 100mm F2.8 Macro", "HD PENTAX-FA 31mm F1.8 AL Limited",
                 "HD PENTAX-D FA 85mm F1.4 ED SDM AW", "smc PENTAX-FA 43mm F1.9 Limited"] {
        bag.setInBag(listedLens(name), true)
    }
    bag.addOwn(name: "SMC Takumar 50mm F1.4", details: LensDetails(focalMin: 50, apertureWide: 1.4, format: .fullFrame, kind: .m42))
    bag.m42Adapter = adapter
    let tc = bag.addTeleconverter()
    bag.setFits(tc.id, lens: listedLens("HD PENTAX-D FA* 70-200mm F2.8 ED DC AW").id, true)
    bag.setFits(tc.id, lens: listedLens("smc PENTAX-DA* 300mm F4 ED [IF] SDM").id, true)
    return bag
}

private func option(_ options: [LensOption], _ name: String) -> LensOption? {
    options.first { $0.name == name }
}

private let k1 = "K-1"

final class LensOptionTests: XCTestCase {
    func testTheBagBecomesOptionsWithTeleconvertersAndCropMode() throws {
        let options = LensOptions.make(bag: sampleBag(), format: .fullFrame)
        // Eight lenses, two with the teleconverter; the Takumar waits for the adapter.
        XCTAssertEqual(options.count, 10)
        XCTAssertNil(option(options, "SMC Takumar 50mm F1.4"))
        XCTAssertEqual(LensOptions.make(bag: sampleBag(adapter: true), format: .fullFrame).count, 11)

        let combo = try XCTUnwrap(option(options, "smc PENTAX-DA* 300mm F4 ED [IF] SDM with the 1.4x teleconverter"))
        XCTAssertEqual(combo.focalText, "420mm")
        XCTAssertEqual(combo.apertureText, "F5.6")
        XCTAssertTrue(combo.id.contains("+tc-"))
        XCTAssertEqual(option(options, "HD PENTAX-D FA* 70-200mm F2.8 ED DC AW with the 1.4x teleconverter")?.apertureText, "F4")
        XCTAssertEqual(option(options, "HD PENTAX-D FA* 70-200mm F2.8 ED DC AW with the 1.4x teleconverter")?.focalText, "98-280mm")

        // On the K-1 a DA lens runs in crop mode and frames 1.5 times longer.
        let da300 = try XCTUnwrap(option(options, "smc PENTAX-DA* 300mm F4 ED [IF] SDM"))
        XCTAssertTrue(da300.cropMode)
        XCTAssertEqual(da300.equivalentText, "frames like 450mm")
        XCTAssertEqual(option(options, "HD PENTAX-D FA 24-70mm F2.8 ED SDM WR")?.equivalentText, "")
        // On APS-C everything frames 1.5 times longer, and nothing is in crop mode.
        let apsc = LensOptions.make(bag: sampleBag(), format: .apsc)
        XCTAssertEqual(option(apsc, "HD PENTAX-D FA 24-70mm F2.8 ED SDM WR")?.equivalentText, "frames like 36-105mm")
        XCTAssertFalse(apsc.contains { $0.cropMode })

        // A lens whose focal length or aperture isn't known can't be offered.
        var bag = sampleBag()
        bag.addOwn(name: "Mystery lens", details: LensDetails())
        XCTAssertNil(option(LensOptions.make(bag: bag, format: .fullFrame), "Mystery lens"))
        // The body sets the format.
        XCTAssertEqual(CameraFormat.of(body: "K-1 Mark II"), .fullFrame)
        XCTAssertEqual(CameraFormat.of(body: "K-3 Mark III"), .apsc)
        XCTAssertEqual(CameraFormat.of(body: "KP"), .apsc)
        XCTAssertEqual(LensOptions.nearestStop(2.8 * 1.4), 4)
        XCTAssertEqual(LensOptions.nearestStop(1.4 * 1.4), 2)
    }
}

final class LensRulesTests: XCTestCase {
    private func picked(_ scene: ShootingPlan.Scene, _ format: CameraFormat = .fullFrame,
                        mounted: String? = nil) -> LensPickResult? {
        let bag = sampleBag()
        let mountedID = mounted.map { listedLens($0).id }
        let options = LensOptions.make(bag: bag, format: format, mountedID: mountedID)
        return LensRules.pick(plan: ShootingPlan(scene: scene, details: scene == .ownWords ? "a walk in town" : ""),
                              options: options, format: format, body: format == .fullFrame ? k1 : "KP", why: "No AI server.")
    }

    func testEachPhotoTypePicksFromTheBag() throws {
        let expected: [(ShootingPlan.Scene, String, String)] = [
            (.landscape, "HD PENTAX-D FA 15-30mm F2.8 ED SDM WR", "f/8"),
            (.astro, "HD PENTAX-FA 31mm F1.8 AL Limited", "f/1.8"),
            (.macro, "smc PENTAX-D FA 100mm F2.8 Macro", "f/8"),
            (.portrait, "HD PENTAX-D FA 85mm F1.4 ED SDM AW", "f/2"),
            (.wildlife, "smc PENTAX-DA* 300mm F4 ED [IF] SDM with the 1.4x teleconverter", "f/5.6"),
            (.sports, "smc PENTAX-DA* 300mm F4 ED [IF] SDM with the 1.4x teleconverter", "f/5.6"),
            (.street, "HD PENTAX-FA 31mm F1.8 AL Limited", "f/8"),
            (.studio, "HD PENTAX-D FA 85mm F1.4 ED SDM AW", "f/8"),
            (.blackAndWhite, "HD PENTAX-D FA 24-70mm F2.8 ED SDM WR", "f/8"),
            (.ownWords, "HD PENTAX-D FA 24-70mm F2.8 ED SDM WR", "f/5.6"),
        ]
        for (scene, name, aperture) in expected {
            let result = try XCTUnwrap(picked(scene), "\(scene)")
            XCTAssertEqual(result.pick.option.name, name, "\(scene)")
            XCTAssertEqual(result.pick.apertureText, aperture, "\(scene)")
            XCTAssertTrue(result.runnerUp != nil, "\(scene) has a runner-up")
            XCTAssertTrue(result.runnerUp?.option.lens.id != result.pick.option.lens.id, "\(scene): runner-up is another lens")
            XCTAssertEqual(result.source, .rules(why: "No AI server."))
            XCTAssertFalse(result.pick.reason.isEmpty)
        }
        // The runner-up for wildlife is the 70-200 with the teleconverter.
        XCTAssertEqual(picked(.wildlife)?.runnerUp?.option.name, "HD PENTAX-D FA* 70-200mm F2.8 ED DC AW with the 1.4x teleconverter")
        // The wildlife pick says to fit the teleconverter and that the K-1 crops.
        let notes = try XCTUnwrap(picked(.wildlife)).pick.notes(scene: .wildlife)
        XCTAssertTrue(notes.contains { $0.hasPrefix("Fit the 1.4x teleconverter: together they give 420mm at F5.6") })
        XCTAssertTrue(notes.contains { $0.contains("crop mode") })
        // On APS-C, Studio's 85mm equivalent comes from the 24-70.
        XCTAssertEqual(picked(.studio, .apsc)?.pick.option.name, "HD PENTAX-D FA 24-70mm F2.8 ED SDM WR")
        XCTAssertTrue(picked(.studio, .apsc)?.pick.reason.contains("frames like") == true)
    }

    func testTheLensOnTheCameraWinsACloseCall() throws {
        // Street: the 43 comes within 10% of the 31, and it's on the camera.
        let close = try XCTUnwrap(picked(.street, mounted: "smc PENTAX-FA 43mm F1.9 Limited"))
        XCTAssertEqual(close.pick.option.name, "smc PENTAX-FA 43mm F1.9 Limited")
        XCTAssertTrue(close.mountedWon)
        XCTAssertTrue(close.pick.reason.contains("already on the camera"))
        XCTAssertEqual(close.pick.notes(scene: .street).first, "Already on the camera.")
        XCTAssertEqual(close.runnerUp?.option.name, "HD PENTAX-FA 31mm F1.8 AL Limited")
        // Landscape: the 24-70 is far behind the 15-30, so it doesn't win.
        let far = try XCTUnwrap(picked(.landscape, mounted: "HD PENTAX-D FA 24-70mm F2.8 ED SDM WR"))
        XCTAssertEqual(far.pick.option.name, "HD PENTAX-D FA 15-30mm F2.8 ED SDM WR")
        XCTAssertFalse(far.mountedWon)
    }

    func testManualLensesAndTheRing() throws {
        var bag = LensBag()
        bag.m42Adapter = true
        bag.addOwn(name: "SMC Takumar 50mm F1.4", details: LensDetails(focalMin: 50, apertureWide: 1.4, format: .fullFrame, kind: .m42))
        let options = LensOptions.make(bag: bag, format: .fullFrame)
        let result = try XCTUnwrap(LensRules.pick(plan: ShootingPlan(scene: .sports), options: options, format: .fullFrame,
                                                  body: nil, why: "rules"))
        XCTAssertNil(result.runnerUp)
        let notes = result.pick.notes(scene: .sports)
        XCTAssertTrue(notes.contains("Set the aperture on the lens ring."))
        XCTAssertTrue(notes.contains("It focuses by hand, which is hard with fast subjects."))
        XCTAssertTrue(LensRules.pick(plan: ShootingPlan(scene: .sports), options: [], format: .fullFrame, body: nil, why: "") == nil)
    }
}

final class LensPickerTests: XCTestCase {
    private let options = LensOptions.make(bag: sampleBag(), format: .fullFrame,
                                           mountedID: listedLens("HD PENTAX-D FA 24-70mm F2.8 ED SDM WR").id)
    private let portrait = ShootingPlan(scene: .portrait)

    private func id(_ name: String) -> String {
        let i = options.firstIndex { $0.name == name }!
        return "L\(i + 1)"
    }

    private func reply(_ pick: String, _ reason: String, _ aperture: String,
                       runner: String = "none", runnerReason: String = "", runnerAperture: String = "") -> String {
        let body: [String: Any] = [
            "pick": ["lens": pick, "reason": reason, "aperture": aperture],
            "runner_up": ["lens": runner, "reason": runnerReason, "aperture": runnerAperture],
        ]
        return String(decoding: try! JSONSerialization.data(withJSONObject: body), as: UTF8.self)
    }

    private var fast85: String { id("HD PENTAX-D FA 85mm F1.4 ED SDM AW") }
    private var zoom70: String { id("HD PENTAX-D FA* 70-200mm F2.8 ED DC AW") }

    func testThePromptListsOnlyYourLensesAndTheSchemaAllowsOnlyThem() {
        let messages = LensPickPrompt.messages(plan: portrait, options: options, format: .fullFrame, body: k1, inWords: false)
        let text = messages.last?.text ?? ""
        XCTAssertTrue(text.contains("Camera: K-1 (full frame)\n"))
        XCTAssertTrue(text.contains("What the owner is about to shoot: a portrait of a person\n"))
        XCTAssertTrue(text.contains("- L1: "))
        XCTAssertTrue(text.contains("HD PENTAX-D FA 85mm F1.4 ED SDM AW | 85mm | widest F1.4 | narrowest F22 | autofocus | weather sealed"))
        XCTAssertTrue(text.contains("HD PENTAX-D FA 24-70mm F2.8 ED SDM WR | 24-70mm | widest F2.8 | narrowest F22 | autofocus | weather sealed | on the camera now"))
        XCTAssertTrue(text.contains("smc PENTAX-DA* 300mm F4 ED [IF] SDM | 300mm | frames like 450mm"))
        XCTAssertTrue(text.contains("crop mode on this camera"))
        XCTAssertFalse(text.contains("Takumar"), "the M42 lens is left out without the adapter")
        XCTAssertFalse(text.contains("tc-"), "no internal ids")
        XCTAssertFalse(text.contains("\"pick\""))
        XCTAssertTrue(LensPickPrompt.messages(plan: portrait, options: options, format: .fullFrame, body: k1, inWords: true)
            .last?.text.contains("\"runner_up\"") == true)
        XCTAssertTrue(LensPickPrompt.cameraLine(format: .apsc, body: nil).contains("an APS-C body"))
        XCTAssertTrue(LensPickPrompt.system.contains("never suggest a lens they don't own"))

        let schema = LensPickReply.schema(ids: LensPickPrompt.ids(count: options.count))
        let allowed = schema["properties"]?["pick"]?["properties"]?["lens"]?["enum"]?.arrayValue?.compactMap(\.stringValue) ?? []
        XCTAssertEqual(allowed, (1...options.count).map { "L\($0)" })
        let runner = schema["properties"]?["runner_up"]?["properties"]?["lens"]?["enum"]?.arrayValue?.compactMap(\.stringValue) ?? []
        XCTAssertEqual(runner.last, "none")
    }

    func testAGoodPickIsUsed() async throws {
        let chat = ScriptedChat([.success("Here:\n```json\n" + reply(fast85, "Fast at F1.4 for a soft background; 85mm flatters faces.", "f/2",
                                                                     runner: zoom70, runnerReason: "Longer, at F2.8.", runnerAperture: "f/2.8") + "\n```")])
        let resultReply = await LensPicker.pick(plan: portrait, options: options, format: .fullFrame, body: k1,
                                                         model: "quick", client: chat, timeout: 5)
        let result = try XCTUnwrap(resultReply)
        XCTAssertEqual(result.source, .ai(model: "quick"))
        XCTAssertEqual(result.pick.option.name, "HD PENTAX-D FA 85mm F1.4 ED SDM AW")
        XCTAssertEqual(result.pick.apertureText, "f/2")
        XCTAssertEqual(result.runnerUp?.option.name, "HD PENTAX-D FA* 70-200mm F2.8 ED DC AW")
        XCTAssertEqual(result.runnerUp?.apertureText, "f/2.8")
        XCTAssertNil(result.leftOut)
        let sent = await chat.requests
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent.first?.jsonSchema?.name, "lens_pick")
    }

    func testALensYouDontOwnGetsOneMoreTryThenTheRulesPick() async throws {
        let wrong = reply("L99", "A 135mm would be ideal.", "f/2")
        let chat = ScriptedChat([.success(wrong), .success(reply(fast85, "Fast at F1.4.", "f/1.4"))])
        let resultReply = await LensPicker.pick(plan: portrait, options: options, format: .fullFrame, body: k1,
                                                         model: "quick", client: chat, timeout: 5)
        let result = try XCTUnwrap(resultReply)
        XCTAssertEqual(result.pick.option.name, "HD PENTAX-D FA 85mm F1.4 ED SDM AW")
        XCTAssertEqual(result.source, .ai(model: "quick"))
        let sent = await chat.requests
        XCTAssertEqual(sent.count, 2)
        XCTAssertTrue((sent[1].messages.last?.text ?? "").contains("\"L99\" isn't one of the lenses listed"))

        // Wrong twice: the rules pick, and say why.
        let stubborn = ScriptedChat([.success(wrong), .success(wrong)])
        let ruledReply = await LensPicker.pick(plan: portrait, options: options, format: .fullFrame, body: k1,
                                                        model: "quick", client: stubborn, timeout: 5)
        let ruled = try XCTUnwrap(ruledReply)
        XCTAssertEqual(ruled.pick.option.name, "HD PENTAX-D FA 85mm F1.4 ED SDM AW")
        guard case .rules(let why) = ruled.source else { return XCTFail("\(ruled.source)") }
        XCTAssertTrue(why.contains("didn't pass the checks"))
    }

    func testAnApertureOutOfRangeIsDroppedWithoutAskingAgain() async throws {
        let chat = ScriptedChat([.success(reply(zoom70, "Reach and a soft background.", "f/1.2",
                                                runner: zoom70, runnerReason: "Same lens."))])
        let resultReply = await LensPicker.pick(plan: portrait, options: options, format: .fullFrame, body: k1,
                                                         model: "quick", client: chat, timeout: 5)
        let result = try XCTUnwrap(resultReply)
        XCTAssertEqual(result.pick.option.name, "HD PENTAX-D FA* 70-200mm F2.8 ED DC AW")
        XCTAssertNil(result.pick.aperture)
        XCTAssertTrue(result.leftOut?.contains("f/1.2 is outside the range") == true)
        // A runner-up that repeats the pick is left out.
        XCTAssertNil(result.runnerUp)
        let sent = await chat.requests
        XCTAssertEqual(sent.count, 1)
    }

    func testNumbersFromNowhereGetOneMoreTryThenTheRulesReason() async throws {
        let madeUp = reply(fast85, "Shoot at 1/500 s to freeze a smile.", "f/2")
        let chat = ScriptedChat([.success(madeUp), .success(madeUp)])
        let resultReply = await LensPicker.pick(plan: portrait, options: options, format: .fullFrame, body: k1,
                                                         model: "quick", client: chat, timeout: 5)
        let result = try XCTUnwrap(resultReply)
        XCTAssertEqual(result.source, .ai(model: "quick"))
        XCTAssertEqual(result.pick.option.name, "HD PENTAX-D FA 85mm F1.4 ED SDM AW")
        XCTAssertFalse(result.pick.reason.contains("1/500"))
        XCTAssertTrue(result.pick.reason.contains("85mm at F1.4"))
        XCTAssertTrue(result.leftOut?.contains("1/500") == true)
        let sent = await chat.requests
        XCTAssertEqual(sent.count, 2)
        // Numbers from the list, the plan and the aperture pass.
        let fine = LensPicker.check(try LensPickReply.decode(reply(fast85, "85mm at F1.4, stopped to f/2.", "f/2")),
                                    plan: portrait, options: options, ids: LensPickPrompt.ids(count: options.count),
                                    format: .fullFrame, body: k1)
        XCTAssertTrue(fine.problems.isEmpty)
    }

    func testWithoutAServerTheRulesPick() async throws {
        let noneReply = await LensPicker.pick(plan: portrait, options: options, format: .fullFrame, body: k1,
                                                       model: "", client: nil, timeout: 5)
        let none = try XCTUnwrap(noneReply)
        guard case .rules(let why) = none.source else { return XCTFail("\(none.source)") }
        XCTAssertTrue(why.hasPrefix("No AI server is set up"))
        let noModelReply = await LensPicker.pick(plan: portrait, options: options, format: .fullFrame, body: k1,
                                                          model: " ", client: ScriptedChat([]), timeout: 5)
        let noModel = try XCTUnwrap(noModelReply)
        guard case .rules(let noModelWhy) = noModel.source else { return XCTFail() }
        XCTAssertTrue(noModelWhy.contains("No quick model"))
        let downReply = await LensPicker.pick(plan: portrait, options: options, format: .fullFrame, body: k1,
                                              model: "quick", client: ScriptedChat([.failure(.timedOut)]), timeout: 5)
        let down = try XCTUnwrap(downReply)
        guard case .rules(let downWhy) = down.source else { return XCTFail() }
        XCTAssertTrue(downWhy.contains("took too long"))
        // An empty bag gives nothing to pick.
        let empty = await LensPicker.pick(plan: portrait, options: [], format: .fullFrame, body: k1, model: "quick",
                                          client: ScriptedChat([]), timeout: 5)
        XCTAssertTrue(empty == nil)
    }

    func testAServerWithoutSchemaSupportIsAskedInWords() async throws {
        let chat = ScriptedChat([.failure(.http(status: 400, message: "response_format not supported")),
                                 .success(reply(fast85, "Fast at F1.4.", ""))])
        let resultReply = await LensPicker.pick(plan: portrait, options: options, format: .fullFrame, body: k1,
                                                         model: "quick", client: chat, timeout: 5)
        let result = try XCTUnwrap(resultReply)
        XCTAssertEqual(result.source, .ai(model: "quick"))
        XCTAssertNil(result.pick.aperture)
        let sent = await chat.requests
        XCTAssertEqual(sent.count, 2)
        XCTAssertTrue(sent[1].jsonSchema == nil)
        XCTAssertTrue((sent[1].messages.last?.text ?? "").contains("\"runner_up\""))
    }
}
