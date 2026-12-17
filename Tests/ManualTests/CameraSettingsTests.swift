import AIClient
import Foundation
import ManualIndex
import PTPKit

// The connected camera's settings beside an answer, without a camera: names
// for the codes the camera sends, which settings a question is about, what
// the model is given, and the check on its note about the camera.

/// A K-1-sized status block with the given fields set (little-endian UINT32s).
/// Also used by the Settings Check tests.
func statusBlock(_ fields: [Int: UInt32]) -> PentaxConditions {
    var bytes = [UInt8](repeating: 0, count: 576)
    for (offset, value) in fields {
        for i in 0..<4 { bytes[offset + i] = UInt8(truncatingIfNeeded: value >> (8 * UInt32(i))) }
    }
    return try! PentaxConditions(bytes)
}

/// The K-1 in M at f/8, 1/125, Auto ISO, -0.3 EV, manual focus, single
/// frame, RAW as DNG, with the D FA 24-70mm at 35 mm and Shake Reduction on.
let k1Fields: [Int: UInt32] = [
    184: 8, 196: 0, 120: 0, 124: 7, 128: 7, 192: 0, 200: 3, 228: 1, 280: 80, 284: 10,
    288: UInt32(bitPattern: -3), 292: 10, 312: 400, 492: 1, 524: 1, 144: 1, 148: 0, 164: 0,
    112: 100, 116: 6400, 404: 8, 416: 62, 420: 350, 424: 10, 328: 28, 332: 10, 336: 220, 340: 10,
]

func k1Snapshot(properties: [UInt16: Int64] = [0x5005: 2, 0x500A: 0x8001, 0x500B: 1]) -> CameraSnapshot {
    let block = statusBlock(k1Fields)
    let exposure = [ExposureReading(key: .aperture, label: "f/8"), ExposureReading(key: .shutter, label: "1/125"),
                    ExposureReading(key: .iso, label: "ISO Auto"), ExposureReading(key: .exposureComp, label: "-0.3")]
    return CameraSnapshot.make(body: "K-1", exposure: exposure, conditions: block, properties: properties,
                               readAt: Date(timeIntervalSince1970: 1_800_000_000))
}

private let excerpts = [
    ManualHit(id: 1, fileName: "K-1 k-1.pdf", body: "K-1", page: 60, printed: 58, heading: "Focus Mode",
              text: "Focus Mode. Set the focus mode switch to AF or MF."),
    ManualHit(id: 2, fileName: "K-1 k-1.pdf", body: "K-1", page: 61, printed: 59, heading: "Selecting the AF Mode",
              text: "Choose AF.S or AF.C in the control panel."),
]

