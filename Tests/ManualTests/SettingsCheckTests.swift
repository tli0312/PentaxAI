import AIClient
import Foundation
import ManualIndex

// The Settings Check without a camera or a server: the plan and the prompt,
// the checks on each finding the model writes, the retry, and the words the
// manual is searched with for each change. Uses the K-1 snapshot from
// CameraSettingsTests: M at f/8, 1/125, Auto ISO, MF, Shake Reduction on,
// RAW as DNG, the D FA 24-70mm at 35 mm.

private func review(_ findings: [String], summary: String = "Two settings need changing.") -> String {
    #"{"summary": "\#(summary)", "findings": [\#(findings.joined(separator: ", "))]}"#
}

private func finding(_ setting: String, _ changeTo: String, _ why: String, _ level: String = "change") -> String {
    #"{"setting": "\#(setting)", "change_to": "\#(changeTo)", "why": "\#(why)", "level": "\#(level)"}"#
}

private let srOff = finding("Shake Reduction", "Off", "On a tripod Shake Reduction can move the sensor and blur the stars.")
private let isoFixed = finding("ISO", "ISO 1600", "A fixed ISO 1600 keeps every frame the same.", "check")
private let stars = ShootingPlan(scene: .astro)

final class SettingsCheckTests: XCTestCase {
    func testTheShootingRowsMatchTheOtherTabs() {
        XCTAssertEqual(ShootingPlan.Scene.firstRow.count, 5)
        XCTAssertEqual(ShootingPlan.Scene.secondRow.count, 5)
        XCTAssertEqual(ShootingPlan.Scene.firstRow.first, .ownWords)
        XCTAssertEqual(Set(ShootingPlan.Scene.firstRow + ShootingPlan.Scene.secondRow).count, ShootingPlan.Scene.allCases.count)
        XCTAssertEqual(ShootingPlan.Scene.secondRow.map(\.name), ["Sports", "Street", "B&W", "Wildlife", "Studio"])
        for scene in ShootingPlan.Scene.allCases where scene != .ownWords {
            XCTAssertTrue(ShootingPlan(scene: scene).isComplete, scene.name)
            XCTAssertFalse(ShootingPlan(scene: scene).text.isEmpty, scene.name)
        }
    }

    func testThePlanAndWhatTheModelIsGiven() {
        XCTAssertEqual(stars.title, "Astro")
        XCTAssertTrue(stars.text.contains("night sky"))
        XCTAssertTrue(stars.isComplete)
        XCTAssertFalse(ShootingPlan(scene: .ownWords, details: "  ").isComplete)
        let own = ShootingPlan(scene: .ownWords, details: " birds in flight ")
        XCTAssertEqual(own.title, "birds in flight")
        XCTAssertEqual(own.text, "birds in flight")
        XCTAssertTrue(ShootingPlan(scene: .sports, details: "indoors, no flash").text.hasSuffix("The owner adds: indoors, no flash"))

        let text = SettingsPrompt.messages(plan: stars, camera: k1Snapshot(), inWords: false).last?.text ?? ""
        XCTAssertTrue(text.contains("Camera: K-1\n"))
        XCTAssertTrue(text.contains("What the owner is about to shoot: stars and the night sky"))
        XCTAssertTrue(text.contains("- Shake Reduction: On\n"))
        XCTAssertTrue(text.contains("- Focus: Manual focus (MF)\n"))
        XCTAssertTrue(text.contains("- Lens: HD PENTAX-D FA 24-70mm F2.8 ED SDM WR\n"))
        // Codes the app can't name, and where values came from, stay out.
        XCTAssertFalse(text.contains("AF area"))
        XCTAssertFalse(text.contains("status block"))
        XCTAssertFalse(text.contains("0x"))
        XCTAssertFalse(text.contains("\"findings\""))
        let inWords = SettingsPrompt.messages(plan: stars, camera: k1Snapshot(), inWords: true).last?.text ?? ""
        XCTAssertTrue(inWords.contains("\"findings\""))
        XCTAssertTrue(SettingsPrompt.system.contains("change_to"))
        XCTAssertEqual(SettingsPrompt.version, 2)
        XCTAssertTrue(SettingsPrompt.system.contains("\"key_settings\""))
        XCTAssertTrue(SettingsReview.schemaInWords.contains("\"approach\""))
    }

