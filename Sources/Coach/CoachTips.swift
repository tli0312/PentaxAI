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
    /// The last few tips about this same view, newest first, each once.
    /// Empty once the view changed (see `CoachTipMemory`).
    public var recentTips: [String]
    /// The owner's own notes, such as "I underexpose on purpose for astro".
    public var preferences: String
    /// The live view frame as a JPEG, or nil to send none.
    public var frame: Data?
    /// The guide for this kind of photography, as sent for live view, and
    /// its label. Nil when this kind has none.
    public var guide: String?
    public var guideLabel: String?
    /// Whether the camera points at the same view as for the last tip, from
    /// the frames themselves. Nil when there was no last tip, or it was
    /// before live view started again.
    public var view: ViewSinceLastTip?

    public init(body: String, mode: ShootingMode, readings: LiveReadings, settings: [CameraSetting],
                controls: [CoachControl], recentTips: [String] = [], preferences: String = "", frame: Data? = nil,
                guide: CoachGuide? = nil, view: ViewSinceLastTip? = nil) {
        self.body = body
        self.mode = mode
        self.readings = readings
        self.settings = settings
        self.controls = controls
        self.recentTips = recentTips
        self.preferences = preferences
        self.frame = frame
        self.guide = guide.map { $0.text(for: .liveView) }
        self.guideLabel = guide?.label
        self.view = view
    }

    /// How a studio is lit, from the camera's exposure mode; nil outside Studio.
    public var studioLight: StudioLight? { mode == .studio ? StudioLight.from(settings: settings) : nil }

    /// The settings the coach may suggest: all five, but no exposure
    /// compensation or ISO in a studio lit by flash.
    public var settingKeys: [CoachControl.Key] { studioLight?.settingKeys ?? CoachControl.Key.allCases }
}

/// Whether the view changed since the last tip. The readings alone can't
/// say: two different scenes can clip, focus and level alike, and then the
/// model kept to its last tip. So the app compares the frames themselves,
/// in the same 32 × 24 brightness blocks as `CoachScheduler`.
public enum ViewSinceLastTip: String, Sendable, Equatable {
    case same, changed

    /// How far the blocks may move (0 to 1, as `FrameSignature`) and still
    /// count as the same view for the prompt. Lower than the limit for auto
    /// tips: calling a view new when it isn't only has the model look again,
    /// but calling a new view the same kept it on its last tip.
    public static let bar = 0.015

    /// The same view while the blocks moved less than `newView`. Nil when
    /// either frame is missing.
    public static func between(_ now: FrameSignature?, lastTip: FrameSignature?,
                               newView: Double = bar) -> ViewSinceLastTip? {
        guard let now, let lastTip, let moved = now.motion(since: lastTip) else { return nil }
        return moved >= newView ? .changed : .same
    }
}

/// The tips given since live view started, each with the frame it was
/// about. The model sees only the tips about the view it's looking at now,
/// each once: three copies of one tip, or tips about another view, held it
/// to that tip.
public struct CoachTipMemory: Sendable {
    public struct Entry: Sendable {
        public var tip: String
        public var signature: FrameSignature?
    }

    public private(set) var entries: [Entry] = []
    public var keep = 10
    public init() {}

    public mutating func add(_ tip: String, signature: FrameSignature?) {
        entries.append(Entry(tip: tip, signature: signature))
        if entries.count > keep { entries.removeFirst(entries.count - keep) }
    }

    public mutating func reset() { entries = [] }

    /// The view now against the last tip's frame.
    public func view(now: FrameSignature?, bar: Double = ViewSinceLastTip.bar) -> ViewSinceLastTip? {
        ViewSinceLastTip.between(now, lastTip: entries.last?.signature, newView: bar)
    }

    /// How far the blocks moved since the last tip's frame, for the log.
    public func moved(now: FrameSignature?) -> Double? {
        guard let now, let then = entries.last?.signature else { return nil }
        return now.motion(since: then)
    }

    /// The latest tips about this view, newest first, each once, at most
    /// three. None once the view changed.
    public func recentTips(now: FrameSignature?, bar: Double = ViewSinceLastTip.bar) -> [String] {
        var out: [String] = []
        for entry in entries.reversed() {
            guard ViewSinceLastTip.between(now, lastTip: entry.signature, newView: bar) == .same else { break }
            if !out.contains(entry.tip) { out.append(entry.tip) }
            if out.count == 3 { break }
        }
        return out
    }
}

/// One tip as shown. A suggested change is shown only once the app has
/// found its value on the camera's own list; it's never sent to the camera
/// unless you press Apply.
public struct CoachTip: Sendable, Equatable, Codable, Identifiable {
    public enum Priority: String, Sendable, Codable, CaseIterable {
        case exposure, focus, composition, stability, light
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
    /// The guide sent with it, such as "Studio guide, built in".
    public var guide: String?

