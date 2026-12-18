import AIClient
import Foundation
import ManualIndex

/// Everything one photo review is asked from.
public struct PhotoReviewInput: Sendable {
    /// "PEF (RAW)" or "JPEG": the kind of file, never its name.
    public var fileKind: String
    public var exif: PhotoExif
    public var mode: ShootingMode
    /// Measured on a copy of the photo about the size of a live view frame,
    /// so the limits mean the same as in live view.
    public var readings: LiveReadings
    /// Raw frames in the file: 4 for Pixel Shift, 1 or 0 otherwise.
    public var rawFrames: Int
    /// The connected camera's lists, when it is the camera the photo came
    /// from (or the photo doesn't say). Empty when tips can only be advice.
    public var controls: [CoachControl]
    /// The connected camera's name, when `controls` are given.
    public var connectedBody: String?
    /// The owner's own notes, the same ones the live view coach gets.
    public var preferences: String
    /// The photo as a small JPEG, or nil to send none.
    public var picture: Data?
    /// The guide for this kind of photography, as sent for Photo Review,
    /// and its label. Nil when this kind has none.
    public var guide: String?
    public var guideLabel: String?

    public init(fileKind: String, exif: PhotoExif, mode: ShootingMode, readings: LiveReadings, rawFrames: Int = 0,
                controls: [CoachControl] = [], connectedBody: String? = nil, preferences: String = "", picture: Data? = nil,
                guide: CoachGuide? = nil) {
        self.fileKind = fileKind
        self.exif = exif
        self.mode = mode
        self.readings = readings
        self.rawFrames = rawFrames
        self.controls = controls
        self.connectedBody = connectedBody
        self.preferences = preferences
        self.picture = picture
        self.guide = guide.map { $0.text(for: .photoReview) }
        self.guideLabel = guide?.label
    }

    public var isPixelShift: Bool { rawFrames >= 2 }

    /// How a studio photo was lit, from its file; nil outside Studio.
    public var studioLight: StudioLight? { mode == .studio ? StudioLight.from(exif: exif) : nil }

    /// The settings a tip may suggest: all five, but no exposure
    /// compensation or ISO for a studio photo lit by flash.
    public var settingKeys: [CoachControl.Key] { studioLight?.settingKeys ?? CoachControl.Key.allCases }
}

/// One tip for the next shot, as shown. A setting the model suggests is
/// always shown as advice ("Next time: Shutter speed 1/250 s, was 1/30 s").
/// It becomes a change Apply can send only when the camera the photo came
/// from is connected and lists that value; nothing is sent until you press it.
public struct PhotoSuggestion: Sendable, Equatable, Codable, Identifiable {
    public var id: UUID
    public var tip: String
    public var reason: String
    public var priority: CoachTip.Priority
    /// The setting to change next time, and its new value as written for
    /// the screen, such as "1/250 s".
    public var setting: CoachControl.Key?
    public var value: String?
    /// What the photo was taken at, from its file, such as "1/30 s".
    public var was: String?
    /// The connected camera's value, for Apply. Nil when it's advice only.
    public var change: CoachChange?
    /// Why the setting isn't offered, or isn't offered for Apply.
    public var note: String?

    public init(id: UUID = UUID(), tip: String, reason: String, priority: CoachTip.Priority,
                setting: CoachControl.Key? = nil, value: String? = nil, was: String? = nil,
                change: CoachChange? = nil, note: String? = nil) {
        self.id = id
        self.tip = tip
        self.reason = reason
        self.priority = priority
        self.setting = setting
        self.value = value
        self.was = was
        self.change = change
        self.note = note
    }

    /// "Shutter speed 1/250 s (was 1/30 s)", "ISO 800 (was ISO 400)".
    public var adviceText: String? {
        guard let setting, let value else { return nil }
        let named = value.lowercased().hasPrefix(setting.name.lowercased()) ? value : "\(setting.name) \(value)"
        return named + (was.map { " (was \($0))" } ?? "")
    }
}

/// A finished review: a few sentences on the photo, and up to five tips.
public struct PhotoReview: Sendable, Equatable, Codable {
    public var at: Date
    public var mode: ShootingMode
    public var summary: String
    public var suggestions: [PhotoSuggestion]
    public var model: String
    public var seconds: Double
    /// False when the server refused the picture and the review came from the readings and settings alone.
    public var sawPicture: Bool
    /// True when the connected camera's lists were sent, so Apply could be offered.
    public var cameraConnected: Bool
    /// The guide sent with it, such as "Studio guide, built in".
    public var guide: String?