    func testEachFindingIsCheckedAgainstTheCamera() throws {
        let camera = k1Snapshot()
        let reply = review([
            srOff,
            finding("focus", "Manual focus", "Focus by hand on a bright star."),
            finding("AF area", "Spot", "One point is easier on a star."),
            finding("Shutter speed", "30 seconds", "Use 30 seconds; at 35 mm the 500 rule gives 14."),
            finding("Shake Reduction", "Off", "Said twice."),
            isoFixed,
        ])
        let checked = SettingsReviewer.check(try SettingsReview.decode("Here you go:\n```json\n" + reply + "\n```"),
                                             plan: stars, camera: camera)
        XCTAssertEqual(checked.findings.map(\.key), [.shakeReduction, .iso])
        // The value now comes from the camera, not from the model.
        XCTAssertEqual(checked.findings.first?.now, "On")
        XCTAssertEqual(checked.findings.first?.changeTo, "Off")
        XCTAssertEqual(checked.findings.first?.mustChange, true)
        XCTAssertEqual(checked.findings.last?.now, "ISO Auto")
        XCTAssertEqual(checked.findings.last?.mustChange, false)
        XCTAssertEqual(checked.problems, [.sameAsNow("Focus"), .unknownSetting("AF area"),
                                          .newNumbers(setting: "Shutter speed", numbers: ["500", "14"])])
        XCTAssertTrue(checked.summaryProblem == nil)

        let summary = SettingsReviewer.check(try SettingsReview.decode(review([srOff], summary: "Ready in 15 minutes.")),
                                             plan: stars, camera: camera)
        XCTAssertEqual(summary.summaryProblem, .summaryNumbers(["15"]))
        XCTAssertEqual(summary.findings.count, 1)

        XCTAssertTrue(SettingsReviewer.sameValue("MF", "Manual focus (MF)"))
        XCTAssertTrue(SettingsReviewer.sameValue("manual focus", "Manual focus (MF)"))
        XCTAssertTrue(SettingsReviewer.sameValue("M", "M (manual)"))
        XCTAssertFalse(SettingsReviewer.sameValue("AF.C", "Autofocus, AF.S (single)"))
        XCTAssertFalse(SettingsReviewer.sameValue("Off", "On"))
        XCTAssertFalse(SettingsReviewer.sameValue("", "On"))
        XCTAssertTrue(SettingsReviewer.matches("shake reduction", .shakeReduction))
        XCTAssertTrue(SettingsReviewer.matches("Auto ISO range", .autoISO))
        XCTAssertFalse(SettingsReviewer.matches("Shake", .shakeReduction))
        XCTAssertThrowsError(try SettingsReview.decode("no JSON here"))
    }

    func testAReviewGetsOneMoreTryThenKeepsWhatPasses() async {
        let camera = k1Snapshot()
        let first = review([srOff, finding("Long exposure NR", "On", "Cuts hot pixels.")])
        let second = review([srOff, isoFixed])
        let chat = ScriptedChat([.success(first), .success(second)])
        let outcome = await SettingsReviewer.review(plan: stars, camera: camera, model: "m", client: chat, timeout: 5)
        guard case .checked(let result) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(result.findings.map(\.key), [.shakeReduction, .iso])
        XCTAssertTrue(result.leftOut == nil)
        XCTAssertEqual(result.summary, "Two settings need changing.")
        let sent = await chat.requests
        XCTAssertEqual(sent.count, 2)
        XCTAssertTrue(sent[0].jsonSchema != nil)
        XCTAssertTrue((sent[1].messages.last?.text ?? "").contains("\"Long exposure NR\" isn't one of the settings listed"))

        // Wrong twice: the findings that pass are shown, the rest left out with why.
        let stubborn = ScriptedChat([.success(first), .success(first)])
        let kept = await SettingsReviewer.review(plan: stars, camera: camera, model: "m", client: stubborn, timeout: 5)
        guard case .checked(let partial) = kept else { return XCTFail("\(kept)") }
        XCTAssertEqual(partial.findings.map(\.key), [.shakeReduction])
        XCTAssertEqual(partial.leftOut, "\"Long exposure NR\" isn't one of the settings listed")
        // Flagged settings aren't listed again as fitting.
        XCTAssertFalse(partial.fits.contains { $0.key == .shakeReduction })
        XCTAssertEqual(partial.fits.count, camera.known.count - 1)
    }

