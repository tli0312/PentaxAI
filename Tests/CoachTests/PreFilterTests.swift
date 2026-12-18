import Coach
import CoreGraphics
import Foundation
import ImageIO
import ManualIndex
import Vision

// MARK: Made-up frames, signatures and eyes

/// A grey RGBA frame from `value(x, y)`.
private func greyFrame(width: Int, height: Int, _ value: (Int, Int) -> UInt8) -> [UInt8] {
    var out = [UInt8](repeating: 255, count: width * height * 4)
    for y in 0..<height {
        for x in 0..<width {
            let v = value(x, y)
            let i = (y * width + x) * 4
            out[i] = v
            out[i + 1] = v
            out[i + 2] = v
        }
    }
    return out
}

/// Fine texture everywhere, like grass or fabric in focus.
private func texture(_ x: Int, _ y: Int) -> UInt8 {
    UInt8(truncatingIfNeeded: (x &* 37) ^ (y &* 91) ^ ((x &* y) &* 13))
}

/// The same texture through a 5 × 5 box blur: out of focus.
private func blurredTexture(width: Int, height: Int) -> [UInt8] {
    greyFrame(width: width, height: height) { x, y in
        var sum = 0, count = 0
        for dy in -2...2 {
            for dx in -2...2 {
                let xx = min(max(x + dx, 0), width - 1), yy = min(max(y + dy, 0), height - 1)
                sum += Int(texture(xx, yy))
                count += 1
            }
        }
        return UInt8(sum / count)
    }
}

private func signature(_ value: Double) -> FrameSignature {
    FrameSignature(blocks: Array(repeating: value, count: FrameSignature.columns * FrameSignature.rows))
}

private func steadyReadings(highlights: Double = 0.02) -> LiveReadings {
    LiveReadings(width: 720, height: 480, highlightsClipped: highlights, topThirdClipped: 0, redClipped: highlights,
                 greenClipped: highlights, blueClipped: highlights, shadowsClipped: 0, meanBrightness: 120,
                 darkEnd: 10, brightEnd: 250, focusCoverage: 0.05, focusCells: [0, 0, 0, 0, 0.15, 0, 0, 0, 0],
                 motion: 0)
}

/// An eye outline: eight points round an ellipse `width` wide and `height`
/// tall, centred on (cx, cy), turned by `degrees`.
private func eye(_ cx: Double, _ cy: Double, width: Double, height: Double, degrees: Double = 0) -> [EyePoint] {
    let turn = degrees * .pi / 180
    return (0..<8).map { i in
        let a = Double(i) * .pi / 4
        let x = cos(a) * width / 2, y = sin(a) * height / 2
        return EyePoint(cx + x * cos(turn) - y * sin(turn), cy + x * sin(turn) + y * cos(turn))
    }
}

private func face(open: Bool, width: Double = 200, yaw: Double? = 0, degrees: Double = 0) -> FaceEyes {
    let h = open ? 10.0 : 2.0
    return FaceEyes(faceWidth: width, yaw: yaw,
                    leftEye: eye(100, 200, width: 30, height: h, degrees: degrees),
                    rightEye: eye(160, 200, width: 30, height: h, degrees: degrees))
}

// MARK: Tests

final class PreFilterTests: XCTestCase {
    func testSharpnessDropsWhenTheFrameIsBlurred() {
        let w = 120, h = 80
        let (sharp, _) = LiveAnalysis.analyse(rgba: greyFrame(width: w, height: h, texture), width: w, height: h, previous: nil)
        let (soft, _) = LiveAnalysis.analyse(rgba: blurredTexture(width: w, height: h), width: w, height: h, previous: nil)
        let (flat, _) = LiveAnalysis.analyse(rgba: greyFrame(width: w, height: h) { _, _ in 128 }, width: w, height: h, previous: nil)
        guard let a = sharp.sharpness, let b = soft.sharpness, let c = flat.sharpness else {
            return XCTFail("no sharpness score")
        }
        XCTAssertTrue(b < a * 0.5, "blurred \(b) against sharp \(a)")
        XCTAssertEqual(c, 0)
        // Only compared, so a blurred frame of the same scene reads as soft.
        XCTAssertEqual(SharpnessJudge.judge(b, against: [a, a, a], minCompare: 1), .soft(share: b / a))
        XCTAssertEqual(SharpnessJudge.judge(c, against: [c, c], minCompare: 1), .flat)
    }