    public init(at: Date = Date(), mode: ShootingMode, summary: String, suggestions: [PhotoSuggestion], model: String,
                seconds: Double, sawPicture: Bool, cameraConnected: Bool, guide: String? = nil) {
        self.at = at
        self.mode = mode
        self.summary = summary
        self.suggestions = suggestions
        self.model = model
        self.seconds = seconds
        self.sawPicture = sawPicture
        self.cameraConnected = cameraConnected
        self.guide = guide
    }
}

public enum PhotoReviewOutcome: Sendable, Equatable {
    case review(PhotoReview)
    /// Something only a setting can fix: no model, an address that isn't
    /// allowed, a wrong key or model name.
    case unavailable(String)
    /// Something that often works a moment later: the server didn't answer,
    /// took too long, was busy, or the reply couldn't be used. The app asks
    /// again by itself.
    case tryAgain(String)
}

/// What the model writes for a review.
public struct PhotoReviewReply: Codable, Sendable, Equatable {
    public var summary: String
    public var tips: [CoachReply]

    public init(summary: String, tips: [CoachReply]) {
        self.summary = summary
        self.tips = tips
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        summary = ((try? c.decodeIfPresent(String.self, forKey: .summary)) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        tips = ((try? c.decodeIfPresent([CoachReply].self, forKey: .tips)) ?? []).filter { !$0.tip.isEmpty }
    }

    private enum CodingKeys: String, CodingKey { case summary, tips }

    public static let maxTips = 5

    /// One tip in the list.
    static func tipSchema(_ keys: [CoachControl.Key]) -> JSONValue {
        let priorityList: JSONValue = .array(CoachReply.priorities.map { JSONValue.string($0) })
        let settingList: JSONValue = .array(CoachReply.settingNames(keys).map { JSONValue.string($0) })
        return [
            "type": "object",
            "additionalProperties": false,
            "required": ["tip", "reason", "priority", "setting", "value"],
            "properties": [
                "tip": ["type": "string", "description": "One or two specific sentences, under 40 words."],
                "reason": ["type": "string", "description": "What the readings, the settings or the picture show, in a few words."],
                "priority": ["type": "string", "enum": priorityList],
                "setting": ["type": "string", "enum": settingList],
                "value": ["type": "string", "description": "The new value for that setting, or empty when setting is none."],
            ],
        ]
    }

    public static let schema = makeSchema(settings: CoachControl.Key.allCases)

    public static func makeSchema(settings keys: [CoachControl.Key]) -> JSONValue {
        let tips: JSONValue = [
            "type": "array",
            "description": "Up to five tips for the next shot, most important first.",
            "items": tipSchema(keys),
        ]
        return [
            "type": "object",
            "additionalProperties": false,
            "required": ["summary", "tips"],
            "properties": [
                "summary": ["type": "string", "description": "Two to four sentences: what works, what doesn't, and the biggest thing to change."],
                "tips": tips,
            ],
        ]
    }

    public static let schemaInWords = makeSchemaInWords(settings: CoachControl.Key.allCases)

    public static func makeSchemaInWords(settings keys: [CoachControl.Key]) -> String {
        """
        Reply with one JSON object and nothing else, with exactly these keys: "summary" (two to four sentences) \
        and "tips" (a list of up to five objects, each with "tip" (one or two sentences), "reason" (a short sentence), \
        "priority" (\(CoachWords.or(CoachReply.priorities))), "setting" (\(CoachWords.or(CoachReply.settingNames(keys)))) \
        and "value" (the new value, or "" when setting is "none")).
        """
    }

    /// Reads a reply: a JSON object on its own, in a ```json block, or with words around it.
    public static func decode(_ text: String) throws -> PhotoReviewReply {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
              let reply = try? JSONDecoder().decode(PhotoReviewReply.self, from: Data(String(text[start...end]).utf8)),
              !reply.summary.isEmpty || !reply.tips.isEmpty else {
            throw CoachProblem.notJSON
        }
        return reply
    }
}

/// The review's prompt.
public enum PhotoReviewPrompt {
    /// 2: a longer summary and up to five tips. 3: a kind of
    /// photography's guide goes with it (Studio's), and a studio photo lit
    /// by flash gets no exposure compensation or ISO tips.
    public static let version = 3
    /// Room for the fuller review, and for a model that thinks before it answers.
    public static let maxTokens = 2000

