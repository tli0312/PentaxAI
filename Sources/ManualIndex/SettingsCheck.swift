import AIClient
import Foundation

// The Settings Check: you say what you're about to shoot, the model reads
// the camera's current settings and flags the ones that don't fit, and the
// app finds the manual page that shows how to change each one. It only
// reads; you change the settings on the camera.

/// What you're about to shoot.
public struct ShootingPlan: Sendable, Equatable {
    public enum Scene: String, Sendable, CaseIterable, Identifiable {
        case ownWords, landscape, astro, macro, portrait
        case sports, street, blackAndWhite, wildlife, studio

        public var id: String { rawValue }

        /// The two rows of the picker, five each, in the same places as the
        /// shooting types on Live View and Photo Review, with "My own words"
        /// where they have General.
        public static let firstRow: [Scene] = [.ownWords, .landscape, .astro, .macro, .portrait]
        public static let secondRow: [Scene] = [.sports, .street, .blackAndWhite, .wildlife, .studio]

        /// The name on the picker.
        public var name: String {
            switch self {
            case .ownWords: return "My own words"
            case .landscape: return "Landscape"
            case .astro: return "Astro"
            case .macro: return "Macro"
            case .portrait: return "Portrait"
            case .sports: return "Sports"
            case .street: return "Street"
            case .blackAndWhite: return "B&W"
            case .wildlife: return "Wildlife"
            case .studio: return "Studio"
            }
        }

        /// What the model is told. Only the facts that come with the kind of
        /// shot; anything more comes from the owner's own words.
        var promptText: String {
            switch self {
            case .ownWords: return ""
            case .landscape: return "a landscape"
            case .astro: return "stars and the night sky: a long exposure in the dark, usually from a tripod"
            case .macro: return "macro: a close-up where depth of field is very thin"
            case .portrait: return "a portrait of a person"
            case .sports: return "sports or other fast action"
            case .street: return "street photography: candid moments of people in public, usually handheld"
            case .blackAndWhite: return "black and white photography"
            case .wildlife: return "wildlife: an animal, often at a distance with a long lens"
            case .studio: return "studio photography: controlled lighting, often flash"
            }
        }
    }

    public var scene: Scene
    /// The owner's own words: the whole plan for "My own words", or more
    /// about the shot for the others, such as "handheld" or "indoors, no flash".
    public var details: String

    public init(scene: Scene, details: String = "") {
        self.scene = scene
        self.details = details
    }

    private var trimmedDetails: String { details.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// False for "My own words" with nothing typed.
    public var isComplete: Bool { scene != .ownWords || !trimmedDetails.isEmpty }

    /// The plan in one line, for the model and the result's title.
    public var text: String {
        let words = trimmedDetails
        switch scene {
        case .ownWords: return words
        default: return words.isEmpty ? scene.promptText : scene.promptText + ". The owner adds: " + words
        }
    }

    /// The short title, such as "Astro" or "birds in flight".
    public var title: String {
        scene == .ownWords ? trimmedDetails : scene.name
    }
}

extension CameraSetting.Key {
    /// Words to search the manual with for the page that shows how to change
    /// this setting. Nil for what the menus can't change (the lens).
    public var manualTerms: String? {
        switch self {
        case .exposureMode: return "exposure mode dial"
        case .aperture: return "aperture value"
        case .shutter: return "shutter speed"
        case .iso: return "ISO sensitivity"
        case .exposureComp: return "exposure compensation"
        case .whiteBalance: return "White Balance"
        case .whiteBalanceAdjust: return "White Balance fine adjustment"
        case .focus: return "focus mode switch AF mode AF.S AF.C"
        case .afArea: return "AF Active Area"
        case .metering: return "AE Metering"
        case .shakeReduction: return "Shake Reduction"
        case .drive: return "Drive Mode"
        case .bracketing: return "Exposure Bracketing"
        case .fileFormat: return "File Format RAW JPEG"
        case .jpegQuality: return "JPEG Quality"
        case .jpegSize: return "JPEG Recorded Pixels"
        case .customImage: return "Custom Image"
        case .colorSpace: return "Color Space"
        case .flashMode: return "Flash Mode"
        case .flashComp: return "Flash Exposure Compensation"
        case .autoISO: return "ISO AUTO setting range"
        case .lens, .focalLength, .lensApertures: return nil
        }
    }
}

/// One setting the review flags, as shown: the value now comes from the
/// camera, never from the model.
public struct SettingsFinding: Sendable, Equatable, Identifiable {
    public var id: CameraSetting.Key { key }
    public var key: CameraSetting.Key
    /// As the camera reported it.
    public var now: String
    /// What to set it to, in the model's words.
    public var changeTo: String
    /// Why it matters for this shot.
    public var why: String
    /// True when it will likely spoil the shot; false when it's worth a look.
    public var mustChange: Bool