    public init(id: UUID = UUID(), at: Date = Date(), mode: ShootingMode, tip: String, reason: String, priority: Priority,
                change: CoachChange?, changeNote: String?, model: String, seconds: Double, sawPicture: Bool,
                guide: String? = nil) {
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
        self.guide = guide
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

    public static let schema = makeSchema(settings: CoachControl.Key.allCases)

    /// The priorities the model may write.
    public static let priorities = ["exposure", "focus", "composition", "stability", "light", "none"]

    /// The values "setting" may take: "none" and the settings that may change.
    public static func settingNames(_ keys: [CoachControl.Key]) -> [String] {
        ["none"] + CoachControl.Key.allCases.filter { keys.contains($0) }.map(\.name)
    }

    public static func makeSchema(settings keys: [CoachControl.Key]) -> JSONValue {
        let priorityList: JSONValue = .array(priorities.map { JSONValue.string($0) })
        let settingList: JSONValue = .array(settingNames(keys).map { JSONValue.string($0) })
        return [
            "type": "object",
            "additionalProperties": false,
            "required": ["tip", "reason", "priority", "setting", "value"],
            "properties": [
                "tip": ["type": "string", "description": "One short, specific sentence, under 20 words."],
                "reason": ["type": "string", "description": "The reading or what the picture shows that the tip is based on, in a few words."],
                "priority": ["type": "string", "enum": priorityList],
                "setting": ["type": "string", "enum": settingList],
                "value": ["type": "string", "description": "The new value for that setting, or empty when setting is none."],
            ],
        ]
    }

    public static let schemaInWords = makeSchemaInWords(settings: CoachControl.Key.allCases)

    public static func makeSchemaInWords(settings keys: [CoachControl.Key]) -> String {
        """
        Reply with one JSON object and nothing else, with exactly these keys: "tip" (one short sentence), \
        "reason" (a few words), "priority" (\(CoachWords.or(priorities))), \
        "setting" (\(CoachWords.or(settingNames(keys)))) and \
        "value" (the new value, or "" when setting is "none").
        """
    }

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
    /// its last tip unless something changed. 3: a kind of photography's
    /// guide goes with it (Studio's), and a studio lit by flash gets no
    /// exposure compensation or ISO tips. 4: the prompt says whether the
    /// camera points at the same view as for the last tip, and the coach
    /// keeps to its last tip only on the same view. 5: last tips go only
    /// with the same view, each once.
    public static let version = 5
    /// Tips are short, so they arrive in well under a second of writing time.
    public static let maxTokens = 160

    public static let system = """
        You coach a photographer using a Pentax camera in live view. You get the live view picture (small and \
        compressed, so judge exposure from the readings, not from noise or softness), readings the app measured \
        exactly from that frame, the problems the app found by checking those readings against fixed limits, the \
        camera's settings read over USB, what they're shooting, and your last few tips on this view. Give the one tip that would \
        improve this photo most right now. If the app found problems, the tip deals with the most important one. If \
        it found none, exposure, focus and level are fine: don't invent a problem with them; suggest something about \
        composition, light or what matters for this kind of photo, or say it looks right. You're told whether the \
        camera points at the same view as for your last tip. On the same view, be consistent: if your last tip \
        still applies (the photographer hasn't acted on it and the readings and settings haven't changed much), give \
        that advice again rather than a different one, and never reverse a setting you just suggested (such as \
        +0.3 EV right after -0.3 EV) unless a problem the app found now points the other way. When the camera now \
        points at a different view, you get no last tips: look at this picture afresh and give the tip it needs. "tip": one short, \
        specific sentence under 20 words, such as \
        "Sky is clipping, try -0.7 EV" or "Level the horizon, it drops to the right". "reason": the reading or what \
        the picture shows that the tip rests on, in a few words. "priority": exposure, focus, composition, \
        stability or light (where the lights are placed), or "none" when nothing needs changing; then say briefly \
        that it looks right. If the tip changes \
        exposure compensation, aperture, shutter speed, ISO or white balance, put that setting in "setting" and the \
        new value in "value", only for a setting marked changeable and only a value inside its listed range; \
        otherwise "setting" is "none" and "value" is "". Never suggest taking the photo for them. Use only numbers \
        that are in the readings, the settings or your "value". Follow the photographer's own notes.
        """

    /// The system text, with the guide for this kind of photography after it.
    public static func systemText(_ input: CoachInput) -> String {
        guard let guide = input.guide, !guide.isEmpty else { return system }
        return system + "\n\n" + CoachWords.guideIntro(input.mode) + "\n\n" + guide
    }

    /// The settings the model sees: the ones the app can name, without
    /// codes, serial numbers or file names, then what can change and its range.
    public static func settingsText(_ input: CoachInput) -> String {
        var lines = input.settings.filter(\.known).map { "- \($0.name): \($0.value)" }
        for control in input.controls where input.settingKeys.contains(control.key) {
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
        text += "Shooting: \(input.mode.promptText)\n"
        if let light = input.studioLight { text += light.promptLine(liveView: true) + "\n" }
        text += "\nReadings from this live view frame:\n"
        text += CoachText.lines(input.readings, mode: input.mode).map { "- " + $0 }.joined(separator: "\n") + "\n\n"
        // The same checks as the warnings on screen, so the tip and the
        // warnings agree, and small changes in the readings don't flip it.
        let problems = CoachWarnings.make(input.readings, mode: input.mode, studioLight: input.studioLight).map(\.text)
        text += "Problems the app found:\n"
        let none = input.studioLight == .strobes ? "- None: focus and level are within the limits (exposure isn't judged from live view under flash).\n\n"
                                                 : "- None: exposure, focus and level are within the limits.\n\n"
        text += problems.isEmpty ? none : problems.map { "- " + $0 }.joined(separator: "\n") + "\n\n"
        text += "The camera's settings right now:\n" + settingsText(input) + "\n"
        let notes = input.preferences.trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty { text += "\nThe photographer's own notes: \(notes)\n" }
        switch input.view {
        case .same?: text += "\nThe view: the camera points at the same view as for your last tip.\n"
        case .changed?: text += "\nThe view: the camera now points at a different view from your last tip's, so judge this picture afresh.\n"
        case nil: break
        }
        // Tips about another view anchor the model on them, so they go only
        // with the same view.
        if input.view != .changed, !input.recentTips.isEmpty {
            text += "\nYour last tips on this view, newest first (the first is on screen now):\n"
            text += input.recentTips.prefix(3).map { "- " + $0 }.joined(separator: "\n") + "\n"
        }
        if inWords { text += "\n" + CoachReply.makeSchemaInWords(settings: input.settingKeys) }
        return text
    }

    public static func messages(_ input: CoachInput, picture: Bool, inWords: Bool) -> [ChatMessage] {
        var parts: [ChatMessage.Part] = []
        if picture, let frame = input.frame { parts.append(.jpeg(frame)) }
        parts.append(.text(userText(input, inWords: inWords)))
        return [ChatMessage(.system, systemText(input)), ChatMessage(.user, parts: parts)]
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
                                      jsonSchema: useSchema ? (name: "coach_tip", schema: CoachReply.makeSchema(settings: input.settingKeys)) : nil)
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
                                     seconds: Date().timeIntervalSince(start), sawPicture: usePicture, guide: input.guideLabel))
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
        // The guide's numbers count as given: the sync speed, a 3:1 ratio.
        if let guide = input.guide { given += CoachNumbers.find(in: guide) }
        if !reply.noChange { given += CoachNumbers.find(in: reply.value) }
        let unknown = CoachNumbers.unknown(in: reply.tip + " " + reply.reason, given: given)
        if !unknown.isEmpty { return .failure(.newNumbers(unknown)) }
        guard !reply.noChange else { return .success(Checked(reply: reply, change: nil, changeNote: nil)) }
        if let key = CoachControl.Key(name: reply.setting), !input.settingKeys.contains(key) {
            return .success(Checked(reply: reply, change: nil, changeNote: CoachWords.notUnderFlash(key)))
        }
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

/// Words shared by the live view coach and Photo Review.
public enum CoachWords {
    /// "\"a\", \"b\" or \"c\"".
    public static func or(_ words: [String]) -> String {
        let quoted = words.map { "\"\($0)\"" }
        guard quoted.count > 1 else { return quoted.first ?? "" }
        return quoted.dropLast().joined(separator: ", ") + " or " + quoted.last!
    }

    /// What the model is told before a guide.
    public static func guideIntro(_ mode: ShootingMode) -> String {
        """
        The photographer's guide for \(mode.name.lowercased()) photography follows. Use it to judge the picture and \
        to word your advice, and follow it where it says what to leave out. Its examples show the tone and depth \
        wanted; don't copy them unless they fit this picture. Where the guide and the rules above differ on the \
        reply's form, the rules above win.
        """
    }

    /// Why a setting isn't offered in a studio lit by flash.
    public static func notUnderFlash(_ key: CoachControl.Key) -> String {
        "Its \(CoachChangeProblem.lower(key.name)) change wasn't offered: with flash, the light's power and the aperture set the exposure."
    }
}