final class CameraSettingsTests: XCTestCase {
    func testSettingsGetNamesFromTheStandardAndTheStatusBlock() {
        let snapshot = k1Snapshot()
        func value(_ key: CameraSetting.Key) -> String? { snapshot.setting(key)?.value }
        XCTAssertEqual(snapshot.settings.map(\.key),
                       [.exposureMode, .aperture, .shutter, .iso, .exposureComp, .whiteBalance, .whiteBalanceAdjust, .focus,
                        .afArea, .metering, .shakeReduction, .drive, .bracketing, .fileFormat, .customImage, .colorSpace,
                        .flashMode, .flashComp, .autoISO, .lens, .focalLength, .lensApertures])
        XCTAssertEqual(value(.exposureMode), "M (manual)")
        XCTAssertEqual(value(.aperture), "f/8")
        XCTAssertEqual(value(.shutter), "1/125")
        // The control's "Auto" wins over the ISO the status block says the camera is choosing.
        XCTAssertEqual(value(.iso), "ISO Auto")
        XCTAssertEqual(value(.exposureComp), "-0.3 EV")
        XCTAssertEqual(value(.whiteBalance), "Auto (AWB)")
        XCTAssertEqual(value(.focus), "Manual focus (MF)")
        XCTAssertEqual(snapshot.setting(.focus)?.source, "status block 196 = 0, property 0x500A = 0x8001")
        XCTAssertEqual(value(.drive), "Single frame or self-timer")
        XCTAssertEqual(value(.fileFormat), "RAW (DNG)")
        // The K-1's status block names the metering; the standard property's "Average" isn't used.
        XCTAssertEqual(value(.metering), "Multi-segment")
        XCTAssertEqual(snapshot.setting(.metering)?.source, "status block 192 = 0, property 0x500B = 0x0001")
        XCTAssertEqual(value(.lens), "HD PENTAX-D FA 24-70mm F2.8 ED SDM WR")
        XCTAssertEqual(value(.focalLength), "35 mm")
        XCTAssertEqual(value(.lensApertures), "f/2.8 to f/22")
        XCTAssertEqual(value(.shakeReduction), "On")
        // The AF area codes aren't mapped yet, so that one stays out of the answers.
        XCTAssertEqual(value(.afArea), "Camera code 3")
        XCTAssertEqual(snapshot.known.count, snapshot.settings.count - 1)
        XCTAssertTrue(snapshot.setting(.jpegQuality) == nil, "no JPEG settings while shooting RAW only")

        // Without the standard properties or the controls: the status block
        // alone, and codes with no known name are marked as such.
        let bare = CameraSnapshot.make(body: "K-1", exposure: [],
                                       conditions: statusBlock([184: 2, 196: 1, 120: 3, 280: 56, 284: 10, 292: 10, 312: 400, 492: 5]),
                                       properties: [:], readAt: Date())
        XCTAssertEqual(bare.setting(.exposureMode)?.value, "Camera code 2")
        XCTAssertEqual(bare.setting(.exposureMode)?.known, false)
        XCTAssertEqual(bare.setting(.whiteBalance)?.value, "Cloudy")
        XCTAssertEqual(bare.setting(.aperture)?.value, "f/5.6")
        XCTAssertEqual(bare.setting(.iso)?.value, "ISO 400")
        XCTAssertEqual(bare.setting(.exposureComp)?.value, "±0.0 EV")
        XCTAssertEqual(bare.setting(.focus)?.value, "Autofocus, AF.S (single)")
        XCTAssertEqual(bare.setting(.drive)?.value, "Continuous shooting")
        XCTAssertTrue(bare.setting(.shutter) == nil)

        // On a body whose status block isn't mapped, the standard exposure
        // program names the mode, a Pentax-only white balance value stays a
        // code, and AF is just AF.
        let av = CameraSnapshot.make(body: "KP", exposure: [], conditions: statusBlock([184: 2, 196: 1, 404: 8, 416: 62]),
                                     properties: [0x500E: 3, 0x5005: 0x8003], readAt: Date())
        XCTAssertEqual(av.setting(.exposureMode)?.value, "Av (aperture priority)")
        XCTAssertEqual(av.setting(.whiteBalance)?.value, "Camera code 0x8003")
        XCTAssertEqual(av.setting(.whiteBalance)?.known, false)
        XCTAssertEqual(av.setting(.focus)?.value, "Autofocus (AF)")
        XCTAssertTrue(av.setting(.lens) == nil)
    }

    func testTheK1StatusBlockGivesMoreSettings() {
        var fields = k1Fields
        fields[184] = 13
        fields[196] = 2
        fields[120] = 17
        fields[124] = 9
        fields[128] = 8
        fields[192] = 2
        fields[80] = 1
        fields[84] = 7
        fields[88] = 10
        fields[92] = 3
        fields[524] = 2
        fields[136] = 0
        fields[140] = 1
        fields[148] = 8
        fields[164] = 1
        fields[44] = 2
        fields[48] = UInt32(bitPattern: -179)
        let snapshot = CameraSnapshot.make(body: "K-1 Mark II", exposure: [], conditions: statusBlock(fields),
                                           properties: [0x500B: 2], readAt: Date())
        func value(_ key: CameraSetting.Key) -> String? { snapshot.setting(key)?.value }
        XCTAssertEqual(value(.exposureMode), "TAv (shutter and aperture priority)")
        XCTAssertEqual(value(.focus), "Autofocus, AF.C (continuous)")
        XCTAssertEqual(value(.whiteBalance), "Multi Auto WB")
        XCTAssertEqual(value(.whiteBalanceAdjust), "G2 (green), A1 (amber)")
        XCTAssertEqual(value(.metering), "Spot")
        XCTAssertEqual(value(.bracketing), "On, 3 frames, 0.7 EV apart")
        XCTAssertEqual(value(.fileFormat), "RAW+JPEG, RAW as DNG")
        XCTAssertEqual(value(.jpegQuality), "Better (2 stars)")
        XCTAssertEqual(value(.jpegSize), "L (36 MP)")
        XCTAssertEqual(value(.customImage), "Bleach Bypass")
        XCTAssertEqual(value(.colorSpace), "AdobeRGB")
        XCTAssertEqual(value(.flashMode), "Slow-speed Sync")
        XCTAssertEqual(value(.flashComp), "-0.7 EV")
        XCTAssertEqual(value(.autoISO), "ISO 100 to ISO 6400")
        XCTAssertEqual(snapshot.setting(.shakeReduction)?.source, "status block 228 = 1")

        // A pair that several lenses report says so; an unknown pair stays a code.
        fields[404] = 3
        fields[416] = 44
        let sigma = CameraSnapshot.make(body: "K-1", exposure: [], conditions: statusBlock(fields), properties: [:], readAt: Date())
        XCTAssertTrue(sigma.setting(.lens)?.value.hasSuffix("(or another lens that reports the same code)") == true)
        fields[416] = 999
        let unknown = CameraSnapshot.make(body: "K-1", exposure: [], conditions: statusBlock(fields), properties: [:], readAt: Date())
        XCTAssertEqual(unknown.setting(.lens)?.value, "Lens code 3 999")
        XCTAssertEqual(unknown.setting(.lens)?.known, false)
        XCTAssertFalse(unknown.promptText(for: "q").contains("Lens:"))
    }