    func testSharpnessIsJudgedAgainstRecentFramesOfTheSameScene() {
        var t = SharpnessTracker()
        let scene = signature(100)
        for _ in 0..<4 { XCTAssertEqual(t.add(1000, signature: scene), .learning) }
        XCTAssertEqual(t.add(1000, signature: scene), .sharp(share: 1))
        XCTAssertEqual(t.add(400, signature: scene), .soft(share: 0.4))
        XCTAssertEqual(t.add(700, signature: scene), .softer(share: 0.7))
        // A small shift is the same scene; a new view starts the comparison again.
        XCTAssertEqual(t.add(1000, signature: signature(103)), .sharp(share: 1))
        XCTAssertEqual(t.add(1000, signature: signature(180)), .learning)
        XCTAssertEqual(t.scores.count, 1)
        var dark = SharpnessTracker()
        XCTAssertEqual(dark.add(5, signature: scene), .flat)
        let badge = PreFilter.sharpnessBadge(.soft(share: 0.4), compared: .recentFrames)
        XCTAssertEqual(badge?.text, "Soft: 40% of the detail of the sharpest recent frames")
        XCTAssertEqual(badge?.tone, .caution)
    }

    func testTheSameViewMakesNoNewAutomaticCall() {
        var s = CoachScheduler()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let r = steadyReadings()
        let first = signature(100)
        s.observe(r, at: t0)
        XCTAssertFalse(s.sameAsLastAsk(r, signature: first, settings: "a", mode: .general), "no tip yet")
        XCTAssertTrue(s.shouldAsk(r, signature: first, settings: "a", mode: .general, at: t0.addingTimeInterval(2.1)))
        s.asked(r, signature: first, settings: "a", mode: .general, at: t0.addingTimeInterval(2.1))
        // JPEG flicker and a slight sway: still the same view, so no call.
        let nearly = signature(102)
        XCTAssertTrue(s.sameAsLastAsk(r, signature: nearly, settings: "a", mode: .general))
        XCTAssertFalse(s.shouldAsk(r, signature: nearly, settings: "a", mode: .general, at: t0.addingTimeInterval(60)))
        // Turned to a new view whose readings happen to look alike: a call.
        let elsewhere = signature(112)
        XCTAssertFalse(s.sameAsLastAsk(r, signature: elsewhere, settings: "a", mode: .general))
        XCTAssertTrue(s.shouldAsk(r, signature: elsewhere, settings: "a", mode: .general, at: t0.addingTimeInterval(60)))
        XCTAssertEqual(PreFilter.changeBadge(sameAsLastTip: true, autoTips: true)?.text,
                       "Same view as the last tip: no new AI call")
        XCTAssertNil(PreFilter.changeBadge(sameAsLastTip: false, autoTips: true))
    }