    public static func system(cameraLists: Bool) -> String {
        let values = cameraLists
            ? "only for a setting marked changeable and only a value on the connected camera's list"
            : "as the value to use next time"
        return """
            You review a photo taken with a Pentax camera, to help the photographer do better on the next shot. You \
            get the photo (a small, compressed copy, so judge exposure from the readings and sharpness from the focus \
            reading, not from noise or softness), readings the app measured exactly from it, the settings the photo \
            was taken with (from its file), and what they were shooting. Look at the whole photo: exposure, focus and \
            depth of field, motion, composition and framing, light and colour, and timing. "summary": two to four \
            sentences on what works, what doesn't and the biggest thing to change. "tips": up to five tips for the \
            next shot, most important first; give three to five when there is that much to improve, fewer when \
            there isn't, and none when nothing needs changing. Each tip: "tip" is one or two specific sentences \
            under 40 words that say what to do differently, from the photo's own settings where it's a setting, \
            such as "Use 1/250 s to freeze the runner; 1/30 s blurred the arms"; "reason" is what the readings, the \
            settings or the picture show, in a short sentence; "priority" is exposure, focus, composition, \
            stability or light (where the lights are placed). If the tip changes exposure \
            compensation, aperture, shutter speed, ISO or white balance, put that setting in "setting" and the new \
            value in "value", \(values); otherwise "setting" is "none" and "value" is "". Coach the shooting, not \
            editing afterwards. Use only numbers that are in the readings, the settings or your values. Follow the \
            photographer's own notes.
            """
    }

    /// The system text, with the guide for this kind of photography after it.
    public static func systemText(_ input: PhotoReviewInput) -> String {
        let base = system(cameraLists: !input.controls.isEmpty)
        guard let guide = input.guide, !guide.isEmpty else { return base }
        return base + "\n\n" + CoachWords.guideIntro(input.mode) + "\n\n" + guide
    }

    /// What the readings are measured on: a copy the size of a live view
    /// frame, so the coach's limits mean the same here.
    public static let readingsEdge = 720
    public static let readingsPicture = "a 720-pixel copy of the photo"

    public static let pixelShiftNote = "This is a Pixel Shift file: several frames taken one after another and merged into one, which needs a tripod and a still subject. Anything that moved between frames, such as leaves, water or people, can show as patterns or blur."

    public static func userText(_ input: PhotoReviewInput, inWords: Bool) -> String {
        var text = "File: \(input.fileKind)\n"
        if let body = input.exif.body { text += "Camera: \(body)\n" }
        text += "Shooting: \(input.mode.promptText)\n"
        if let light = input.studioLight { text += light.promptLine(liveView: false) + "\n" }
        if input.isPixelShift { text += pixelShiftNote + "\n" }
        let settings = input.exif.lines
        text += "\nSettings the photo was taken with:\n"
        text += settings.isEmpty ? "- The file records none.\n" : settings.map { "- " + $0 }.joined(separator: "\n") + "\n"
        text += "\nReadings from the photo, measured on \(readingsPicture):\n"
        text += CoachText.lines(input.readings, mode: input.mode, picture: readingsPicture).map { "- " + $0 }.joined(separator: "\n") + "\n"
        if !input.controls.isEmpty {
            text += "\nThe connected camera (\(input.connectedBody ?? "the same camera")) can be set to these for the next shot:\n"
            text += rangeLines(input.controls.filter { input.settingKeys.contains($0.key) }).joined(separator: "\n") + "\n"
        }
        let notes = input.preferences.trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty { text += "\nThe photographer's own notes: \(notes)\n" }
        if inWords { text += "\n" + PhotoReviewReply.makeSchemaInWords(settings: input.settingKeys) }
        return text
    }

    static func rangeLines(_ controls: [CoachControl]) -> [String] {
        controls.compactMap { control in
            guard let first = control.options.first?.label, let last = control.options.last?.label else { return nil }
            let range = control.key == .whiteBalance ? control.options.map(\.label).joined(separator: ", ") : "\(first) to \(last)"
            let can = control.changeable ? "changeable" : "not changeable in the camera's current mode"
            return "- \(control.key.name): \(range) (\(can))"
        }
    }