    func testEverythingFitsAndWhenThereIsNoReview() async {
        let camera = k1Snapshot()
        let fine = await SettingsReviewer.review(plan: ShootingPlan(scene: .landscape), camera: camera, model: "m",
                                                 client: ScriptedChat([.success(#"{"summary": "", "findings": []}"#)]), timeout: 5)
        guard case .checked(let result) = fine else { return XCTFail("\(fine)") }
        XCTAssertTrue(result.findings.isEmpty)
        // A reply with no overview still reads; there's just no overview.
        XCTAssertTrue(result.overview == nil)
        XCTAssertEqual(result.summary, "Nothing to change: the settings the app could read fit this shot.")
        XCTAssertEqual(result.fits.count, camera.known.count)
        XCTAssertEqual(result.notChecked.map(\.name), ["AF area"])

        // A server that won't take the schema is asked in words; that isn't a try.
        let words = ScriptedChat([.failure(.http(status: 400, message: "response_format not supported")),
                                  .success(review([srOff]))])
        let asked = await SettingsReviewer.review(plan: stars, camera: camera, model: "m", client: words, timeout: 5)
        guard case .checked = asked else { return XCTFail("\(asked)") }
        let sent = await words.requests
        XCTAssertEqual(sent.count, 2)
        XCTAssertTrue(sent[1].jsonSchema == nil)
        XCTAssertTrue((sent[1].messages.last?.text ?? "").contains("Reply with one JSON object"))

        let garbled = await SettingsReviewer.review(plan: stars, camera: camera, model: "m",
                                                    client: ScriptedChat([.success("no"), .success("still no")]), timeout: 5)
        XCTAssertEqual(garbled, .unavailable("No review from the AI server: the reply wasn't the JSON asked for."))
        let noModel = await SettingsReviewer.review(plan: stars, camera: camera, model: " ", client: ScriptedChat([]), timeout: 5)
        XCTAssertEqual(noModel, .unavailable("No quick model is chosen under Settings > AI Server."))
        let noPlan = await SettingsReviewer.review(plan: ShootingPlan(scene: .ownWords), camera: camera, model: "m",
                                                   client: ScriptedChat([]), timeout: 5)
        XCTAssertEqual(noPlan, .unavailable("Say what you're about to shoot first."))
    }

    func testEachChangeSearchesTheManualForItsSetting() {
        let sr = SettingsFinding(key: .shakeReduction, now: "On", changeTo: "Off", why: "", mustChange: true)
        XCTAssertEqual(sr.manualQuestion, "How do I set Shake Reduction to Off?")
        XCTAssertEqual(sr.manualSearch, "Shake Reduction Off")
        let focus = SettingsFinding(key: .focus, now: "Manual focus (MF)", changeTo: "AF.C", why: "", mustChange: true)
        XCTAssertTrue(focus.manualSearch?.contains("focus mode switch") == true)
        XCTAssertTrue(focus.manualSearch?.hasSuffix("AF.C") == true)
        let blank = SettingsFinding(key: .drive, now: "Single frame or self-timer", changeTo: "", why: "", mustChange: false)
        XCTAssertEqual(blank.manualQuestion, "How do I change the Drive setting?")
        XCTAssertEqual(blank.manualSearch, "Drive Mode")
        // The lens can't be changed in the menus, so there's no page to find.
        let lens = SettingsFinding(key: .lens, now: "HD PENTAX-D FA 24-70mm F2.8 ED SDM WR", changeTo: "a wider lens",
                                   why: "", mustChange: false)
        XCTAssertTrue(lens.manualSearch == nil)
        for key in CameraSetting.Key.allCases where ![.lens, .focalLength, .lensApertures].contains(key) {
            XCTAssertTrue(key.manualTerms != nil, "\(key) has no manual words")
        }
    }

    func testTheOverviewComesFirstWithEachKeySetting() async {
        let camera = k1Snapshot()
        let reply = #"""
            {"approach": "Use a tripod, a wide aperture and a long exposure, and focus by hand on a bright star.",
             "key_settings": [
               {"setting": "Focus", "aim": "Manual focus on a bright star"},
               {"setting": "Shake Reduction", "aim": "Off on a tripod"},
               {"setting": "aperture", "aim": "Wide open, such as f/2.8"},
               {"setting": "ISO", "aim": "A fixed ISO between 1600 and 6400"},
               {"setting": "Tripod", "aim": "A sturdy one"},
               {"setting": "focus", "aim": "Said twice"},
               {"setting": "", "aim": "No name"}
             ],
             "summary": "Two settings need a look.",
             "findings": [\#(srOff), \#(isoFixed)]}
            """#
        let outcome = await SettingsReviewer.review(plan: stars, camera: camera, model: "m",
                                                    client: ScriptedChat([.success(reply)]), timeout: 5)
        guard case .checked(let result) = outcome, let overview = result.overview else { return XCTFail("\(outcome)") }
        XCTAssertTrue(overview.approach.hasPrefix("Use a tripod"))
        // Five at most, with no empty or repeated items.
        XCTAssertEqual(overview.keySettings.map(\.key), [.focus, .shakeReduction, .aperture, .iso, nil])
        // The value now comes from the camera, and the status from the findings.
        XCTAssertEqual(overview.keySettings.map(\.now), ["Manual focus (MF)", "On", "f/8", "ISO Auto", nil])
        XCTAssertEqual(overview.keySettings.map(\.status), [.fits, .change, .fits, .check, .notRead])
        XCTAssertEqual(overview.keySettings[2].name, CameraSetting.Key.aperture.name)
        XCTAssertEqual(overview.keySettings[4].name, "Tripod")
        // Numbers in the overview are general guidance, so they don't count against the review.
        XCTAssertTrue(result.leftOut == nil)
        XCTAssertEqual(result.findings.map(\.key), [.shakeReduction, .iso])
    }
}