    public init(key: CameraSetting.Key, now: String, changeTo: String, why: String, mustChange: Bool) {
        self.key = key
        self.now = now
        self.changeTo = changeTo
        self.why = why
        self.mustChange = mustChange
    }

    public var name: String { key.name }

    /// The question for the manual: how to make this change.
    public var manualQuestion: String {
        let to = changeTo.trimmingCharacters(in: .whitespaces)
        return to.isEmpty ? "How do I change the \(name) setting?" : "How do I set \(name) to \(to)?"
    }

    /// What the manual is searched with: the setting's own words in the
    /// manual and the value to set. Nil when the menus can't change it.
    public var manualSearch: String? {
        guard let terms = key.manualTerms else { return nil }
        let to = changeTo.trimmingCharacters(in: .whitespaces)
        return to.isEmpty ? terms : terms + " " + to
    }
}

/// The top of a check: how this kind of photo is taken and the settings
/// that matter most for it, before the findings one by one. Each key
/// setting the camera reported shows its value now, from the camera, and
/// whether it fits or has a finding below.
public struct SettingsOverview: Sendable, Equatable {
    public struct KeySetting: Sendable, Equatable, Identifiable {
        public enum Status: Sendable, Equatable {
            /// The camera reported it and the review didn't flag it.
            case fits
            /// A finding below says to change it.
            case change
            /// A finding below says it's worth a look.
            case check
            /// Not one of the settings the app read, such as a tripod.
            case notRead
        }

        public var id: String { name }
        /// The setting's name as the app shows it, or the model's words
        /// when it isn't one the camera reported.
        public var name: String
        /// What to aim for, in the model's words.
        public var aim: String
        public var key: CameraSetting.Key?
        /// As the camera reported it; nil when it isn't one it reported.
        public var now: String?
        public var status: Status

        public init(name: String, aim: String, key: CameraSetting.Key? = nil, now: String? = nil, status: Status) {
            self.name = name
            self.aim = aim
            self.key = key
            self.now = now
            self.status = status
        }
    }

    /// Two or three sentences on how to take this kind of photo.
    public var approach: String
    public var keySettings: [KeySetting]

    public init(approach: String, keySettings: [KeySetting]) {
        self.approach = approach
        self.keySettings = keySettings
    }

    public var isEmpty: Bool { approach.isEmpty && keySettings.isEmpty }
}

/// A finished check.
public struct SettingsCheckResult: Sendable, Equatable {
    public var plan: ShootingPlan
    public var camera: CameraSnapshot
    /// How to take this kind of photo and its key settings, shown first.
    /// Nil when the model wrote none.
    public var overview: SettingsOverview?
    /// One sentence on how ready the camera is for the shot.
    public var summary: String
    public var findings: [SettingsFinding]
    /// Why some of the model's findings weren't shown, when some weren't.
    public var leftOut: String?
    public var model: String
    public var seconds: Double

    public init(plan: ShootingPlan, camera: CameraSnapshot, overview: SettingsOverview? = nil, summary: String,
                findings: [SettingsFinding], leftOut: String? = nil, model: String, seconds: Double) {
        self.plan = plan
        self.camera = camera
        self.overview = overview
        self.summary = summary
        self.findings = findings
        self.leftOut = leftOut
        self.model = model
        self.seconds = seconds
    }

    /// The settings the model was given and didn't flag.
    public var fits: [CameraSetting] {
        let flagged = Set(findings.map(\.key))
        return camera.known.filter { !flagged.contains($0.key) }
    }