    func testEyesAreJudgedFromTheShapeOfTheLandmarks() {
        XCTAssertTrue(abs((EyeCheck.openness(eye(0, 0, width: 30, height: 10)) ?? 0) - 1.0 / 3) < 0.01)
        XCTAssertEqual(EyeCheck.isClosed(face(open: true)), false)
        XCTAssertEqual(EyeCheck.isClosed(face(open: false)), true)
        // A tilted head reads the same.
        XCTAssertEqual(EyeCheck.isClosed(face(open: false, degrees: 25)), true)
        XCTAssertEqual(EyeCheck.isClosed(face(open: true, degrees: -25)), false)
        // Turned away or too small: not judged.
        XCTAssertNil(EyeCheck.isClosed(face(open: false, yaw: 0.8)))
        XCTAssertNil(EyeCheck.isClosed(face(open: false, width: 30)))
        XCTAssertNil(EyeCheck.isClosed(FaceEyes(faceWidth: 200, yaw: nil, leftEye: [], rightEye: [])))
        let reading = EyeCheck.read([face(open: true), face(open: false), face(open: false, yaw: 0.8)])
        XCTAssertEqual(reading, EyeReading(faces: 3, judged: 2, closed: 1))
        XCTAssertEqual(PreFilter.eyesBadge(reading)?.text, "Eyes look closed: 1 of 2 faces")
        XCTAssertEqual(PreFilter.eyesBadge(EyeReading(faces: 1, judged: 1, closed: 0))?.text, "Eyes open")
        XCTAssertEqual(PreFilter.eyesBadge(EyeReading(faces: 1, judged: 0, closed: 0))?.tone, .info)
        XCTAssertNil(PreFilter.eyesBadge(EyeReading(faces: 0, judged: 0, closed: 0)))
        XCTAssertFalse(EyeCheck.checks(.landscape))
        XCTAssertTrue(EyeCheck.checks(.portrait))
    }

    func testTheFaceLandmarksRequestIsPinned() {
        XCTAssertEqual(FaceEyesDetector.revision, VNDetectFaceLandmarksRequestRevision3)
    }

    /// Runs on your own sample photos, if you point it at them: a folder
    /// with `open` and `closed` subfolders of photos of faces looking at the
    /// camera. `PENTAXAI_FACE_SAMPLES=~/Pictures/Faces swift run PentaxAITests`.
    /// Without it, the test says so and passes.
    func testSampleFacesIfGiven() {
        guard let path = ProcessInfo.processInfo.environment["PENTAXAI_FACE_SAMPLES"], !path.isEmpty else {
            print("  (no sample faces: set PENTAXAI_FACE_SAMPLES to a folder with open/ and closed/ photos to run this)")
            return
        }
        let root = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        var checked = 0
        for (folder, closed) in [("open", false), ("closed", true)] {
            let dir = root.appendingPathComponent(folder, isDirectory: true)
            let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1600,
            ]
            for url in files.sorted(by: { $0.path < $1.path }) where !url.lastPathComponent.hasPrefix(".") {
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { continue }
                let faces = FaceEyesDetector.detect(image)
                let reading = EyeCheck.read(faces)
                let shapes = faces.map { f -> String in
                    let eyes: [Double?] = [EyeCheck.openness(f.leftEye), EyeCheck.openness(f.rightEye)]
                    return eyes.map { e in e.map { String(format: "%.2f", $0) } ?? "-" }.joined(separator: "/")
                }
                print("  \(folder)/\(url.lastPathComponent): \(reading.faces) faces, \(reading.judged) judged, \(reading.closed) closed; eye shapes \(shapes)")
                checked += 1
                XCTAssertTrue(reading.judged > 0, "\(folder)/\(url.lastPathComponent): no face judged")
                if closed {
                    XCTAssertTrue(reading.closed > 0, "\(folder)/\(url.lastPathComponent): eyes read as open")
                } else {
                    XCTAssertEqual(reading.closed, 0, "\(folder)/\(url.lastPathComponent): eyes read as closed")
                }
            }
        }
        XCTAssertTrue(checked > 0, "no photos in \(root.path)/open or /closed")
    }

    func testPhotoReviewComparesOnlyNearbyPhotosOfTheSameScene() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        // Newest first, a minute apart, but the third one is from two hours earlier.
        let photos = (0..<8).map { i in
            PhotoFile(url: URL(fileURLWithPath: "/tmp/IMGP\(1000 - i).PEF"),
                      modified: i == 2 ? t0.addingTimeInterval(-7200) : t0.addingTimeInterval(Double(-60 * i)), size: 1)
        }
        XCTAssertEqual(PhotoSharpness.nearby(photos, around: photos[4].url).map(\.url),
                       [1, 3, 5, 6, 7].map { photos[$0].url })
        XCTAssertEqual(PhotoSharpness.nearby(photos, around: URL(fileURLWithPath: "/tmp/other.jpg")), [])
        let scene = signature(100)
        let verdict = PhotoSharpness.judge(score: 450, signature: scene,
                                           nearby: [(1000, scene), (900, signature(101)), (3000, signature(160))])
        XCTAssertEqual(verdict, .soft(share: 0.45), "the photo of another scene doesn't set the bar")
        XCTAssertEqual(PhotoSharpness.judge(score: 450, signature: scene, nearby: [(3000, signature(160))]), .learning)
        XCTAssertEqual(PreFilter.sharpnessBadge(.learning, compared: .nearbyPhotos)?.text,
                       "Sharpness: no similar photo nearby to compare")
    }

    func testClippingSaysWhatItWasMeasuredOnButThePromptIsUnchanged() {
        var r = steadyReadings(highlights: 0.05)
        r.sharpness = 1234.5
        r.tiltDegrees = 3
        let warnings = CoachWarnings.make(r, mode: .landscape)
        guard let highlights = warnings.first(where: { $0.kind == .highlights }),
              let tilt = warnings.first(where: { $0.kind == .tilt }) else { return XCTFail("missing warnings") }
        XCTAssertEqual(highlights.text, "Highlights clipping: 5.0% of the frame")
        XCTAssertEqual(PreFilter.screenText(highlights, source: .liveView),
                       "Highlights clipping: 5.0% of the frame (in the live view JPEG)")
        XCTAssertTrue(PreFilter.screenText(highlights, source: .rawPreview).hasSuffix("(in the JPEG preview; the RAW keeps more)"))
        XCTAssertEqual(PreFilter.screenText(tilt, source: .liveView), tilt.text)
        // Sharpness is never in the lines the model gets.
        XCTAssertFalse(CoachText.lines(r, mode: .landscape).joined().contains("1234"))
        XCTAssertFalse(CoachText.lines(r, mode: .landscape).joined().contains("JPEG"))
    }
}