    public static func messages(_ input: PhotoReviewInput, picture: Bool, inWords: Bool) -> [ChatMessage] {
        var parts: [ChatMessage.Part] = []
        if picture, let jpeg = input.picture { parts.append(.jpeg(jpeg)) }
        parts.append(.text(userText(input, inWords: inWords)))
        return [ChatMessage(.system, systemText(input)), ChatMessage(.user, parts: parts)]
    }
}

/// A setting suggested for next time, checked against the photo's own
/// settings when no camera is connected: the value has to be one that
/// setting can take, and differ from what the photo was taken at.
public enum PhotoAdvice {
    public struct Checked: Sendable, Equatable {
        public var key: CoachControl.Key
        /// As shown, such as "1/250 s", "f/8", "ISO 800", "-0.7 EV", "Daylight".
        public var value: String
        /// What the photo was taken at, if its file says.
        public var was: String?
    }

    public enum Problem: Error, Equatable, CustomStringConvertible {
        case unknownSetting(String)
        case notAValue(setting: String, value: String)
        case sameAsShot(setting: String)

        public var description: String {
            switch self {
            case .unknownSetting(let name): return "\"\(name)\" isn't a setting the coach suggests"
            case .notAValue(let setting, let value): return "\"\(value)\" isn't a value \(CoachChangeProblem.lower(setting)) can take"
            case .sameAsShot(let setting): return "the photo was already taken at that \(CoachChangeProblem.lower(setting))"
            }
        }
    }

