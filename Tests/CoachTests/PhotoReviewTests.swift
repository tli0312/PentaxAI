import AIClient
import Coach
import Foundation

// Photo Review: the settings read from a photo's file, the previews and raw
// frames found inside a RAW file, the advice checks and the review itself.
// Everything here is made up in the test; no photo files or server needed.

private func photoReadings(highlights: Double = 0.01, motion: Double? = nil) -> LiveReadings {
    LiveReadings(width: 720, height: 480, highlightsClipped: highlights, topThirdClipped: highlights, redClipped: highlights,
                 greenClipped: highlights, blueClipped: highlights, shadowsClipped: 0.02, meanBrightness: 120,
                 darkEnd: 10, brightEnd: 250, focusCoverage: 0.05,
                 focusCells: [0, 0, 0, 0, 0.15, 0, 0, 0, 0],
                 tiltDegrees: nil, motion: motion, starCount: nil, starSize: nil)
}

/// A K-1 in aperture priority, as in the live view tests: exposure
/// compensation, shutter speed and ISO change; aperture is on the dial.
private func photoControls() -> [CoachControl] {
    [
        CoachControl(key: .exposureComp, code: 0x5010, current: 0,
                     options: [(-10, "-1.0"), (-7, "-0.7"), (0, "±0.0"), (7, "+0.7")]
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
}

/// What ImageIO gives for a K-1 photo at 1/30 s, f/5.6, ISO 400.
private let k1Properties: [String: Any] = [
    "PixelWidth": 7360,
    "PixelHeight": 4912,
    "Orientation": 1,
    "{TIFF}": ["Make": "RICOH IMAGING COMPANY, LTD.", "Model": "PENTAX K-1 ", "DateTime": "2026:12:17 20:10:00"],
    "{Exif}": [
        "ExposureTime": 1.0 / 30,
        "FNumber": 5.6,
        "ISOSpeedRatings": [400],
        "ExposureBiasValue": -0.7,
        "ExposureProgram": 3,
        "MeteringMode": 5,
        "Flash": 16,
        "WhiteBalance": 0,
        "FocalLength": 50.0,
        "FocalLenIn35mmFilm": 50,
        "LensModel": "smc PENTAX-FA 50mm F1.4",
        "DateTimeOriginal": "2026:12:17 20:10:00",
    ] as [String: Any],
]

private func photoInput(controls: [CoachControl] = [], rawFrames: Int = 0,
                        picture: Data? = Data([0xFF, 0xD8, 0xFF, 0xD9])) -> PhotoReviewInput {
    PhotoReviewInput(fileKind: "PEF (RAW)", exif: PhotoExif(properties: k1Properties), mode: .general,
                     readings: photoReadings(motion: nil), rawFrames: rawFrames, controls: controls,
                     connectedBody: controls.isEmpty ? nil : "PENTAX K-1",
                     preferences: "I like dark shadows", picture: picture)
}

private let goodReview = #"""
{"summary": "Well exposed, but 1/30 s left the runner blurred.",
 "tips": [{"tip": "Use 1/250 s to freeze the runner", "reason": "1/30 s is slow for a moving subject", "priority": "stability", "setting": "Shutter speed", "value": "1/250"},
          {"tip": "Raise ISO to keep the exposure", "reason": "A faster shutter needs more light", "priority": "exposure", "setting": "ISO", "value": "800"}]}
"""#

private let madeUpReview = #"{"summary": "Highlights at 47%.", "tips": []}"#

/// One tip with a number from nowhere (1/2000 with no setting), one good.
private let halfGoodReview = #"""
{"summary": "Good light on the face.",
 "tips": [{"tip": "Try 1/2000 s", "reason": "Faster is better", "priority": "stability", "setting": "none", "value": ""},
          {"tip": "Step left to clear the pole", "reason": "A pole grows from the head", "priority": "composition", "setting": "none", "value": ""}]}
"""#

private func hasJPEG(_ request: ChatRequest) -> Bool {
    request.messages.contains { m in m.parts.contains { if case .jpeg = $0 { return true } else { return false } } }
}

// MARK: Made-up files

/// A baseline JPEG of the given size: start, a padding segment, the frame
/// header and the end. Only the header matters to the reader.
private func fakeJPEG(width: Int, height: Int, frame: UInt8 = 0xC0) -> [UInt8] {
    var out: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE1, 0x00, 82]
    out += [UInt8](repeating: 0, count: 80)
    out += [0xFF, frame, 0x00, 0x11, 0x08, UInt8(height >> 8), UInt8(height & 0xFF), UInt8(width >> 8), UInt8(width & 0xFF), 0x03]
    out += [UInt8](repeating: 0, count: 9)
    out += [0xFF, 0xD9]
    return out
}

/// A TIFF laid out like a Pixel Shift PEF: the main directory points to a
/// small JPEG and to four CFA sub-directories (the four frames), and its
/// EXIF directory holds a Pentax maker note pointing to a bigger JPEG.
private func fakePixelShiftPEF(little: Bool, frames: Int = 4) -> Data {
    let small = fakeJPEG(width: 160, height: 120)
    let big = fakeJPEG(width: 1920, height: 1280)
    var b = [UInt8](repeating: 0, count: 2000 + big.count)
    func put16(_ v: Int, _ at: Int) {
        let bytes = [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)]
        for (k, x) in (little ? bytes : bytes.reversed()).enumerated() { b[at + k] = x }
    }
    func put32(_ v: Int, _ at: Int) {
        let bytes = (0..<4).map { UInt8((v >> (8 * $0)) & 0xFF) }
        for (k, x) in (little ? bytes : bytes.reversed()).enumerated() { b[at + k] = x }
    }
    func entry(_ at: Int, tag: Int, type: Int, count: Int, value: Int) {
        put16(tag, at)
        put16(type, at + 2)
        put32(count, at + 4)
        if type == 3 && count == 1 { put16(value, at + 8) } else { put32(value, at + 8) }
    }
    // Header.
    b[0] = little ? 0x49 : 0x4D
    b[1] = b[0]
    put16(42, 2)
    put32(8, 4)
    // Main directory at 8.
    put16(5, 8)
    entry(10, tag: 0x0106, type: 3, count: 1, value: 2) // RGB
    entry(22, tag: 0x014A, type: 4, count: frames, value: frames == 1 ? 400 : 200)
    entry(34, tag: 0x0201, type: 4, count: 1, value: 1000)
    entry(46, tag: 0x0202, type: 4, count: 1, value: small.count)
    entry(58, tag: 0x8769, type: 4, count: 1, value: 300)
    put32(0, 70)
    // The sub-directories' offsets, then one CFA directory each.
    let subs = (0..<frames).map { 400 + $0 * 40 }
    if frames > 1 { for (k, sub) in subs.enumerated() { put32(sub, 200 + k * 4) } }
    for sub in subs {
        put16(1, sub)
        entry(sub + 2, tag: 0x0106, type: 3, count: 1, value: 32803)
        put32(0, sub + 14)
    }
    // EXIF directory at 300 with the maker note at 600.
    put16(1, 300)
    entry(302, tag: 0x927C, type: 7, count: 40, value: 600)
    put32(0, 314)
    // "AOC\0", the byte order, then the note's directory.
    for (k, c) in Array("AOC\0".utf8).enumerated() { b[600 + k] = c }
    b[604] = little ? 0x49 : 0x4D
    b[605] = b[604]
    put16(2, 606)
    entry(608, tag: 0x0004, type: 4, count: 1, value: big.count)
    entry(620, tag: 0x0005, type: 4, count: 1, value: 2000)
    put32(0, 632)
    // The two JPEGs.
    b.replaceSubrange(1000..<(1000 + small.count), with: small)
    b.replaceSubrange(2000..<(2000 + big.count), with: big)
    return Data(b)
}

// MARK: Settings from the file

final class PhotoExifTests: XCTestCase {
    func testSettingsAreReadFromImageIOsKeys() {
        let exif = PhotoExif(properties: k1Properties)
        XCTAssertEqual(exif.body, "PENTAX K-1")
        XCTAssertEqual(exif.iso, 400)
        XCTAssertEqual(exif.exposureProgram, 3)
        XCTAssertEqual(exif.width, 7360)
        XCTAssertTrue(exif.hasSettings)
        XCTAssertEqual(exif.lines, [
            "Lens: smc PENTAX-FA 50mm F1.4",
            "Focal length: 50 mm",
            "Exposure mode: Aperture priority",
            "Aperture: f/5.6",
            "Shutter speed: 1/30 s",
            "ISO: 400",
            "Exposure compensation: -0.7 EV",
            "Metering: Multi-segment",
            "White balance: Auto",
            "Flash: didn't fire",
        ])
        XCTAssertFalse(PhotoExif().hasSettings)
        XCTAssertEqual(PhotoExif().lines, [])
    }

    func testValuesAreWrittenTheWayPhotographersSayThem() {
        XCTAssertEqual(PhotoExif.shutterText(1.0 / 250), "1/250 s")
        XCTAssertEqual(PhotoExif.shutterText(0.5), "0.5 s")
        XCTAssertEqual(PhotoExif.shutterText(2), "2 s")
        XCTAssertEqual(PhotoExif.apertureText(5.6), "f/5.6")
        XCTAssertEqual(PhotoExif.apertureText(8), "f/8")
        XCTAssertEqual(PhotoExif.evText(0.7), "+0.7 EV")
        XCTAssertEqual(PhotoExif.evText(0), "0.0 EV")
        var crop = PhotoExif()
        crop.focalLength = 35
        crop.focalLength35 = 53
        XCTAssertEqual(crop.lines, ["Focal length: 35 mm (53 mm in full-frame terms)"])
    }
}

// MARK: Inside a RAW file

final class RawFileContentsTests: XCTestCase {
    func testPreviewsAndPixelShiftFramesAreFoundInBothByteOrders() {
        for little in [true, false] {
            let contents = RawFileContents.read(fakePixelShiftPEF(little: little))
            XCTAssertEqual(contents.previews.count, 2, little ? "little-endian" : "big-endian")
            XCTAssertEqual(contents.rawFrames, 4)
            XCTAssertTrue(contents.isPixelShift)
            XCTAssertEqual(contents.largest?.width, 1920)
            XCTAssertEqual(contents.largest?.height, 1280)
            XCTAssertEqual(contents.largest?.offset, 2000)
        }
        let single = RawFileContents.read(fakePixelShiftPEF(little: true, frames: 1))
        XCTAssertEqual(single.rawFrames, 1)
        XCTAssertFalse(single.isPixelShift)
    }

    func testBrokenFilesGiveNothingAndNeverLoop() {
        XCTAssertEqual(RawFileContents.read(Data("not a photo".utf8)).previews, [])
        XCTAssertEqual(RawFileContents.read(Data()).rawFrames, 0)
        // A directory whose "next" points back to itself.
        var looped = [UInt8](repeating: 0, count: 64)
        looped[0] = 0x49; looped[1] = 0x49; looped[2] = 42; looped[4] = 8
        looped[8] = 1                       // one entry
        looped[10] = 0x06; looped[11] = 0x01 // Photometric
        looped[12] = 3; looped[14] = 1      // SHORT, one value
        looped[18] = 0x03; looped[19] = 0x80 // 32771, not raw
        looped[22] = 8                      // next directory: itself
        XCTAssertEqual(RawFileContents.read(Data(looped)).previews, [])
        // Offsets past the end of the file are ignored.
        var truncated = fakePixelShiftPEF(little: true)
        truncated.removeLast(40)
        XCTAssertEqual(RawFileContents.read(truncated).largest?.width, 160)
    }

    func testOnlyPicturesCountAsPreviews() {
        let size = RawFileContents.jpegSize(Data(fakeJPEG(width: 640, height: 427)))
        XCTAssertEqual(size?.width, 640)
        XCTAssertEqual(size?.height, 427)
        XCTAssertEqual(RawFileContents.jpegSize(Data(fakeJPEG(width: 640, height: 427, frame: 0xC2)))?.width, 640)
        // Lossless JPEG is how DNG stores sensor data, not a preview.
        XCTAssertTrue(RawFileContents.jpegSize(Data(fakeJPEG(width: 640, height: 427, frame: 0xC3))) == nil)
        XCTAssertTrue(RawFileContents.jpegSize(Data([0x00, 0x01, 0x02, 0x03, 0x04])) == nil)
    }

    func testTheFolderListsPhotosNewestFirst() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PhotoList-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let names = ["old.JPG", "new.pef", ".hidden.jpg", "notes.txt"]
        for (k, name) in names.enumerated() {
            let url = folder.appendingPathComponent(name)
            try Data([0]).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_800_000_000 + Double(k) * 60)],
                                                  ofItemAtPath: url.path)
        }
        let photos = PhotoFile.list(folder)
        XCTAssertEqual(photos.map(\.name), ["new.pef", "old.JPG"])
        XCTAssertEqual(photos.map(\.kind), ["PEF (RAW)", "JPEG"])
    }
}

// MARK: Advice and the prompt

final class PhotoAdviceTests: XCTestCase {
    private let exif = PhotoExif(properties: k1Properties)

    func testAdviceIsCheckedAgainstThePhotosOwnSettings() throws {
        let shutter = try PhotoAdvice.check(setting: "Shutter speed", value: "1/250", exif: exif).get()
        XCTAssertEqual(shutter.value, "1/250 s")
        XCTAssertEqual(shutter.was, "1/30 s")
        XCTAssertEqual(try PhotoAdvice.check(setting: "EV", value: "+0.3", exif: exif).get().value, "+0.3 EV")
        XCTAssertEqual(try PhotoAdvice.check(setting: "ISO", value: "Auto", exif: exif).get().value, "ISO Auto")
        let wb = try PhotoAdvice.check(setting: "White balance", value: "sunny", exif: exif).get()
        XCTAssertEqual(wb.value, "Daylight")
        XCTAssertEqual(wb.was, "Auto")
        XCTAssertEqual(PhotoAdvice.check(setting: "Aperture", value: "F5.6", exif: exif), .failure(.sameAsShot(setting: "Aperture")))
        XCTAssertEqual(PhotoAdvice.check(setting: "White balance", value: "AWB", exif: exif), .failure(.sameAsShot(setting: "White balance")))
        XCTAssertEqual(PhotoAdvice.check(setting: "Exposure compensation", value: "+9", exif: exif),
                       .failure(.notAValue(setting: "Exposure compensation", value: "+9")))
        XCTAssertEqual(PhotoAdvice.check(setting: "Focus", value: "near", exif: exif), .failure(.unknownSetting("Focus")))
    }

    func testThePromptCarriesSettingsReadingsAndRangesButNoFileName() {
        let alone = PhotoReviewPrompt.userText(photoInput(), inWords: false)
        XCTAssertTrue(alone.contains("Shutter speed: 1/30 s"), alone)
        XCTAssertTrue(alone.contains("Camera: PENTAX K-1"))
        XCTAssertTrue(alone.contains(PhotoReviewPrompt.readingsPicture))
        XCTAssertTrue(alone.contains("I like dark shadows"))
        XCTAssertFalse(alone.contains("connected camera"))
        XCTAssertFalse(alone.contains("Pixel Shift"))
        XCTAssertFalse(alone.contains("2026"))
        XCTAssertTrue(PhotoReviewPrompt.system(cameraLists: false).contains("as the value to use next time"))

        let connected = PhotoReviewPrompt.userText(photoInput(controls: photoControls(), rawFrames: 4), inWords: true)
        XCTAssertTrue(connected.contains(PhotoReviewPrompt.pixelShiftNote))
        XCTAssertTrue(connected.contains("- Exposure compensation: -1.0 to +0.7 (changeable)"), connected)
        XCTAssertTrue(connected.contains("- Aperture: f/4 to f/8 (not changeable in the camera's current mode)"))
        XCTAssertTrue(connected.contains(PhotoReviewReply.schemaInWords))
        XCTAssertTrue(PhotoReviewPrompt.system(cameraLists: true).contains("connected camera's list"))
    }
}

// MARK: The review

final class PhotoReviewerTests: XCTestCase {
    func testWithoutACameraTipsAreAdvice() async {
        let chat = ScriptedChat([.success(goodReview)])
        let outcome = await PhotoReviewer.ask(photoInput(), model: "test-quick", client: chat, timeout: 5)
        guard case .review(let review) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(review.summary, "Well exposed, but 1/30 s left the runner blurred.")
        XCTAssertEqual(review.suggestions.count, 2)
        XCTAssertEqual(review.suggestions[0].adviceText, "Shutter speed 1/250 s (was 1/30 s)")
        XCTAssertEqual(review.suggestions[0].priority, .stability)
        XCTAssertEqual(review.suggestions[1].adviceText, "ISO 800 (was ISO 400)")
        XCTAssertTrue(review.suggestions.allSatisfy { $0.change == nil })
        XCTAssertFalse(review.cameraConnected)
        XCTAssertTrue(review.sawPicture)
        let sent = await chat.requests
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent.first?.maxTokens, PhotoReviewPrompt.maxTokens)
        XCTAssertTrue(sent.first?.jsonSchema != nil)
        XCTAssertTrue(sent.first.map(hasJPEG) ?? false)
    }

    func testWithTheCameraConnectedApplyIsOfferedWhereItCanBe() async {
        let chat = ScriptedChat([.success(goodReview)])
        let outcome = await PhotoReviewer.ask(photoInput(controls: photoControls()), model: "test-quick", client: chat, timeout: 5)
        guard case .review(let review) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertTrue(review.cameraConnected)
        // The camera is already at 1/250, so that one stays advice.
        XCTAssertTrue(review.suggestions[0].change == nil)
        XCTAssertTrue(review.suggestions[0].note?.hasPrefix("Apply isn't offered") ?? false, review.suggestions[0].note ?? "")
        XCTAssertEqual(review.suggestions[1].change?.option.value, 800)
        XCTAssertEqual(review.suggestions[1].change?.code, 0xD01E)
    }

    func testANumberFromNowhereGetsOneMoreTry() async {
        let chat = ScriptedChat([.success(madeUpReview), .success(goodReview)])
        let outcome = await PhotoReviewer.ask(photoInput(), model: "test-quick", client: chat, timeout: 5)
        guard case .review(let review) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(review.suggestions.count, 2)
        let sent = await chat.requests
        XCTAssertEqual(sent.count, 2)
        XCTAssertTrue(sent.last?.messages.last?.text.contains("47") ?? false)
    }

    func testOnTheLastTryWhatPassesIsKept() async {
        let chat = ScriptedChat([.success(halfGoodReview), .success(halfGoodReview)])
        let outcome = await PhotoReviewer.ask(photoInput(), model: "test-quick", client: chat, timeout: 5)
        guard case .review(let review) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(review.summary, "Good light on the face.")
        XCTAssertEqual(review.suggestions.map(\.tip), ["Step left to clear the pole"])
        XCTAssertTrue(review.suggestions[0].adviceText == nil)
    }

    func testRefusalsDropThePictureAndBadRepliesMeanNoReview() async {
        let refused = ScriptedChat([.failure(.http(status: 400, message: "no images")), .success(goodReview)])
        guard case .review(let review) = await PhotoReviewer.ask(photoInput(), model: "test-quick", client: refused, timeout: 5) else {
            return XCTFail("no review after the picture was dropped")
        }
        XCTAssertFalse(review.sawPicture)
        let sent = await refused.requests
        XCTAssertTrue(hasJPEG(sent[0]) && !hasJPEG(sent[1]))

        // Two unusable replies: worth asking again, which the app does by itself.
        let bad = ScriptedChat([.success("Looks nice."), .success(madeUpReview)])
        guard case .tryAgain(let why) = await PhotoReviewer.ask(photoInput(), model: "test-quick", client: bad, timeout: 5) else {
            return XCTFail("a review from two bad replies")
        }
        XCTAssertTrue(why.hasPrefix("No usable review"), why)
        guard case .unavailable = await PhotoReviewer.ask(photoInput(), model: " ", client: bad, timeout: 5) else {
            return XCTFail("a review with no model")
        }
    }

    func testServerProblemsAreAskedAgainButSetupProblemsAreNot() async {
        let down = ScriptedChat([.failure(.http(status: 503, message: "busy"))])
        guard case .tryAgain = await PhotoReviewer.ask(photoInput(), model: "test-think", client: down, timeout: 5) else {
            return XCTFail("a busy server should be asked again")
        }
        let wrongKey = ScriptedChat([.failure(.http(status: 401, message: "bad key"))])
        guard case .unavailable = await PhotoReviewer.ask(photoInput(), model: "test-think", client: wrongKey, timeout: 5) else {
            return XCTFail("a wrong key won't fix itself")
        }
        XCTAssertTrue(PhotoReviewer.isWorthRetrying(.timedOut))
        XCTAssertTrue(PhotoReviewer.isWorthRetrying(.unreachable("connection lost")))
        XCTAssertTrue(PhotoReviewer.isWorthRetrying(.http(status: 429, message: "")))
        XCTAssertFalse(PhotoReviewer.isWorthRetrying(.http(status: 404, message: "no such model")))
        XCTAssertFalse(PhotoReviewer.isWorthRetrying(.cancelled))
    }

    func testTheNewKindsOfPhotographyReachThePrompt() {
        XCTAssertEqual(ShootingMode.firstRow.count + ShootingMode.secondRow.count, ShootingMode.allCases.count)
        XCTAssertEqual(ShootingMode.firstRow.count, ShootingMode.secondRow.count)
        XCTAssertEqual(ShootingMode.secondRow.map(\.name), ["Sports", "Street", "B&W", "Wildlife", "Studio"])
        var input = photoInput()
        input.mode = .wildlife
        XCTAssertTrue(PhotoReviewPrompt.userText(input, inWords: false).contains("Shooting: wildlife"))
        input.mode = .blackAndWhite
        XCTAssertTrue(PhotoReviewPrompt.userText(input, inWords: false).contains("Shooting: black and white"))
        XCTAssertEqual(PhotoReviewReply.maxTips, 5)
        XCTAssertTrue(PhotoReviewPrompt.system(cameraLists: false).contains("up to five tips"))
    }

    func testReviewsAreSavedPerPhotoWithTheirRatings() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PhotoReviews-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = PhotoReviewStore(folder: folder)
        let modified = Date(timeIntervalSince1970: 1_800_000_000)
        let suggestion = PhotoSuggestion(tip: "Use 1/250 s", reason: "Blur", priority: .stability,
                                         setting: .shutter, value: "1/250 s", was: "1/30 s")
        let review = PhotoReview(at: modified, mode: .general, summary: "Blurred.", suggestions: [suggestion],
                                 model: "test-quick", seconds: 1.5, sawPicture: true, cameraConnected: false)
        let record = PhotoReviewRecord(path: "/photos/a.pef", fileSize: 100, modified: modified, review: review,
                                       useful: true, applied: [suggestion.id])
        try store.save(record)
        XCTAssertEqual(store.load(path: "/photos/a.pef", size: 100, modified: modified), record)
        XCTAssertTrue(store.load(path: "/photos/a.pef", size: 101, modified: modified) == nil)
        var old = record
        old.promptVersion = 0
        old.path = "/photos/b.pef"
        try store.save(old)
        XCTAssertTrue(store.load(path: "/photos/b.pef", size: 100, modified: modified) == nil)
    }
}