    func testStatusBlockChangesShowWhereASettingLives() {
        let before = statusBlock(k1Fields).raw
        var fields = k1Fields
        fields[228] = 0
        fields[312] = 800
        fields[24] = 3
        let after = statusBlock(fields).raw
        // ISO under Auto ISO and the camera's state change by themselves, so they're left out.
        XCTAssertEqual(PentaxStatusBlock.changes(from: before, to: after), [PentaxStatusBlock.Change(offset: 228, old: 1, new: 0)])
        XCTAssertEqual(PentaxStatusBlock.changes(from: before, to: after).first?.text, "228: 1 → 0")
        XCTAssertTrue(PentaxStatusBlock.changes(from: before, to: Array(after.prefix(560))).isEmpty)
        XCTAssertEqual(k1Snapshot().statusBlock.count, 576)
        XCTAssertTrue(PentaxStatusBlock.isMapped(body: "K-1"))
        XCTAssertTrue(PentaxStatusBlock.isMapped(body: "K-1 Mark II"))
        XCTAssertFalse(PentaxStatusBlock.isMapped(body: "KP"))
        XCTAssertFalse(PentaxStatusBlock.isMapped(body: "K-3 Mark III"))
    }

    func testQuestionsPickTheirSettings() {
        let snapshot = k1Snapshot()
        func keys(_ question: String) -> [CameraSetting.Key] { snapshot.relevant(to: question).map(\.key) }
        XCTAssertEqual(keys("How do I change the white balance?"), [.whiteBalance, .whiteBalanceAdjust])
        XCTAssertEqual(keys("Why won't AF.C track birds?"), [.focus])
        XCTAssertEqual(keys("How do I set Auto ISO limits?"), [.iso, .autoISO])
        XCTAssertEqual(keys("How do I shoot RAW+JPEG?"), [.fileFormat])
        XCTAssertEqual(keys("How do I set exposure compensation in Av mode?"), [.exposureMode, .exposureComp])
        // Whole words only: "every" isn't EV and "after" isn't AF.
        XCTAssertEqual(keys("What does every button do after reset?"), [])
        XCTAssertEqual(keys("How do I turn on Astrotracer?"), [.exposureMode, .shakeReduction, .focalLength])
        XCTAssertEqual(keys("Should I turn off Shake Reduction on a tripod?"), [.shakeReduction])
        XCTAssertEqual(keys("What is the widest aperture of this lens?"), [.aperture, .lens, .lensApertures])
    }

    func testPromptCarriesOnlyKnownSettingsForTheSameCamera() {
        let snapshot = k1Snapshot()
        let text = ManualPrompt.messages(question: "How do I change the white balance?", body: "K-1", sources: excerpts,
                                         camera: snapshot, inWords: false).last?.text ?? ""
        XCTAssertTrue(text.contains("The owner's K-1 is set like this right now (read over USB):"))
        XCTAssertTrue(text.contains("- White balance: Auto (AWB) (the question is about this)"))
        XCTAssertTrue(text.contains("- Focus: Manual focus (MF)\n"))
        XCTAssertTrue(text.contains("- Lens: HD PENTAX-D FA 24-70mm F2.8 ED SDM WR\n"))
        XCTAssertTrue(text.contains("- Shake Reduction: On\n"))
        XCTAssertFalse(text.contains("AF area"))
        XCTAssertFalse(text.contains("Average"))
        XCTAssertFalse(text.contains("0x"))
        XCTAssertFalse(text.contains("status block"))
        // Settings come before the question, the excerpts after it.
        let settingsAt = text.range(of: "set like this")?.lowerBound
        let questionAt = text.range(of: "Question:")?.lowerBound
        XCTAssertTrue(settingsAt != nil && questionAt != nil && settingsAt! < questionAt!)

        // A question about another camera gets no K-1 settings; "All manuals" does.
        let kp = ManualPrompt.messages(question: "q", body: "KP", sources: excerpts, camera: snapshot, inWords: false)
        XCTAssertFalse((kp.last?.text ?? "").contains("set like this"))
        let all = ManualPrompt.messages(question: "q", body: "", sources: excerpts, camera: snapshot, inWords: false)
        XCTAssertTrue((all.last?.text ?? "").contains("set like this"))
        XCTAssertTrue(ManualPrompt.system.contains("camera_note"))
        XCTAssertEqual(ManualPrompt.version, 4)
    }