/// A K-1 in aperture priority, as in the coach's tests: exposure
/// compensation, shutter, ISO and white balance change; aperture is set on
/// the camera's dial in this mode.
private func avControls() -> [CoachControl] {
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
    if let wb = CoachControl.whiteBalance(current: 2, allowed: [2, 4, 6, 0x8010], writable: true) { out.append(wb) }
    return out
}

final class SettingsApplyTests: XCTestCase {
    private func offer(_ key: CameraSetting.Key, _ changeTo: String) -> SettingsApply.Offer {
        SettingsApply.offer(for: SettingsFinding(key: key, now: "", changeTo: changeTo, why: "", mustChange: true),
                            controls: avControls())
    }

    private func value(_ offer: SettingsApply.Offer) -> Int64? {
        if case .apply(let change) = offer { return change.option.value }
        return nil
    }

    func testFindingsTheCameraCanTakeGetApply() {
        XCTAssertEqual(value(offer(.exposureComp, "−0.7 EV")), -7)
        XCTAssertEqual(value(offer(.shutter, "1/125 or slower")), 2)
        XCTAssertEqual(value(offer(.iso, "ISO 800")), 800)
        XCTAssertEqual(value(offer(.iso, "Auto")), 0)
        XCTAssertEqual(value(offer(.whiteBalance, "Daylight")), 4)
        if case .apply(let change) = offer(.exposureComp, "-0.7") {
            XCTAssertEqual(change.title, "Exposure compensation −0.7 EV")
            XCTAssertEqual(change.from, "±0.0")
        } else {
            XCTFail("no Apply for exposure compensation")
        }
    }