    public static func check(setting: String, value: String, exif: PhotoExif) -> Result<Checked, Problem> {
        guard let key = CoachControl.Key(name: setting) else { return .failure(.unknownSetting(setting)) }
        let bad = Problem.notAValue(setting: key.name, value: value)
        switch key {
        case .exposureComp:
            guard let v = CoachControl.firstNumber(value), abs(v) <= 5 else { return .failure(bad) }
            if let was = exif.exposureBias, abs(was - v) < 0.05 { return .failure(.sameAsShot(setting: key.name)) }
            return .success(.init(key: key, value: PhotoExif.evText(v), was: exif.exposureBias.map(PhotoExif.evText)))
        case .aperture:
            guard let v = CoachControl.firstNumber(value), v >= 0.7, v <= 64 else { return .failure(bad) }
            if let was = exif.fNumber, abs(was - v) < 0.05 { return .failure(.sameAsShot(setting: key.name)) }
            return .success(.init(key: key, value: PhotoExif.apertureText(v), was: exif.fNumber.map(PhotoExif.apertureText)))
        case .shutter:
            guard let v = CoachControl.seconds(value), v >= 1.0 / 32000, v <= 1800 else { return .failure(bad) }
            if let was = exif.exposureTime, abs(was - v) <= v * 0.02 { return .failure(.sameAsShot(setting: key.name)) }
            return .success(.init(key: key, value: PhotoExif.shutterText(v), was: exif.exposureTime.map(PhotoExif.shutterText)))
        case .iso:
            if CoachControl.simple(value).contains("auto") {
                return .success(.init(key: key, value: "ISO Auto", was: exif.iso.map { "ISO \($0)" }))
            }
            guard let v = CoachControl.firstNumber(value), v >= 50, v <= 819_200 else { return .failure(bad) }
            let iso = Int(v.rounded())
            if let was = exif.iso, was == iso { return .failure(.sameAsShot(setting: key.name)) }
            return .success(.init(key: key, value: "ISO \(iso)", was: exif.iso.map { "ISO \($0)" }))
        case .whiteBalance:
            let names = ["Auto", "Daylight", "Shade", "Cloudy", "Fluorescent", "Tungsten", "Flash", "Manual", "Color temperature"]
            let simple = CoachControl.simple(value)
            let synonyms: [String: String] = ["awb": "Auto", "sun": "Daylight", "sunny": "Daylight",
                                              "incandescent": "Tungsten", "kelvin": "Color temperature", "colortemp": "Color temperature"]
            guard let name = names.first(where: { simple.contains(CoachControl.simple($0)) })
                    ?? synonyms.first(where: { simple.contains($0.key) })?.value else { return .failure(bad) }
            let was = exif.whiteBalance.map { $0 == 0 ? "Auto" : "Manual" }
            if name == "Auto", exif.whiteBalance == 0 { return .failure(.sameAsShot(setting: key.name)) }
            return .success(.init(key: key, value: name, was: was))
        }
    }
}

/// Asks for a review and checks it. A review that uses a number from
/// nowhere gets one more try; after that, the tips that still do are left
/// out and the rest kept.
public enum PhotoReviewer {
    public static func ask(_ input: PhotoReviewInput, model: String, client: ChatAnswering,
                           timeout: TimeInterval) async -> PhotoReviewOutcome {
        guard !model.trimmingCharacters(in: .whitespaces).isEmpty else {
            return .unavailable("No model is chosen under Settings > AI Server.")
        }
        var useSchema = true
        var usePicture = input.picture != nil
        var extra: [ChatMessage] = []
        var lastProblem = ""
        var attempts = 0
        let start = Date()
        while attempts < 2 {
            let request = ChatRequest(model: model,
                                      messages: PhotoReviewPrompt.messages(input, picture: usePicture, inWords: !useSchema) + extra,
                                      temperature: 0.2, maxTokens: PhotoReviewPrompt.maxTokens,
                                      jsonSchema: useSchema ? (name: "photo_review", schema: PhotoReviewReply.makeSchema(settings: input.settingKeys)) : nil)
            let reply: ChatReply
            do {
                reply = try await client.chat(request, timeout: timeout)
            } catch let error as AIError {
                if case .http(let status, _) = error, status == 400 || status == 422 {
                    // The server refused part of the request: first the
                    // picture, then the schema. Neither counts as a try.
                    if usePicture { usePicture = false; continue }
                    if useSchema { useSchema = false; continue }
                }
                return isWorthRetrying(error) ? .tryAgain(error.description) : .unavailable(error.description)
            } catch {
                return .tryAgain(error.localizedDescription)
            }
            if Task.isCancelled { return .unavailable("Cancelled") }
            attempts += 1
            let last = attempts == 2
            switch check(reply.text, input: input, inWords: !useSchema, keepWhatPasses: last) {
            case .success(let checked):
                return .review(PhotoReview(mode: input.mode, summary: checked.summary, suggestions: checked.suggestions,
                                           model: reply.model, seconds: Date().timeIntervalSince(start),
                                           sawPicture: usePicture, cameraConnected: !input.controls.isEmpty,
                                           guide: input.guideLabel))
            case .failure(let problem):
                lastProblem = problem.description
                extra = [
                    ChatMessage(.assistant, reply.text),
                    ChatMessage(.user, "That review can't be used: \(lastProblem). Write it again as the JSON object, using only numbers from the readings, the settings or your values."),
                ]
            }
        }
        return .tryAgain("No usable review: \(lastProblem).")
    }

    /// Errors that often clear up when asked again a little later.
    public static func isWorthRetrying(_ error: AIError) -> Bool {
        switch error {
        case .unreachable, .timedOut, .badReply: return true
        case .http(let status, _): return status == 408 || status == 409 || status == 429 || status >= 500
        case .notAllowed, .notSetUp, .cancelled: return false
        }
    }

    public struct Checked: Sendable, Equatable {
        public var summary: String
        public var suggestions: [PhotoSuggestion]
    }

    /// Decodes the reply, checks its numbers, and turns each suggested
    /// setting into advice, or a change Apply can send when the camera is
    /// connected. With `keepWhatPasses`, a summary or tip with a number from
    /// nowhere is dropped instead of failing the whole review.
    public static func check(_ text: String, input: PhotoReviewInput, inWords: Bool = false,
                             keepWhatPasses: Bool = false) -> Result<Checked, CoachProblem> {
        let reply: PhotoReviewReply
        do {
            reply = try PhotoReviewReply.decode(text)
        } catch {
            return .failure(.notJSON)
        }
        let tips = Array(reply.tips.prefix(PhotoReviewReply.maxTips))
        var given = CoachNumbers.find(in: PhotoReviewPrompt.userText(input, inWords: inWords))
        // The guide's numbers count as given: the sync speed, a 3:1 ratio.
        if let guide = input.guide { given += CoachNumbers.find(in: guide) }
        for tip in tips where !tip.noChange { given += CoachNumbers.find(in: tip.value) }

        var unknown: [String] = []
        let summaryUnknown = CoachNumbers.unknown(in: reply.summary, given: given)
        unknown += summaryUnknown
        var kept: [PhotoSuggestion] = []
        for tip in tips {
            let bad = CoachNumbers.unknown(in: tip.tip + " " + tip.reason, given: given)
            unknown += bad.filter { !unknown.contains($0) }
            if bad.isEmpty { kept.append(suggestion(from: tip, input: input)) }
        }
        if !unknown.isEmpty && !keepWhatPasses { return .failure(.newNumbers(unknown)) }
        let summary = summaryUnknown.isEmpty ? reply.summary : ""
        if summary.isEmpty && kept.isEmpty { return .failure(.newNumbers(unknown)) }
        return .success(Checked(summary: summary, suggestions: kept))
    }

