import AIClient
import Coach
import Foundation
import ManualIndex

// The coach's guides: how a guide file is read and split between Live View
// and Photo Review, which copy wins, the guides that ship with the app, and
// how Studio's light changes what the coach may suggest. Run from the
// project folder (`swift run PentaxAITests`), so Resources/Guides is found.

private func tempFolder() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("PentaxAIGuideTests-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private let shippedGuides = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent("Resources/Guides", isDirectory: true)

private let sampleGuide = """
<!--
A note for whoever edits this file.
-->
# Studio guide

Read the nose shadow first. Keep the ratio near 3:1.

# Live View

Only pose and crop in live view.

# Photo Review

Coach the light on test shots.

# Settings

Sync at 1/200 s.
"""

private func studioReadings() -> LiveReadings {
    LiveReadings(width: 720, height: 480, highlightsClipped: 0.04, topThirdClipped: 0.04, redClipped: 0.04,
                 greenClipped: 0.04, blueClipped: 0.04, shadowsClipped: 0.4, meanBrightness: 30,
                 darkEnd: 0, brightEnd: 250, focusCoverage: 0.05,
                 focusCells: [0, 0, 0, 0, 0.15, 0, 0, 0, 0],
                 tiltDegrees: nil, motion: 0, starCount: nil, starSize: nil)
}

private func studioControls() -> [CoachControl] {
    [
        CoachControl(key: .exposureComp, code: 0x5010, current: 0,
                     options: [(-7, "-0.7"), (0, "±0.0"), (7, "+0.7")].map { CoachControl.Option(value: $0.0, label: $0.1) },
                     changeable: true),
        CoachControl(key: .aperture, code: 0x5007, current: 800,
                     options: [(560, "f/5.6"), (800, "f/8"), (1100, "f/11")].map { CoachControl.Option(value: $0.0, label: $0.1) },
                     changeable: true),
        CoachControl(key: .shutter, code: 0xD00F, current: 1,
                     options: [(1, "1/250"), (2, "1/200"), (3, "1/125")].map { CoachControl.Option(value: $0.0, label: $0.1) },
                     changeable: true),
        CoachControl(key: .iso, code: 0xD01E, current: 100,
                     options: [(100, "ISO 100"), (800, "ISO 800")].map { CoachControl.Option(value: $0.0, label: $0.1) },
                     changeable: true),
    ]
}

private func studioGuide() -> CoachGuide {
    CoachGuide(mode: .studio, origin: .builtIn, url: URL(fileURLWithPath: "/tmp/studio.md"), raw: sampleGuide)
}

private func studioInput(exposureMode: String = "M (manual)", mode: ShootingMode = .studio) -> CoachInput {
    CoachInput(body: "PENTAX K-1", mode: mode, readings: studioReadings(),
               settings: [CameraSetting(key: .exposureMode, value: exposureMode, source: "status block", known: true)],
               controls: studioControls(), frame: nil, guide: studioGuide())
}

private func studioPhoto(flash: Int, program: Int) -> PhotoReviewInput {
    let properties: [String: Any] = [
        "PixelWidth": 7360, "PixelHeight": 4912,
        "{TIFF}": ["Make": "RICOH IMAGING COMPANY, LTD.", "Model": "PENTAX K-1 "],
        "{Exif}": ["ExposureTime": 1.0 / 250, "FNumber": 8.0, "ISOSpeedRatings": [100], "ExposureProgram": program,
                   "Flash": flash, "FocalLength": 85.0] as [String: Any],
    ]
    return PhotoReviewInput(fileKind: "PEF (RAW)", exif: PhotoExif(properties: properties), mode: .studio,
                            readings: studioReadings(), guide: studioGuide())
}

private func settingEnum(_ schema: JSONValue?) -> String {
    guard let schema, let data = try? JSONEncoder().encode(schema) else { return "" }
    return String(decoding: data, as: UTF8.self)
}

final class CoachGuideTests: XCTestCase {
    func testTheGuideIsSplitBetweenLiveViewAndPhotoReview() {
        let live = CoachGuide.text(sampleGuide, for: .liveView)
        let photo = CoachGuide.text(sampleGuide, for: .photoReview)
        XCTAssertFalse(live.contains("note for whoever"), live)
        XCTAssertTrue(live.hasPrefix("# Studio guide"), live)
        XCTAssertTrue(live.contains("Only pose and crop") && !live.contains("Coach the light"), live)
        XCTAssertTrue(photo.contains("Coach the light") && !photo.contains("Only pose and crop"), photo)
        // Sections after the two go to both again.
        XCTAssertTrue(live.contains("Sync at 1/200 s.") && photo.contains("Sync at 1/200 s."))
        XCTAssertFalse(live.contains("\n\n\n"))
    }

    func testYourCopyWinsOverTheBuiltInOne() throws {
        let yours = tempFolder()
        let builtIn = tempFolder()
        defer { try? FileManager.default.removeItem(at: yours); try? FileManager.default.removeItem(at: builtIn) }
        let library = CoachGuideLibrary(yours: yours, builtIn: [builtIn])
        XCTAssertNil(try library.guide(for: .studio))
        XCTAssertFalse(library.hasGuide(for: .studio))

        try Data(sampleGuide.utf8).write(to: builtIn.appendingPathComponent("studio.md"))
        let shipped = try library.guide(for: .studio)
        XCTAssertEqual(shipped?.origin, .builtIn)
        XCTAssertEqual(shipped?.label, "Studio guide, built in")

        let copy = try library.makeYourCopy(for: .studio)
        XCTAssertEqual(try String(contentsOf: copy, encoding: .utf8), sampleGuide)
        try Data("# Mine\n\nMy own rules.".utf8).write(to: copy)
        let mine = try library.guide(for: .studio)
        XCTAssertEqual(mine?.origin, .yours)
        XCTAssertEqual(mine?.text(for: .liveView), "# Mine\n\nMy own rules.")
        // Made once: a second Edit keeps your words.
        try library.makeYourCopy(for: .studio)
        XCTAssertEqual(try library.guide(for: .studio)?.origin, .yours)
        XCTAssertEqual(try library.guide(for: .studio)?.raw, "# Mine\n\nMy own rules.")

        try FileManager.default.removeItem(at: copy)
        XCTAssertEqual(try library.guide(for: .studio)?.origin, .builtIn)
    }

    func testTheGuideVersionIsInTheLabelSavedWithEachTip() {
        let raw = "<!--\nPentaxAI portrait guide\nVersion: 3, 2027-02-01\n-->\n\n# Portrait guide\n\nThe eye first."
        let guide = CoachGuide(mode: .portrait, origin: .yours, url: URL(fileURLWithPath: "/tmp/portrait.md"), raw: raw)
        XCTAssertEqual(guide.version, 3)
        XCTAssertEqual(guide.versionDate, "2027-02-01")
        XCTAssertEqual(guide.label, "Portrait guide v3, your copy")
        // The version line sits in the note, so it isn't sent.
        XCTAssertEqual(guide.text(for: .liveView), "# Portrait guide\n\nThe eye first.")
        // The label goes with the tip, which is saved beside its rating.
        let input = CoachInput(body: "PENTAX K-1", mode: .portrait, readings: studioReadings(), settings: [],
                               controls: [], frame: nil, guide: guide)
        XCTAssertEqual(input.guideLabel, "Portrait guide v3, your copy")
        XCTAssertEqual(CoachGuide.versionLine("Version: 2")?.number, 2)
        XCTAssertNil(CoachGuide.versionLine("Version: 2")?.date)
        XCTAssertNil(CoachGuide.versionLine("# No version here"))
    }

    func testATooLargeGuideIsNotSent() throws {
        let folder = tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data(String(repeating: "x", count: CoachGuide.maxBytes + 1).utf8).write(to: folder.appendingPathComponent("studio.md"))
        let library = CoachGuideLibrary(yours: folder, builtIn: [])
        XCTAssertThrowsError(try library.guide(for: .studio))
    }

    func testEveryKindShipsAGuideThatFitsBothUses() throws {
        let library = CoachGuideLibrary(yours: tempFolder(), builtIn: [shippedGuides])
        for mode in ShootingMode.allCases {
            guard let guide = try library.guide(for: mode) else {
                XCTFail("No guide ships for \(mode.name)")
                continue
            }
            XCTAssertTrue(guide.version != nil, "\(mode.name) guide has no Version line")
            XCTAssertTrue(guide.label.contains(" v"), guide.label)
            let live = guide.text(for: .liveView)
            let photo = guide.text(for: .photoReview)
            XCTAssertTrue(live.count > 2000 && photo.count > 2000, "\(mode.name) guide is short")
            // Under half the size limit, so tips stay quick.
            XCTAssertTrue(guide.raw.utf8.count < CoachGuide.maxBytes / 2, "\(mode.name) guide is \(guide.raw.utf8.count) bytes")
            XCTAssertTrue(live.contains("\n# Live View") && !live.contains("\n# Photo Review"), "\(mode.name) live view text")
            XCTAssertTrue(photo.contains("\n# Photo Review") && !photo.contains("\n# Live View"), "\(mode.name) review text")
            XCTAssertFalse(live.contains("<!--") || photo.contains("<!--"), "\(mode.name) note left in")
            // Every example reply in it is the JSON the app asks for.
            for line in guide.raw.components(separatedBy: "\n") where line.hasPrefix("- {\"tip\"") {
                let json = String(line.dropFirst(2))
                XCTAssertTrue((try? CoachReply.decode(json)) != nil, "\(mode.name): \(json)")
                let priority = (try? CoachReply.decode(json))?.priority ?? ""
                XCTAssertTrue(CoachReply.priorities.contains(priority), "\(mode.name) priority \(priority)")
            }
        }
    }

    func testStudioLightIsReadFromTheCameraAndTheFile() {
        func light(_ mode: String) -> StudioLight {
            StudioLight.from(settings: [CameraSetting(key: .exposureMode, value: mode, source: "test", known: true)])
        }
        XCTAssertEqual(light("M (manual)"), .strobes)
        XCTAssertEqual(light("X (flash sync speed)"), .strobes)
        XCTAssertEqual(light("Av (aperture priority)"), .continuous)
        XCTAssertEqual(StudioLight.from(settings: []), .strobes)
        XCTAssertEqual(studioPhoto(flash: 1, program: 3).studioLight, .strobes)
        XCTAssertEqual(studioPhoto(flash: 16, program: 1).studioLight, .strobes)
        XCTAssertEqual(studioPhoto(flash: 16, program: 3).studioLight, .continuous)
        XCTAssertNil(studioInput(mode: .portrait).studioLight)
    }

    func testStudioLiveViewUnderFlashSticksToPoseAndLight() {
        let input = studioInput()
        XCTAssertEqual(input.settingKeys, [.aperture, .shutter, .whiteBalance])
        let messages = CoachPrompt.messages(input, picture: false, inWords: false)
        XCTAssertTrue(messages[0].text.hasPrefix(CoachPrompt.system))
        XCTAssertTrue(messages[0].text.contains("Only pose and crop") && !messages[0].text.contains("Coach the light"))
        let user = messages[1].text
        XCTAssertTrue(user.contains("Studio light: flash"), user)
        // The modelling lamps' clipping isn't a problem, and EV and ISO aren't offered.
        XCTAssertTrue(user.contains("- None: focus and level are within the limits"), user)
        XCTAssertFalse(user.contains("Exposure compensation can be set to") || user.contains("ISO can be set to"), user)
        XCTAssertTrue(user.contains("Shutter speed can be set to"), user)
        XCTAssertTrue(CoachWarnings.make(studioReadings(), mode: .studio, studioLight: .strobes).isEmpty)
        XCTAssertEqual(CoachWarnings.make(studioReadings(), mode: .studio, studioLight: .continuous).count, 2)
        let schema = settingEnum(CoachReply.makeSchema(settings: input.settingKeys))
        XCTAssertFalse(schema.contains("ISO") || schema.contains("Exposure compensation"), schema)

        // A setting the light rules out is left off; the tip is kept.
        let iso = #"{"tip": "Raise ISO to 800", "reason": "Dark modelling light", "priority": "exposure", "setting": "ISO", "value": "800"}"#
        guard case .success(let checked) = CoachTipper.check(iso, input: input) else { return XCTFail("not checked") }
        XCTAssertNil(checked.change)
        XCTAssertTrue(checked.changeNote?.contains("flash") ?? false, checked.changeNote ?? "")
        // The sync speed the guide gives is a number it may use.
        let sync = #"{"tip": "Use 1/200 s, the flash sync speed", "reason": "1/250 s is above sync", "priority": "exposure", "setting": "Shutter speed", "value": "1/200"}"#
        guard case .success(let synced) = CoachTipper.check(sync, input: input) else { return XCTFail("sync not checked") }
        XCTAssertEqual(synced.change?.option.label, "1/200")
    }

    func testStudioUnderContinuousLightKeepsEveryTip() {
        let input = studioInput(exposureMode: "Av (aperture priority)")
        XCTAssertEqual(input.settingKeys, CoachControl.Key.allCases)
        XCTAssertTrue(CoachPrompt.userText(input, inWords: false).contains("Studio light: continuous"))
        let other = studioInput(mode: .portrait)
        XCTAssertEqual(other.settingKeys, CoachControl.Key.allCases)
        XCTAssertFalse(CoachPrompt.userText(other, inWords: false).contains("Studio light"))
    }

    func testStudioPhotoReviewCoachesTheLight() async {
        let input = studioPhoto(flash: 1, program: 1)
        let messages = PhotoReviewPrompt.messages(input, picture: false, inWords: true)
        XCTAssertTrue(messages[0].text.contains("Coach the light") && !messages[0].text.contains("Only pose and crop"))
        XCTAssertTrue(messages[1].text.contains("Studio light: flash (strobes), from the file"), messages[1].text)
        XCTAssertFalse(messages[1].text.contains("\"ISO\" or"), messages[1].text)
        let reply = #"""
        {"summary": "Loop light at about 3:1, a little dark.",
         "tips": [{"tip": "Raise ISO one stop", "reason": "The face is dark", "priority": "exposure", "setting": "ISO", "value": "200"},
                  {"tip": "Set the shutter to 1/200 s", "reason": "1/250 s is above sync", "priority": "exposure", "setting": "Shutter speed", "value": "1/200"},
                  {"tip": "Lower the fill one stop", "reason": "Two equal catchlights", "priority": "light", "setting": "none", "value": ""}]}
        """#
        let chat = ScriptedChat([.success(reply)])
        let outcome = await PhotoReviewer.ask(input, model: "test-fast", client: chat, timeout: 5)
        guard case .review(let review) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(review.summary, "Loop light at about 3:1, a little dark.")
        XCTAssertEqual(review.guide, "Studio guide, built in")
        XCTAssertEqual(review.suggestions.count, 3)
        XCTAssertNil(review.suggestions[0].setting)
        XCTAssertTrue(review.suggestions[0].note?.contains("flash") ?? false)
        XCTAssertEqual(review.suggestions[1].adviceText, "Shutter speed 1/200 s (was 1/250 s)")
        XCTAssertEqual(review.suggestions[2].priority, .light)
        let sent = await chat.requests
        XCTAssertFalse(settingEnum(sent.first?.jsonSchema?.schema).contains("\"ISO\""))
    }
}