    func testOtherFindingsKeepTheirManualSteps() {
        XCTAssertEqual(offer(.drive, "Single frame"), .manualOnly)
        XCTAssertEqual(offer(.afArea, "Zone Select"), .manualOnly)
        XCTAssertEqual(offer(.shakeReduction, "Off"), .manualOnly)
        XCTAssertEqual(offer(.lens, "A wider lens"), .manualOnly)
        // One of the five, but not something the camera takes now.
        XCTAssertEqual(offer(.aperture, "f/8"), .cannot(.notChangeable(setting: "Aperture")))
        XCTAssertEqual(offer(.iso, "ISO 3200"), .cannot(.notOnList(setting: "ISO", value: "ISO 3200")))
        XCTAssertEqual(offer(.exposureComp, "0 EV"), .cannot(.sameAsNow(setting: "Exposure compensation")))
        XCTAssertEqual(offer(.whiteBalance, "Manual, measured off a grey card"),
                       .cannot(.notOnList(setting: "White balance", value: "Manual, measured off a grey card")))
        XCTAssertNil(SettingsApply.controlKey(for: .whiteBalanceAdjust))
        XCTAssertNil(SettingsApply.controlKey(for: .exposureMode))
    }
}

/// Coach Now kept giving the tip it gave before after the camera turned to a
/// new scene whose readings looked alike. The prompt now says whether the
/// view is the same as for the last tip, from the frames themselves.
final class CoachViewTests: XCTestCase {
    private func input(_ view: ViewSinceLastTip?) -> CoachInput {
        CoachInput(body: "PENTAX K-1", mode: .general, readings: steadyReadings(), settings: [], controls: [],
                   recentTips: ["Sky is clipping, try -0.7 EV"], view: view)
    }

    func testTheViewIsComparedFrameToFrame() {
        XCTAssertNil(ViewSinceLastTip.between(signature(100), lastTip: nil))
        XCTAssertNil(ViewSinceLastTip.between(nil, lastTip: signature(100)))
        XCTAssertEqual(ViewSinceLastTip.between(signature(102), lastTip: signature(100)), .same)
        XCTAssertEqual(ViewSinceLastTip.between(signature(106), lastTip: signature(100)), .changed)
        // Lower than the auto tips' limit: a view auto tips still call the
        // same can be new for the prompt.
        XCTAssertTrue(ViewSinceLastTip.bar < CoachScheduler().newView)
        XCTAssertEqual(ViewSinceLastTip.between(signature(106), lastTip: signature(100), newView: 0.1), .same)
    }

    func testOnlyThisViewsTipsGoWithIt() {
        var memory = CoachTipMemory()
        XCTAssertNil(memory.view(now: signature(100)))
        XCTAssertEqual(memory.recentTips(now: signature(100)), [])
        memory.add("Sky is clipping, try -0.7 EV", signature: signature(40))
        memory.add("Level the horizon", signature: signature(100))
        memory.add("Level the horizon", signature: signature(101))
        memory.add("Level the horizon", signature: signature(100))
        // The same view: its tip once, and not the tip about the view before.
        XCTAssertEqual(memory.view(now: signature(101)), .same)
        XCTAssertEqual(memory.recentTips(now: signature(101)), ["Level the horizon"])
        // A new view: no last tips at all.
        XCTAssertEqual(memory.view(now: signature(160)), .changed)
        XCTAssertEqual(memory.recentTips(now: signature(160)), [])
        // Back on a view whose tips came before another view's: none either.
        XCTAssertEqual(memory.recentTips(now: signature(40)), [])
        memory.reset()
        XCTAssertNil(memory.view(now: signature(100)))
    }

    func testThePromptSaysWhenTheViewChanged() {
        let changed = CoachPrompt.userText(input(.changed), inWords: false)
        XCTAssertTrue(changed.contains("now points at a different view"))
        XCTAssertFalse(changed.contains("Your last tips"))
        let same = CoachPrompt.userText(input(.same), inWords: false)
        XCTAssertTrue(same.contains("the same view as for your last tip"))
        XCTAssertTrue(same.contains("Your last tips on this view, newest first (the first is on screen now):"))
        let first = CoachPrompt.userText(input(nil), inWords: false)
        XCTAssertFalse(first.contains("The view:"))
        XCTAssertTrue(CoachPrompt.system.contains("On the same view, be consistent"))
        XCTAssertTrue(CoachPrompt.system.contains("you get no last tips"))
        XCTAssertEqual(CoachPrompt.version, 5)
    }
}
