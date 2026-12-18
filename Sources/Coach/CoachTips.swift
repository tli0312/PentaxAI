import AIClient
import Foundation
import ManualIndex

/// Everything one tip is asked from.
public struct CoachInput: Sendable {
    public var body: String
    public var mode: ShootingMode
    public var readings: LiveReadings
    /// The camera's settings the app can name, as "Name: value".
    public var settings: [CameraSetting]
    /// What the coach may suggest changing, with the camera's own lists.
    public var controls: [CoachControl]
    /// The last few tips, newest first, so the model doesn't repeat itself.
    public var recentTips: [String]
    /// The owner's own notes, such as "I underexpose on purpose for astro".
    public var preferences: String
    /// The live view frame as a JPEG, or nil to send none.
    public var frame: Data?

    public init(body: String, mode: ShootingMode, readings: LiveReadings, settings: [CameraSetting],
                controls: [CoachControl], recentTips: [String] = [], preferences: String = "", frame: Data? = nil) {
        self.body = body
        self.mode = mode
        self.readings = readings
        self.settings = settings
        self.controls = controls
        self.recentTips = recentTips
        self.preferences = preferences
        self.frame = frame
    }
}

/// One tip as shown. A suggested change is shown only once the app has
/// found its value on the camera's own list; it's never sent to the camera
/// unless you press Apply.
public struct CoachTip: Sendable, Equatable, Codable, Identifiable {
    public enum Priority: String, Sendable, Codable, CaseIterable {
        case exposure, focus, composition, stability
        /// Nothing needs changing. Written "none" by the model.
        case fine = "none"
    }

    public var id: UUID
    public var at: Date
    public var mode: ShootingMode
    public var tip: String
    public var reason: String
    public var priority: Priority
    public var change: CoachChange?
    /// Why the model's suggested change isn't offered, when it isn't.
    public var changeNote: String?
    public var model: String
    public var seconds: Double
    /// False when the server refused the picture and the tip came from the readings alone.
    public var sawPicture: Bool

    public init(id: UUID = UUID(), at: Date = Date(), mode: ShootingMode, tip: String, reason: String, priority: Priority,
                change: CoachChange?, changeNote: String?, model: String, seconds: Double, sawPicture: Bool) {
        self.id = id
        self.at = at
        self.mode = mode
        self.tip = tip
        self.reason = reason
        self.priority = priority
        self.change = change
        self.changeNote = changeNote
        self.model = model
        self.seconds = seconds
        self.sawPicture = sawPicture
    }
}

public enum CoachOutcome: Sendable, Equatable {
    case tip(CoachTip)
    case unavailable(String)
}

/// What the model writes for one tip.
public struct CoachReply: Codable, Sendable, Equatable {
    public var tip: String
    public var reason: String
    public var priority: String
    /// A setting's name, or "none".
    public var setting: String
    public var value: String