    func testCameraNoteIsCheckedAgainstTheCamera() {
        let snapshot = k1Snapshot()
        XCTAssertEqual(snapshot.check(note: "Your K-1 is in manual focus (MF), so switch to AF first.").note,
                       "Your K-1 is in manual focus (MF), so switch to AF first.")
        XCTAssertEqual(snapshot.check(note: "You're at f/8 and 1/125 with -0.3 EV [1].").dropped, nil)
        let wrong = snapshot.check(note: "Your camera is at f/4 and ISO 800.")
        XCTAssertEqual(wrong.note, "")
        XCTAssertEqual(wrong.dropped, "the note on your camera named 4, 800, which isn't what the camera reported")
        XCTAssertEqual(snapshot.check(note: "  ").note, "")
        // A number that is only in a setting the model wasn't given doesn't count.
        let coded = CameraSnapshot.make(body: "KP", exposure: [], conditions: statusBlock([184: 2, 120: 3]),
                                        properties: [:], readAt: Date())
        XCTAssertEqual(coded.check(note: "White balance is code 3.").note, "")
    }

    func testAnswerKeepsAGoodNoteAndDropsABadOne() async {
        let snapshot = k1Snapshot()
        let good = #"{"answer": "Set the focus mode switch to AF [1], then choose AF.S or AF.C [2].", "steps": ["Focus mode switch: AF"], "citations": [1, 2], "unsure": false, "camera_note": "Your K-1 is in manual focus (MF), so move the switch to AF first."}"#
        let chat = ScriptedChat([.success(good)])
        let outcome = await ManualAnswerer.answer(question: "How do I use AF.C?", body: "K-1", sources: excerpts,
                                                  camera: snapshot, model: "m", client: chat, timeout: 5)
        guard case .answered(let reply) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(reply.answer.cameraNote, "Your K-1 is in manual focus (MF), so move the switch to AF first.")
        XCTAssertEqual(reply.relevantSettings.map(\.value), ["Manual focus (MF)"])
        XCTAssertTrue(reply.cameraNoteDropped == nil)
        let sent = await chat.requests
        XCTAssertTrue((sent.first?.messages.last?.text ?? "").contains("- Focus: Manual focus (MF) (the question is about this)"))

        // A note naming a value the camera doesn't have is left out; the answer stays.
        let bad = #"{"answer": "Use AF.C [2].", "steps": [], "citations": [2], "unsure": false, "camera_note": "Your K-1 is at ISO 3200."}"#
        let second = await ManualAnswerer.answer(question: "How do I use AF.C?", body: "K-1", sources: excerpts,
                                                 camera: snapshot, model: "m", client: ScriptedChat([.success(bad)]), timeout: 5)
        guard case .answered(let kept) = second else { return XCTFail("\(second)") }
        XCTAssertEqual(kept.answer.answer, "Use AF.C [2].")
        XCTAssertEqual(kept.answer.cameraNote, "")
        XCTAssertTrue(kept.cameraNoteDropped != nil)

        // No camera, or a question about another body: no note, no settings.
        let other = await ManualAnswerer.answer(question: "How do I use AF.C?", body: "KP", sources: excerpts,
                                                camera: snapshot, model: "m", client: ScriptedChat([.success(good)]), timeout: 5)
        guard case .answered(let kp) = other else { return XCTFail("\(other)") }
        XCTAssertEqual(kp.answer.cameraNote, "")
        XCTAssertTrue(kp.camera == nil)
        XCTAssertTrue(kp.relevantSettings.isEmpty)
    }
}