    static func suggestion(from tip: CoachReply, input: PhotoReviewInput) -> PhotoSuggestion {
        var s = PhotoSuggestion(tip: tip.tip, reason: tip.reason,
                                priority: CoachTip.Priority(rawValue: tip.priority) ?? .fine)
        guard !tip.noChange else { return s }
        if let key = CoachControl.Key(name: tip.setting), !input.settingKeys.contains(key) {
            s.note = CoachWords.notUnderFlash(key)
            return s
        }
        switch PhotoAdvice.check(setting: tip.setting, value: tip.value, exif: input.exif) {
        case .success(let advice):
            s.setting = advice.key
            s.value = advice.value
            s.was = advice.was
        case .failure(let problem):
            // A value the camera's own list has is still fine (a camera
            // value the advice check doesn't know, such as a Pentax white
            // balance preset); anything else is left as words only.
            guard !input.controls.isEmpty, case .success(let change) = CoachChanges.resolve(setting: tip.setting, value: tip.value, controls: input.controls) else {
                s.note = "Its setting wasn't offered: \(problem.description)."
                return s
            }
            s.setting = change.key
            s.value = change.option.label
            s.change = change
            return s
        }
        guard !input.controls.isEmpty, let key = s.setting else { return s }
        switch CoachChanges.resolve(setting: key.name, value: tip.value, controls: input.controls) {
        case .success(let change):
            s.change = change
        case .failure(let problem):
            s.note = "Apply isn't offered: \(problem.description)."
        }
        return s
    }
}

/// Reviews saved on this Mac, one file per photo, so a photo opened again
/// shows its last review without asking the server. Kept with your thumbs
/// up or down and what you applied. Never committed, never sent anywhere.
public struct PhotoReviewRecord: Codable, Sendable, Equatable {
    public var path: String
    public var fileSize: Int64
    public var modified: Date
    public var promptVersion: Int
    public var review: PhotoReview
    public var useful: Bool?
    public var applied: [UUID]

    public init(path: String, fileSize: Int64, modified: Date, promptVersion: Int = PhotoReviewPrompt.version,
                review: PhotoReview, useful: Bool? = nil, applied: [UUID] = []) {
        self.path = path
        self.fileSize = fileSize
        self.modified = modified
        self.promptVersion = promptVersion
        self.review = review
        self.useful = useful
        self.applied = applied
    }
}

public struct PhotoReviewStore: Sendable {
    public let folder: URL

    public init(folder: URL) { self.folder = folder }

    /// A file name from the photo's path, size and date, so a photo that
    /// is changed or replaced gets a new review.
    public static func key(path: String, size: Int64, modified: Date) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in "\(path)|\(size)|\(Int(modified.timeIntervalSince1970))".utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100_0000_01b3
        }
        return String(format: "%016llx", hash)
    }

    public func save(_ record: PhotoReviewRecord) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let name = Self.key(path: record.path, size: record.fileSize, modified: record.modified) + ".json"
        try encoder.encode(record).write(to: folder.appendingPathComponent(name), options: .atomic)
    }

    /// The saved review for this photo, if it has one from the current prompt.
    public func load(path: String, size: Int64, modified: Date) -> PhotoReviewRecord? {
        let url = folder.appendingPathComponent(Self.key(path: path, size: size, modified: modified) + ".json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: url),
              let record = try? decoder.decode(PhotoReviewRecord.self, from: data),
              record.path == path, record.promptVersion == PhotoReviewPrompt.version else { return nil }
        return record
    }
}