    public init(tip: String, reason: String, priority: String, setting: String, value: String) {
        self.tip = tip
        self.reason = reason
        self.priority = priority
        self.setting = setting
        self.value = value
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String {
            ((try? c.decodeIfPresent(String.self, forKey: key)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        tip = text(.tip)
        reason = text(.reason)
        priority = text(.priority).lowercased()
        setting = text(.setting)
        value = text(.value)
    }

    private enum CodingKeys: String, CodingKey { case tip, reason, priority, setting, value }

    /// True when the reply names no change.
    public var noChange: Bool {
        let s = CoachControl.simple(setting)
        return s.isEmpty || s == "none" || s == "null"
    }

    public static let schema: JSONValue = [
        "type": "object",
        "additionalProperties": false,
        "required": ["tip", "reason", "priority", "setting", "value"],
        "properties": [
            "tip": ["type": "string", "description": "One short, specific sentence, under 20 words."],
            "reason": ["type": "string", "description": "The reading or what the picture shows that the tip is based on, in a few words."],
            "priority": ["type": "string", "enum": ["exposure", "focus", "composition", "stability", "none"]],
            "setting": ["type": "string",
                        "enum": ["none", "Exposure compensation", "Aperture", "Shutter speed", "ISO", "White balance"]],
            "value": ["type": "string", "description": "The new value for that setting, or empty when setting is none."],
        ],
    ]

    public static let schemaInWords = """
        Reply with one JSON object and nothing else, with exactly these keys: "tip" (one short sentence), \
        "reason" (a few words), "priority" ("exposure", "focus", "composition", "stability" or "none"), \
        "setting" ("none", "Exposure compensation", "Aperture", "Shutter speed", "ISO" or "White balance") and \
        "value" (the new value, or "" when setting is "none").
        """

    /// Reads a reply: a JSON object on its own, in a ```json block, or with words around it.
    public static func decode(_ text: String) throws -> CoachReply {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
              let reply = try? JSONDecoder().decode(CoachReply.self, from: Data(String(text[start...end]).utf8)),
              !reply.tip.isEmpty else {
            throw CoachProblem.notJSON
        }
        return reply
    }
}

/// Why a tip wasn't used.
public enum CoachProblem: Error, Equatable, CustomStringConvertible {
    case notJSON
    case newNumbers([String])

    public var description: String {
        switch self {
        case .notJSON: return "the reply wasn't the JSON asked for"
        case .newNumbers(let numbers):
            return "the tip used \(numbers.joined(separator: ", ")), which isn't in the readings, the settings or its value"
        }
    }
}

/// The coach's prompt.
public enum CoachPrompt {
    /// 2: the problems the app found lead the tip, and the coach keeps to
    /// its last tip unless something changed.
    public static let version = 2
    /// Tips are short, so they arrive in well under a second of writing time.
    public static let maxTokens = 160

    public static let system = """
        You coach a photographer using a Pentax camera in live view. You get the live view picture (small and \
        compressed, so judge exposure from the readings, not from noise or softness), readings the app measured \
        exactly from that frame, the problems the app found by checking those readings against fixed limits, the \
        camera's settings read over USB, what they're shooting, and your last few tips. Give the one tip that would \
        improve this photo most right now. If the app found problems, the tip deals with the most important one. If \
        it found none, exposure, focus and level are fine: don't invent a problem with them; suggest something about \
        composition, light or what matters for this kind of photo, or say it looks right. Be consistent: if your last \
        tip still applies (the photographer hasn't acted on it and the readings and settings haven't changed much), \
        give that advice again rather than a different one, and never reverse a setting you just suggested (such as \
        +0.3 EV right after -0.3 EV) unless a problem the app found now points the other way. "tip": one short, \
        specific sentence under 20 words, such as \
        "Sky is clipping, try -0.7 EV" or "Level the horizon, it drops to the right". "reason": the reading or what \
        the picture shows that the tip rests on, in a few words. "priority": exposure, focus, composition or \
        stability, or "none" when nothing needs changing; then say briefly that it looks right. If the tip changes \
        exposure compensation, aperture, shutter speed, ISO or white balance, put that setting in "setting" and the \
        new value in "value", only for a setting marked changeable and only a value inside its listed range; \
        otherwise "setting" is "none" and "value" is "". Never suggest taking the photo for them. Use only numbers \
        that are in the readings, the settings or your "value". Follow the photographer's own notes.
        """

    /// The settings the model sees: the ones the app can name, without
    /// codes, serial numbers or file names, then what can change and its range.
    public static func settingsText(_ input: CoachInput) -> String {
        var lines = input.settings.filter(\.known).map { "- \($0.name): \($0.value)" }
        for control in input.controls {
            guard let first = control.options.first?.label, let last = control.options.last?.label else { continue }
            let range = control.key == .whiteBalance
                ? control.options.map(\.label).joined(separator: ", ")
                : "\(first) to \(last)"
            let can = control.changeable ? "changeable" : "not changeable in the camera's current mode"
            lines.append("- \(control.key.name) can be set to: \(range) (\(can))")
        }
        return lines.joined(separator: "\n")
    }

    public static func userText(_ input: CoachInput, inWords: Bool) -> String {
        var text = "Camera: \(input.body)\n"
        text += "Shooting: \(input.mode.promptText)\n\n"
        text += "Readings from this live view frame:\n"
        text += CoachText.lines(input.readings, mode: input.mode).map { "- " + $0 }.joined(separator: "\n") + "\n\n"
        // The same checks as the warnings on screen, so the tip and the
        // warnings agree, and small changes in the readings don't flip it.
        let problems = CoachWarnings.make(input.readings, mode: input.mode).map(\.text)
        text += "Problems the app found:\n"
        text += problems.isEmpty ? "- None: exposure, focus and level are within the limits.\n\n"
                                 : problems.map { "- " + $0 }.joined(separator: "\n") + "\n\n"
        text += "The camera's settings right now:\n" + settingsText(input) + "\n"
        let notes = input.preferences.trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty { text += "\nThe photographer's own notes: \(notes)\n" }
        if !input.recentTips.isEmpty {
            text += "\nYour last tips, newest first (the first is on screen now):\n" + input.recentTips.prefix(3).map { "- " + $0 }.joined(separator: "\n") + "\n"
        }
        if inWords { text += "\n" + CoachReply.schemaInWords }
        return text
    }

    public static func messages(_ input: CoachInput, picture: Bool, inWords: Bool) -> [ChatMessage] {
        var parts: [ChatMessage.Part] = []
        if picture, let frame = input.frame { parts.append(.jpeg(frame)) }
        parts.append(.text(userText(input, inWords: inWords)))
        return [ChatMessage(.system, system), ChatMessage(.user, parts: parts)]
    }
}

/// Asks for one tip and checks it. A tip that uses a number from nowhere
/// gets one more try; a suggested change that isn't on the camera's list is
/// left off and the tip kept, with why.
public enum CoachTipper {
    public static func ask(_ input: CoachInput, model: String, client: ChatAnswering,
                           timeout: TimeInterval) async -> CoachOutcome {
        guard !model.trimmingCharacters(in: .whitespaces).isEmpty else {
            return .unavailable("No quick model is chosen under Settings > AI Server.")
        }
        var useSchema = true
        var usePicture = input.frame != nil
        var extra: [ChatMessage] = []
        var lastProblem = ""
        var attempts = 0
        let start = Date()
        while attempts < 2 {
            let request = ChatRequest(model: model, messages: CoachPrompt.messages(input, picture: usePicture, inWords: !useSchema) + extra,
                                      temperature: 0, maxTokens: CoachPrompt.maxTokens,
                                      jsonSchema: useSchema ? (name: "coach_tip", schema: CoachReply.schema) : nil)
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
                return .unavailable(error.description)
            } catch {
                return .unavailable(error.localizedDescription)
            }
            if Task.isCancelled { return .unavailable("Cancelled") }
            attempts += 1
            switch check(reply.text, input: input, inWords: !useSchema) {
            case .success(let checked):
                return .tip(CoachTip(mode: input.mode, tip: checked.reply.tip, reason: checked.reply.reason,
                                     priority: CoachTip.Priority(rawValue: checked.reply.priority) ?? CoachTip.Priority.fine,
                                     change: checked.change, changeNote: checked.changeNote, model: reply.model,
                                     seconds: Date().timeIntervalSince(start), sawPicture: usePicture))
            case .failure(let problem):
                lastProblem = problem.description
                extra = [
                    ChatMessage(.assistant, reply.text),
                    ChatMessage(.user, "That tip can't be used: \(lastProblem). Write it again as the JSON object, using only numbers from the readings, the settings or your value."),
                ]
            }
        }
        return .unavailable("No usable tip: \(lastProblem).")
    }

    public struct Checked: Sendable, Equatable {
        public var reply: CoachReply
        public var change: CoachChange?
        public var changeNote: String?
    }

    /// Decodes the reply, checks its numbers, and finds its change on the camera's list.
    public static func check(_ text: String, input: CoachInput, inWords: Bool = false) -> Result<Checked, CoachProblem> {
        let reply: CoachReply
        do {
            reply = try CoachReply.decode(text)
        } catch {
            return .failure(.notJSON)
        }
        var given = CoachNumbers.find(in: CoachPrompt.userText(input, inWords: inWords))
        if !reply.noChange { given += CoachNumbers.find(in: reply.value) }
        let unknown = CoachNumbers.unknown(in: reply.tip + " " + reply.reason, given: given)
        if !unknown.isEmpty { return .failure(.newNumbers(unknown)) }
        guard !reply.noChange else { return .success(Checked(reply: reply, change: nil, changeNote: nil)) }
        switch CoachChanges.resolve(setting: reply.setting, value: reply.value, controls: input.controls) {
        case .success(let change):
            return .success(Checked(reply: reply, change: change, changeNote: nil))
        case .failure(let problem):
            return .success(Checked(reply: reply, change: nil, changeNote: "Its change wasn't offered: \(problem.description)."))
        }
    }
}

/// Numbers in the model's words, checked against the numbers it was given.
/// A number written rounded ("4%" for 4.2%) passes, the sign doesn't
/// matter (EV), and the small counts 1 to 3 ("one stop", "2 steps") are fine.
public enum CoachNumbers {
    public static func find(in text: String) -> [String] {
        let t = text.replacingOccurrences(of: ",", with: "")
        guard let regex = try? NSRegularExpression(pattern: #"\d+(\.\d+)?"#) else { return [] }
        return regex.matches(in: t, range: NSRange(t.startIndex..., in: t)).compactMap { m in
            Range(m.range, in: t).map { String(t[$0]) }
        }
    }

    /// The numbers in `text` that none of `given` accounts for, each once.
    public static func unknown(in text: String, given: [String]) -> [String] {
        let values = given.compactMap(Double.init)
        var out: [String] = []
        for n in find(in: text) where !out.contains(n) {
            guard let v = Double(n) else { continue }
            if v >= 1, v <= 3, v == v.rounded() { continue }
            let decimals = n.split(separator: ".").dropFirst().first?.count ?? 0
            let tolerance = 0.5 / pow(10, Double(decimals)) + 1e-9
            if values.contains(where: { abs($0 - v) <= tolerance }) { continue }
            out.append(n)
        }
        return out
    }
}