    /// Settings the camera reported as codes the app can't name yet: the
    /// model never saw them, so they weren't checked.
    public var notChecked: [CameraSetting] { camera.settings.filter { !$0.known } }
}

public enum SettingsCheckOutcome: Sendable, Equatable {
    case checked(SettingsCheckResult)
    case unavailable(String)
}

/// What the model writes for a settings check.
public struct SettingsReview: Codable, Sendable, Equatable {
    public struct Finding: Codable, Sendable, Equatable {
        public var setting: String
        public var changeTo: String
        public var why: String
        /// "change" or "check".
        public var level: String

        public init(setting: String, changeTo: String, why: String, level: String) {
            self.setting = setting
            self.changeTo = changeTo
            self.why = why
            self.level = level
        }

        private enum CodingKeys: String, CodingKey {
            case setting, why, level
            case changeTo = "change_to"
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            setting = (try c.decodeIfPresent(String.self, forKey: .setting) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            changeTo = ((try? c.decodeIfPresent(String.self, forKey: .changeTo)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            why = ((try? c.decodeIfPresent(String.self, forKey: .why)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            level = ((try? c.decodeIfPresent(String.self, forKey: .level)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
    }

    /// One of the settings that matter most for this kind of shot.
    public struct KeySetting: Codable, Sendable, Equatable {
        public var setting: String
        public var aim: String

        public init(setting: String, aim: String) {
            self.setting = setting
            self.aim = aim
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            setting = ((try? c.decodeIfPresent(String.self, forKey: .setting)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            aim = ((try? c.decodeIfPresent(String.self, forKey: .aim)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }

        private enum CodingKeys: String, CodingKey { case setting, aim }
    }

    /// How to take this kind of photo, in two or three sentences.
    public var approach: String
    public var keySettings: [KeySetting]
    public var summary: String
    public var findings: [Finding]

    public init(approach: String = "", keySettings: [KeySetting] = [], summary: String, findings: [Finding]) {
        self.approach = approach
        self.keySettings = keySettings
        self.summary = summary
        self.findings = findings
    }

    /// A reply without the overview, as from an older prompt, still reads.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        approach = ((try? c.decodeIfPresent(String.self, forKey: .approach)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        keySettings = (try? c.decodeIfPresent([KeySetting].self, forKey: .keySettings)) ?? []
        summary = ((try? c.decodeIfPresent(String.self, forKey: .summary)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        findings = try c.decodeIfPresent([Finding].self, forKey: .findings) ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case approach, summary, findings
        case keySettings = "key_settings"
    }

    public static let schema: JSONValue = [
        "type": "object",
        "additionalProperties": false,
        "required": ["approach", "key_settings", "summary", "findings"],
        "properties": [
            "approach": ["type": "string",
                         "description": "Two or three plain sentences on how to take this kind of photo: the technique and what matters most."],
            "key_settings": [
                "type": "array",
                "items": [
                    "type": "object",
                    "additionalProperties": false,
                    "required": ["setting", "aim"],
                    "properties": [
                        "setting": ["type": "string", "description": "The setting's name as listed, or another thing that matters, such as a tripod."],
                        "aim": ["type": "string", "description": "What to aim for, in a few words."],
                    ],
                ],
                "description": "The three to five settings that matter most for this kind of shot, most important first.",
            ],
            "summary": ["type": "string",
                        "description": "One sentence on how ready the camera is for this shot."],
            "findings": [
                "type": "array",
                "items": [
                    "type": "object",
                    "additionalProperties": false,
                    "required": ["setting", "change_to", "why", "level"],
                    "properties": [
                        "setting": ["type": "string", "description": "The setting's name exactly as listed."],
                        "change_to": ["type": "string", "description": "What to set it to, in a few words."],
                        "why": ["type": "string", "description": "One or two sentences on why it matters for this shot."],
                        "level": ["type": "string", "enum": ["change", "check"],
                                  "description": "change: it will likely spoil the shot. check: worth a look."],
                    ],
                ],
                "description": "Only the settings that don't fit the shot or are worth a look, most important first, at most 8.",
            ],
        ],
    ]

    public static let schemaInWords = """
        Reply with one JSON object and nothing else, with exactly these keys:
        "approach" (string: two or three plain sentences on how to take this kind of photo),
        "key_settings" (array of the three to five settings that matter most for this kind of shot, most important
        first, each an object with "setting" (its name as listed, or another thing that matters, such as a tripod)
        and "aim" (what to aim for, in a few words)),
        "summary" (string: one sentence on how ready the camera is for this shot),
        "findings" (array, most important first, at most 8, each an object with
        "setting" (the setting's name exactly as listed), "change_to" (what to set it to, in a few words),
        "why" (one or two sentences on why it matters for this shot) and "level" ("change" or "check")).
        """

    /// Reads a reply: a JSON object on its own, in a ```json block, or with words around it.
    public static func decode(_ text: String) throws -> SettingsReview {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
              let review = try? JSONDecoder().decode(SettingsReview.self, from: Data(String(text[start...end]).utf8)) else {
            throw SettingsProblem.notJSON
        }
        return review
    }
}

/// Why a review, or one of its findings, wasn't used.
public enum SettingsProblem: Error, Equatable, CustomStringConvertible {
    case notJSON
    case unknownSetting(String)
    case sameAsNow(String)
    case newNumbers(setting: String, numbers: [String])
    case summaryNumbers([String])

    public var description: String {
        switch self {
        case .notJSON: return "the reply wasn't the JSON asked for"
        case .unknownSetting(let name): return "\"\(name)\" isn't one of the settings listed"
        case .sameAsNow(let name): return "\(name) is already set that way"
        case .newNumbers(let setting, let numbers):
            return "the note on \(setting) used \(numbers.joined(separator: ", ")), which isn't in the settings, the plan or its change_to"
        case .summaryNumbers(let numbers):
            return "the summary used \(numbers.joined(separator: ", ")), which isn't in the settings or the plan"
        }
    }
}

/// The prompt for a settings check.
public enum SettingsPrompt {
    /// 2: an overview first, with how to take this kind of photo and its key settings.
    public static let version = 2
    public static let maxFindings = 8
    public static let maxKeySettings = 5

    public static let system = """
        You check a Pentax camera's settings for the shot its owner is about to take. You get the settings the \
        camera reports right now, read over USB, and what the owner plans to shoot. Start with an overview: \
        "approach" is two or three plain sentences on how to take this kind of photo, such as the technique, the \
        light and what matters most; "key_settings" lists the three to five settings that matter most for this \
        kind of shot, most important first, each with "setting" (its name exactly as listed where it is one; it \
        may also be something the list lacks, such as a tripod) and "aim" (what to aim for, in a few words, such \
        as "f/8 to f/11" or "the lowest ISO"). Numbers in the overview are general guidance for this kind of \
        shot. Where a key setting also has a finding, its aim agrees with that finding's "change_to". Don't \
        describe the camera's current values in the overview; the app shows them. In "findings", list only the \
        settings that don't fit that shot or are worth a second look, most important first, at most 8. For each: \
        "setting" is the setting's name exactly as listed; "change_to" is what to set it to, in a few words, using \
        the camera's own names for options where you can (such as AF.C, Off or RAW); "why" is one or two plain \
        sentences on why it matters for this shot; "level" is "change" when it will likely spoil the shot and \
        "check" when it's only worth a look. Don't flag a setting that already fits, and don't suggest the value \
        it already has. Don't repeat the current value in "why"; the app shows it. In "why", use only numbers that \
        are in the settings, the plan or that finding's "change_to". Lens, focal length and lens aperture range can't be \
        changed in the menus: flag them only as "check", with "change_to" naming what would suit the shot better. \
        In "summary", one sentence on how ready the camera is for the shot, with no numbers. If everything fits, \
        leave "findings" empty and say so in "summary".
        """

    /// The settings the model is given: the ones the app can name, as
    /// "- Name: value", with no code, serial number or file name.
    public static func settingsText(_ camera: CameraSnapshot) -> String {
        camera.known.map { "- \($0.name): \($0.value)" }.joined(separator: "\n")
    }

    public static func messages(plan: ShootingPlan, camera: CameraSnapshot, inWords: Bool) -> [ChatMessage] {
        var text = "Camera: \(camera.body)\n"
        text += "What the owner is about to shoot: \(plan.text)\n\n"
        text += "The camera's settings right now (read over USB):\n" + settingsText(camera) + "\n"
        if inWords { text += "\n" + SettingsReview.schemaInWords }
        return [ChatMessage(.system, system), ChatMessage(.user, text)]
    }
}

/// Asks the model to review the settings and checks what comes back. The
/// value each finding shows comes from the camera. A finding that names a
/// setting the model wasn't given, suggests the value the setting already
/// has, or uses a number from nowhere gets one more try; after that the
/// findings that pass are shown and the rest are left out.
public enum SettingsReviewer {
    public static func review(plan: ShootingPlan, camera: CameraSnapshot, model: String, client: ChatAnswering,
                              timeout: TimeInterval) async -> SettingsCheckOutcome {
        guard !model.trimmingCharacters(in: .whitespaces).isEmpty else {
            return .unavailable("No quick model is chosen under Settings > AI Server.")
        }
        guard plan.isComplete else { return .unavailable("Say what you're about to shoot first.") }
        guard !camera.known.isEmpty else { return .unavailable("The camera reported no settings the app can name.") }
        var useSchema = true
        var extra: [ChatMessage] = []
        var lastProblem = ""
        var attempts = 0
        let start = Date()
        while attempts < 2 {
            let base = SettingsPrompt.messages(plan: plan, camera: camera, inWords: !useSchema)
            let request = ChatRequest(model: model, messages: base + extra, temperature: 0.2, maxTokens: 1600,
                                      jsonSchema: useSchema ? (name: "settings_review", schema: SettingsReview.schema) : nil)
            let reply: ChatReply
            do {
                reply = try await client.chat(request, timeout: timeout)
            } catch let error as AIError {
                if case .http(let status, _) = error, status == 400 || status == 422, useSchema {
                    // The server didn't take the schema: ask in words. Not a try.
                    useSchema = false
                    continue
                }
                return .unavailable(error.description)
            } catch {
                return .unavailable(error.localizedDescription)
            }
            attempts += 1
            let review: SettingsReview
            do {
                review = try SettingsReview.decode(reply.text)
            } catch {
                lastProblem = SettingsProblem.notJSON.description
                extra = [ChatMessage(.assistant, reply.text),
                         ChatMessage(.user, "That reply can't be used: \(lastProblem). Answer again with only the JSON object.")]
                continue
            }
            let checked = check(review, plan: plan, camera: camera)
            if checked.problems.isEmpty || attempts == 2 {
                var leftOut: String?
                if !checked.problems.isEmpty {
                    leftOut = checked.problems.map(\.description).joined(separator: "; ")
                }
                let summary = checked.summaryProblem == nil ? review.summary.trimmingCharacters(in: .whitespacesAndNewlines) : ""
                return .checked(SettingsCheckResult(
                    plan: plan, camera: camera,
                    overview: overview(review, findings: checked.findings, camera: camera),
                    summary: summary.isEmpty ? defaultSummary(checked.findings) : summary,
                    findings: checked.findings, leftOut: leftOut, model: reply.model,
                    seconds: Date().timeIntervalSince(start)))
            }
            lastProblem = checked.problems.map(\.description).joined(separator: "; ")
            extra = [
                ChatMessage(.assistant, reply.text),
                ChatMessage(.user, "Part of that review can't be used: \(lastProblem). Write the whole review again, naming settings exactly as listed and using only numbers from the settings, the plan or that finding's change_to."),
            ]
        }
        return .unavailable("No review from the AI server: \(lastProblem).")
    }

    private static func defaultSummary(_ findings: [SettingsFinding]) -> String {
        if findings.isEmpty { return "Nothing to change: the settings the app could read fit this shot." }
        return findings.contains(where: \.mustChange) ? "Change the settings marked below before you shoot."
            : "A few settings are worth a look before you shoot."
    }

    /// The overview, with each key setting the camera reported matched to its
    /// value now and to any finding on it. Empty items and repeats are left
    /// out. Nil when the model wrote none.
    public static func overview(_ review: SettingsReview, findings: [SettingsFinding],
                                camera: CameraSnapshot) -> SettingsOverview? {
        let given = camera.known
        var items: [SettingsOverview.KeySetting] = []
        for item in review.keySettings where !item.setting.isEmpty {
            var shown = SettingsOverview.KeySetting(name: item.setting, aim: item.aim, status: .notRead)
            if let setting = given.first(where: { matches(item.setting, $0.key) }) {
                shown.name = setting.name
                shown.key = setting.key
                shown.now = setting.value
                if let finding = findings.first(where: { $0.key == setting.key }) {
                    shown.status = finding.mustChange ? .change : .check
                } else {
                    shown.status = .fits
                }
            }
            guard !items.contains(where: { simple($0.name) == simple(shown.name) }) else { continue }
            items.append(shown)
            if items.count == SettingsPrompt.maxKeySettings { break }
        }
        let overview = SettingsOverview(approach: review.approach, keySettings: items)
        return overview.isEmpty ? nil : overview
    }

    /// The findings that pass the checks, and what was wrong with the rest.
    public static func check(_ review: SettingsReview, plan: ShootingPlan, camera: CameraSnapshot)
        -> (findings: [SettingsFinding], problems: [SettingsProblem], summaryProblem: SettingsProblem?) {
        let given = camera.known
        let base = Set(given.flatMap { CameraSnapshot.numbers(in: $0.value) } + CameraSnapshot.numbers(in: camera.body)
                       + CameraSnapshot.numbers(in: plan.text))
        var findings: [SettingsFinding] = []
        var problems: [SettingsProblem] = []
        for item in review.findings {
            guard let setting = given.first(where: { matches(item.setting, $0.key) }) else {
                problems.append(.unknownSetting(item.setting))
                continue
            }
            // The first finding on a setting wins.
            if findings.contains(where: { $0.key == setting.key }) { continue }
            if sameValue(item.changeTo, setting.value) {
                problems.append(.sameAsNow(setting.name))
                continue
            }
            let allowed = base.union(CameraSnapshot.numbers(in: item.changeTo))
            var unknown: [String] = []
            for n in CameraSnapshot.numbers(in: item.why) where !allowed.contains(n) && !unknown.contains(n) { unknown.append(n) }
            if !unknown.isEmpty {
                problems.append(.newNumbers(setting: setting.name, numbers: unknown))
                continue
            }
            findings.append(SettingsFinding(key: setting.key, now: setting.value, changeTo: item.changeTo, why: item.why,
                                            mustChange: item.level == "change"))
            if findings.count == SettingsPrompt.maxFindings { break }
        }
        // Counts like "2 settings" are fine in the summary; other numbers aren't.
        var summaryUnknown: [String] = []
        for n in CameraSnapshot.numbers(in: review.summary) where !base.contains(n) && !(n.count == 1 && n.allSatisfy(\.isNumber)) {
            if !summaryUnknown.contains(n) { summaryUnknown.append(n) }
        }
        let summaryProblem = summaryUnknown.isEmpty ? nil : SettingsProblem.summaryNumbers(summaryUnknown)
        if let summaryProblem { problems.append(summaryProblem) }
        return (findings, problems, summaryProblem)
    }

    /// Whether the model's name is this setting: its name as listed, any
    /// case, or the app's own key.
    public static func matches(_ name: String, _ key: CameraSetting.Key) -> Bool {
        let n = simple(name)
        return !n.isEmpty && (n == simple(key.name) || n == simple(key.rawValue))
    }

    /// Whether a suggested value is the value the setting already has:
    /// "Off" for "Off", "MF" or "Manual focus" for "Manual focus (MF)".
    public static func sameValue(_ suggested: String, _ now: String) -> Bool {
        let s = simple(suggested)
        guard !s.isEmpty else { return false }
        var forms: Set<String> = [simple(now)]
        let withoutParens = now.replacingOccurrences(of: #"\s*\([^)]*\)"#, with: "", options: .regularExpression)
        forms.insert(simple(withoutParens))
        if let regex = try? NSRegularExpression(pattern: #"\(([^)]*)\)"#) {
            for match in regex.matches(in: now, range: NSRange(now.startIndex..., in: now)) {
                if let r = Range(match.range(at: 1), in: now) { forms.insert(simple(String(now[r]))) }
            }
        }
        return forms.contains(s)
    }

    /// Letters and digits only, lower case.
    static func simple(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}
