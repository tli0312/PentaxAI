import AIClient
import Foundation
import ManualIndex
import PTPKit

// The connected camera's settings beside an answer, without a camera: names
// for the codes the camera sends, which settings a question is about, what
// the model is given, and the check on its note about the camera.

/// A K-1-sized status block with the given fields set (little-endian UINT32s).
private func statusBlock(_ fields: [Int: UInt32]) -> PentaxConditions {
    var bytes = [UInt8](repeating: 0, count: 576)
    for (offset, value) in fields {
        for i in 0..<4 { bytes[offset + i] = UInt8(truncatingIfNeeded: value >> (8 * UInt32(i))) }
    }
    return try! PentaxConditions(bytes)
}

/// The K-1 in M at f/8, 1/125, Auto ISO, -0.3 EV, manual focus, single frame, RAW.
private func k1Snapshot(properties: [UInt16: Int64] = [0x5005: 2, 0x500A: 0x8001, 0x500B: 1]) -> CameraSnapshot {
    let block = statusBlock([184: 8, 196: 0, 120: 3, 280: 80, 284: 10, 288: UInt32(bitPattern: -3), 292: 10,
                             312: 400, 492: 1, 524: 1])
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
                       [.exposureMode, .aperture, .shutter, .iso, .exposureComp, .whiteBalance, .focus, .metering, .drive, .fileFormat])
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
        XCTAssertEqual(value(.fileFormat), "RAW")
        // How Pentax reports multi-segment metering isn't known, so "Average" stays out of the answers.
        XCTAssertEqual(snapshot.setting(.metering)?.known, false)
        XCTAssertEqual(snapshot.known.count, snapshot.settings.count - 1)

        // Without the standard properties or the controls: the status block
        // alone, and codes with no known name are marked as such.
        let bare = CameraSnapshot.make(body: "K-1", exposure: [],
                                       conditions: statusBlock([184: 2, 196: 1, 120: 3, 280: 56, 284: 10, 292: 10, 312: 400, 492: 5]),
                                       properties: [:], readAt: Date())
        XCTAssertEqual(bare.setting(.exposureMode)?.value, "Camera code 2")
        XCTAssertEqual(bare.setting(.exposureMode)?.known, false)
        XCTAssertEqual(bare.setting(.whiteBalance)?.value, "Camera code 3")
        XCTAssertEqual(bare.setting(.whiteBalance)?.known, false)
        XCTAssertEqual(bare.setting(.aperture)?.value, "f/5.6")
        XCTAssertEqual(bare.setting(.iso)?.value, "ISO 400")
        XCTAssertEqual(bare.setting(.exposureComp)?.value, "±0.0 EV")
        XCTAssertEqual(bare.setting(.focus)?.value, "Autofocus (AF)")
        XCTAssertEqual(bare.setting(.drive)?.value, "Continuous shooting")
        XCTAssertTrue(bare.setting(.shutter) == nil)

        // The standard exposure program names the mode the status block can't,
        // and a Pentax-only white balance value stays a code.
        let av = CameraSnapshot.make(body: "K-1", exposure: [], conditions: statusBlock([184: 2]),
                                     properties: [0x500E: 3, 0x5005: 0x8003], readAt: Date())
        XCTAssertEqual(av.setting(.exposureMode)?.value, "Av (aperture priority)")
        XCTAssertEqual(av.setting(.whiteBalance)?.value, "Camera code 0x8003")
        XCTAssertEqual(av.setting(.whiteBalance)?.known, false)
    }

    func testQuestionsPickTheirSettings() {
        let snapshot = k1Snapshot()
        func keys(_ question: String) -> [CameraSetting.Key] { snapshot.relevant(to: question).map(\.key) }
        XCTAssertEqual(keys("How do I change the white balance?"), [.whiteBalance])
        XCTAssertEqual(keys("Why won't AF.C track birds?"), [.focus])
        XCTAssertEqual(keys("How do I set Auto ISO limits?"), [.iso])
        XCTAssertEqual(keys("How do I shoot RAW+JPEG?"), [.fileFormat])
        XCTAssertEqual(keys("How do I set exposure compensation in Av mode?"), [.exposureMode, .exposureComp])
        // Whole words only: "every" isn't EV and "after" isn't AF.
        XCTAssertEqual(keys("What does every button do after reset?"), [])
        XCTAssertEqual(keys("How do I turn on Astrotracer?"), [.exposureMode])
    }

    func testPromptCarriesOnlyKnownSettingsForTheSameCamera() {
        let snapshot = k1Snapshot()
        let text = ManualPrompt.messages(question: "How do I change the white balance?", body: "K-1", sources: excerpts,
                                         camera: snapshot, inWords: false).last?.text ?? ""
        XCTAssertTrue(text.contains("The owner's K-1 is set like this right now (read over USB):"))
        XCTAssertTrue(text.contains("- White balance: Auto (AWB) (the question is about this)"))
        XCTAssertTrue(text.contains("- Focus: Manual focus (MF)\n"))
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
        let coded = CameraSnapshot.make(body: "K-1", exposure: [], conditions: statusBlock([184: 2, 120: 3]),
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
