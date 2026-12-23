import AIClient
import Foundation
import ManualIndex

/// One lens Lens Pick suggests, with why and an aperture to start from.
public struct LensChoice: Sendable, Equatable {
    public var option: LensOption
    public var reason: String
    /// The suggested f-number, shown as text. Nil when none passed the checks.
    public var aperture: Double?

    public init(option: LensOption, reason: String, aperture: Double?) {
        self.option = option
        self.reason = reason
        self.aperture = aperture
    }

    /// "f/8", or nil.
    public var apertureText: String? { aperture.map { "f/" + LensOptions.stop($0) } }

    /// The short notes under a choice: on the camera, the teleconverter, crop
    /// mode, the aperture ring, manual focus for action.
    public func notes(scene: ShootingPlan.Scene) -> [String] {
        var out: [String] = []
        if option.mounted { out.append("Already on the camera.") }
        if let tc = option.teleconverter {
            let stops = max(1, Int(tc.stopsLost.rounded()))
            out.append("Fit the \(tc.name): together they give \(option.focalText) at \(option.apertureText), for \(stops) \(stops == 1 ? "stop" : "stops") less light.")
        }
        if option.cropMode {
            out.append("The K-1 switches to crop mode with this APS-C lens, so photos are about 15 MP.")
        }
        if option.apertureOnRing, apertureText != nil { out.append("Set the aperture on the lens ring.") }
        if !option.autofocus, [.sports, .wildlife].contains(scene) {
            out.append("It focuses by hand, which is hard with fast subjects.")
        }
        return out
    }
}

/// What Lens Pick came back with.
public struct LensPickResult: Sendable, Equatable {
    public enum Source: Sendable, Equatable {
        case ai(model: String)
        /// No AI pick: the rules picked, and why the AI didn't.
        case rules(why: String)
    }

    public var plan: ShootingPlan
    public var format: CameraFormat
    /// The connected body, or nil when the format was chosen by hand.
    public var body: String?
    public var pick: LensChoice
    public var runnerUp: LensChoice?
    public var source: Source
    /// Parts of the AI's answer that didn't pass the checks.
    public var leftOut: String?
    /// A lens on the camera that won a close call.
    public var mountedWon: Bool
    public var seconds: Double

    public init(plan: ShootingPlan, format: CameraFormat, body: String?, pick: LensChoice, runnerUp: LensChoice?,
                source: Source, leftOut: String? = nil, mountedWon: Bool = false, seconds: Double = 0) {
        self.plan = plan
        self.format = format
        self.body = body
        self.pick = pick
        self.runnerUp = runnerUp
        self.source = source
        self.leftOut = leftOut
        self.mountedWon = mountedWon
        self.seconds = seconds
    }
}

// MARK: Rules

/// Picks from the bag by simple rules for each photo type, with no AI:
/// Landscape the widest lens, preferring weather sealed; Astro the fastest
/// wide prime; Macro a macro lens; Portrait the fastest lens from 50 to 135mm
/// equivalent; Sports and Wildlife the longest autofocus reach, with a
/// teleconverter where it fits; Street a small prime from 28 to 50mm
/// equivalent; Studio 50 to 105mm equivalent; everything else the most
/// versatile zoom. A lens on the camera wins a close call.
public enum LensRules {
    /// How close a mounted lens must come to the best to win: within 10%.
    public static let closeCall = 0.9

    public static func pick(plan: ShootingPlan, options: [LensOption], format: CameraFormat, body: String?,
                            why: String) -> LensPickResult? {
        guard let ranking = ranked(scene: plan.scene, options: options) else { return nil }
        let (best, runner, mountedWon) = ranking
        let pick = LensChoice(option: best, reason: reason(scene: plan.scene, option: best, mountedWon: mountedWon),
                              aperture: aperture(scene: plan.scene, option: best))
        let second = runner.map { LensChoice(option: $0, reason: reason(scene: plan.scene, option: $0, mountedWon: false),
                                             aperture: aperture(scene: plan.scene, option: $0)) }
        return LensPickResult(plan: plan, format: format, body: body, pick: pick, runnerUp: second,
                              source: .rules(why: why), mountedWon: mountedWon)
    }

    /// The best option, a runner-up on another lens, and whether the lens on
    /// the camera won a close call.
    public static func ranked(scene: ShootingPlan.Scene, options: [LensOption]) -> (LensOption, LensOption?, Bool)? {
        let scored = options.map { ($0, score(scene: scene, option: $0)) }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.name < $1.0.name }
        guard var best = scored.first else { return nil }
        var mountedWon = false
        if !best.0.mounted, let mounted = scored.first(where: { $0.0.mounted }), mounted.1 >= best.1 * closeCall, mounted.1 > 0 {
            best = mounted
            mountedWon = true
        }
        let runner = scored.first { $0.0.lens.id != best.0.lens.id }?.0
            ?? scored.first { $0.0.id != best.0.id }?.0
        return (best.0, runner, mountedWon)
    }

    /// Higher is better. Every option gets a score, so a bag with no ideal
    /// lens still gets its closest fit.
    public static func score(scene: ShootingPlan.Scene, option o: LensOption) -> Double {
        var s: Double
        switch scene {
        case .landscape:
            s = 1000 / o.equivalentMin
            if o.fisheye { s *= 0.5 }
            if o.sealed { s *= 1.1 }
        case .astro:
            s = 100 / (o.apertureWide * o.apertureWide)
            s *= o.isPrime ? 1.2 : 1
            s *= o.equivalentMin <= 35 ? 1 : (o.equivalentMin <= 50 ? 0.6 : 0.2)
            s *= 1 + max(0, 35 - o.equivalentMin) / 500
            if o.fisheye { s *= 0.8 }
        case .macro:
            s = o.macro ? 100 + o.equivalentMax / 10 : 10 + o.equivalentMax / 100
        case .portrait:
            let focal = clamp(85 / o.crop, o)
            let eq = focal * o.crop
            s = 100 / o.widest(at: focal)
            s *= fit(eq, 50, 135, ideal: 85)
        case .sports, .wildlife:
            s = o.equivalentMax * (1 + 0.1 / o.apertureWideLong)
            if !o.autofocus { s *= 0.2 }
            if o.teleconverter != nil, scene == .sports { s *= 0.95 }
        case .street:
            let focal = clamp(35 / o.crop, o)
            let eq = focal * o.crop
            s = 100 * fit(eq, 28, 50, ideal: 35)
            s *= o.isPrime ? 1.3 : 1
            let name = o.lens.name.uppercased()
            if name.contains("LIMITED") || name.contains("XS") { s *= 1.1 }
            if o.teleconverter != nil { s *= 0.5 }
        case .studio:
            let focal = clamp(85 / o.crop, o)
            s = 100 * fit(focal * o.crop, 50, 105, ideal: 85)
            if o.isPrime { s *= 1.05 }
            if o.teleconverter != nil { s *= 0.8 }
        case .ownWords, .blackAndWhite:
            s = o.equivalentMax / o.equivalentMin
            if o.sealed { s *= 1.05 }
            if o.teleconverter != nil { s *= 0.5 }
        }
        // A full-frame lens beats an APS-C lens in the K-1's crop mode.
        if o.cropMode { s *= 0.85 }
        return s
    }

    /// The focal length of the option nearest to `focal`.
    private static func clamp(_ focal: Double, _ o: LensOption) -> Double { o.focalLength(clamped: focal) }

    /// 1 inside the range, falling off outside it, a little better near the ideal.
    private static func fit(_ eq: Double, _ low: Double, _ high: Double, ideal: Double) -> Double {
        let outside = eq < low ? log2(low / eq) : (eq > high ? log2(eq / high) : 0)
        let near = 1 - min(abs(log2(eq / ideal)), 1) * 0.2
        return max(0.05, 1 - outside) * near
    }

    /// The aperture to start from for this kind of shot, within the lens's range.
    public static func aperture(scene: ShootingPlan.Scene, option o: LensOption) -> Double {
        let wide = o.apertureWide
        let target: Double
        switch scene {
        case .landscape, .macro, .street, .studio, .blackAndWhite: target = 8
        case .astro, .sports, .wildlife: target = o.apertureWideLong > wide ? o.apertureWideLong : wide
        case .portrait: target = max(wide, 2)
        case .ownWords: target = 5.6
        }
        return min(max(LensOptions.nearestStop(target), wide), o.apertureNarrowest)
    }

    /// The rules' reason, in a sentence, using only the option's own numbers.
    public static func reason(scene: ShootingPlan.Scene, option o: LensOption, mountedWon: Bool) -> String {
        let frames = o.equivalentText.isEmpty ? "" : ", which \(o.equivalentText) on this camera"
        var text: String
        switch scene {
        case .landscape:
            text = "Your widest lens for the scene: \(o.focalText)\(frames)"
            if o.sealed { text += ", and it's weather sealed" }
        case .astro:
            text = "A fast, wide lens gathers the most starlight: \(o.focalText) at \(o.apertureText)\(frames)"
        case .macro:
            text = o.macro ? "A macro lens focuses close enough to fill the frame with a small subject: \(o.focalText)"
                : "None of your lenses is a macro lens; the \(o.focalText) is the closest fit"
        case .portrait:
            text = "A short telephoto with a wide aperture flatters faces and blurs the background: \(o.focalText) at \(o.apertureText)\(frames)"
        case .sports, .wildlife:
            text = "The most reach you have\(o.autofocus ? " with autofocus" : ""): \(o.focalText)\(frames)"
        case .street:
            text = "A small, unobtrusive lens near a natural view: \(o.focalText)\(frames)"
        case .studio:
            text = "A focal length that keeps faces and products in natural proportion: \(o.focalText)\(frames)"
        case .ownWords, .blackAndWhite:
            text = "Your most versatile lens covers the most situations: \(o.focalText)\(frames)"
        }
        text += "."
        if mountedWon { text += " It's already on the camera and suits the shot about as well as the alternatives." }
        return text
    }
}

// MARK: The AI's pick

/// The JSON reply Lens Pick asks for.
public struct LensPickReply: Codable, Equatable, Sendable {
    public struct Choice: Codable, Equatable, Sendable {
        public var lens: String
        public var reason: String
        public var aperture: String

        public init(lens: String, reason: String, aperture: String) {
            self.lens = lens
            self.reason = reason
            self.aperture = aperture
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            lens = (try c.decodeIfPresent(String.self, forKey: .lens) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            reason = (try c.decodeIfPresent(String.self, forKey: .reason) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            aperture = (try? c.decodeIfPresent(String.self, forKey: .aperture)) ?? ""
        }
    }

    public var pick: Choice
    public var runnerUp: Choice?

    private enum CodingKeys: String, CodingKey {
        case pick
        case runnerUp = "runner_up"
    }

    /// The schema, with only your lenses' ids allowed.
    public static func schema(ids: [String]) -> JSONValue {
        func choice(_ allowed: [String], _ what: String) -> JSONValue {
            [
                "type": "object",
                "additionalProperties": false,
                "required": ["lens", "reason", "aperture"],
                "properties": [
                    "lens": ["type": "string", "enum": .array(allowed.map { .string($0) }), "description": .string(what)],
                    "reason": ["type": "string", "description": "One or two plain sentences on why it suits this shot."],
                    "aperture": ["type": "string",
                                 "description": "The aperture to start from, such as \"f/8\", within that lens's range; empty if it doesn't matter."],
                ],
            ]
        }
        return [
            "type": "object",
            "additionalProperties": false,
            "required": ["pick", "runner_up"],
            "properties": [
                "pick": choice(ids, "The id of the best lens from the list."),
                "runner_up": choice(ids + ["none"], "The id of the next best lens, another one, or \"none\"."),
            ],
        ]
    }

    public static let schemaInWords = """
        Reply with one JSON object and nothing else, with exactly these keys:
        "pick" (an object with "lens" (the id of the best lens from the list, such as "L1"), "reason" (one or two \
        plain sentences on why it suits this shot) and "aperture" (the aperture to start from, such as "f/8", or "")),
        "runner_up" (the same kind of object for the next best lens, another id, or with "lens": "none").
        """

    /// Reads a reply: a JSON object on its own, in a ```json block, or with words around it.
    public static func decode(_ text: String) throws -> LensPickReply {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
              let reply = try? JSONDecoder().decode(LensPickReply.self, from: Data(String(text[start...end]).utf8)) else {
            throw LensPickProblem.notJSON
        }
        return reply
    }
}

/// Why a reply, or part of it, wasn't used.
public enum LensPickProblem: Error, Equatable, CustomStringConvertible {
    case notJSON
    case notYourLens(String)
    case apertureOutOfRange(lens: String, aperture: String)
    case newNumbers(lens: String, numbers: [String])

    public var description: String {
        switch self {
        case .notJSON: return "the reply wasn't the JSON asked for"
        case .notYourLens(let id): return "\"\(id)\" isn't one of the lenses listed"
        case .apertureOutOfRange(let lens, let aperture): return "\(aperture) is outside the range of \(lens)"
        case .newNumbers(let lens, let numbers):
            return "the reason for \(lens) used \(numbers.joined(separator: ", ")), which isn't in the list or the plan"
        }
    }

    /// Problems worth asking again for. An aperture out of range is just dropped.
    public var asksAgain: Bool {
        if case .apertureOutOfRange = self { return false }
        return true
    }
}

/// The prompt for Lens Pick.
public enum LensPickPrompt {
    public static let version = 1

    public static let system = """
        You pick the lens for a Pentax photographer's next shot. You get what they plan to shoot, their camera's \
        format and the lenses they own, each with an id. Pick only from that list, by id: never suggest a lens they \
        don't own, even if another lens would suit better. Give a "pick" and a "runner_up" (another lens, or "none" \
        when they own only one). For each: "reason" is one or two plain sentences on why it suits this shot; \
        "aperture" is the aperture to start from, such as "f/8", within that lens's range, or "" when it doesn't \
        matter. Lenses marked "on the camera now" win when they suit about as well as the best, and then say so. \
        On an APS-C camera, judge reach by the "frames like" focal lengths. A lens marked "crop mode" makes the K-1 \
        shoot in crop mode at about 15 MP, so prefer a full-frame lens when both suit. Manual focus lenses are hard \
        to use for fast action. A lens with a teleconverter is listed as its own entry, with the focal length and \
        aperture the pair gives. In "reason", use only numbers from the lens list or the plan.
        """

    /// One line per option, with a short id: "- L1: name | 70-200mm | widest F2.8 | ...".
    public static func lines(_ options: [LensOption], ids: [String]) -> String {
        zip(ids, options).map { id, o in
            var parts = [o.name, o.focalText]
            if !o.equivalentText.isEmpty { parts.append(o.equivalentText) }
            parts.append("widest \(o.apertureText)")
            parts.append("narrowest F\(LensOptions.stop(o.apertureNarrowest))")
            parts.append(o.autofocus ? "autofocus" : "manual focus")
            if o.apertureOnRing { parts.append("aperture set on the lens ring") }
            if o.macro { parts.append("macro") }
            if o.fisheye { parts.append("fisheye") }
            if o.sealed { parts.append("weather sealed") }
            if o.cropMode { parts.append("crop mode on this camera") }
            if o.mounted { parts.append("on the camera now") }
            return "- \(id): " + parts.joined(separator: " | ")
        }.joined(separator: "\n")
    }

    public static func ids(count: Int) -> [String] { (0..<count).map { "L\($0 + 1)" } }

    public static func cameraLine(format: CameraFormat, body: String?) -> String {
        if let body { return "Camera: \(body) (\(format.name.lowercased()))" }
        return "Camera: none connected; the owner will shoot \(format == .apsc ? "an APS-C" : "a full-frame") body"
    }

    public static func messages(plan: ShootingPlan, options: [LensOption], format: CameraFormat, body: String?,
                                inWords: Bool) -> [ChatMessage] {
        var text = cameraLine(format: format, body: body) + "\n"
        text += "What the owner is about to shoot: \(plan.text)\n\n"
        text += "The lenses they own:\n" + lines(options, ids: ids(count: options.count)) + "\n"
        if inWords { text += "\n" + LensPickReply.schemaInWords }
        return [ChatMessage(.system, system), ChatMessage(.user, text)]
    }
}

/// Asks the quick model for a pick and checks it: the lens must be one of
/// yours, the aperture within its range, and the reason's numbers from the
/// list or the plan. One more try when the lens or the numbers are wrong;
/// after that, or without a server, the rules pick and the card says so.
public enum LensPicker {
    public static func pick(plan: ShootingPlan, options: [LensOption], format: CameraFormat, body: String?,
                            model: String, client: ChatAnswering?, timeout: TimeInterval) async -> LensPickResult? {
        guard !options.isEmpty else { return nil }
        let start = Date()
        func rules(_ why: String) -> LensPickResult? {
            var result = LensRules.pick(plan: plan, options: options, format: format, body: body, why: why)
            result?.seconds = Date().timeIntervalSince(start)
            return result
        }
        guard let client else { return rules("No AI server is set up, so the pick came from simple rules.") }
        guard !model.trimmingCharacters(in: .whitespaces).isEmpty else {
            return rules("No quick model is chosen under Settings > AI Server, so the pick came from simple rules.")
        }
        guard plan.isComplete else { return nil }
        let ids = LensPickPrompt.ids(count: options.count)
        var useSchema = true
        var extra: [ChatMessage] = []
        var lastProblem = ""
        var attempts = 0
        while attempts < 2 {
            let base = LensPickPrompt.messages(plan: plan, options: options, format: format, body: body, inWords: !useSchema)
            let request = ChatRequest(model: model, messages: base + extra, temperature: 0.2, maxTokens: 800,
                                      jsonSchema: useSchema ? (name: "lens_pick", schema: LensPickReply.schema(ids: ids)) : nil)
            let reply: ChatReply
            do {
                reply = try await client.chat(request, timeout: timeout)
            } catch let error as AIError {
                if case .http(let status, _) = error, status == 400 || status == 422, useSchema {
                    // The server didn't take the schema: ask in words. Not a try.
                    useSchema = false
                    continue
                }
                return rules(error.description + " The pick came from simple rules.")
            } catch {
                return rules("The AI server didn't answer, so the pick came from simple rules.")
            }
            attempts += 1
            let parsed: LensPickReply
            do {
                parsed = try LensPickReply.decode(reply.text)
            } catch {
                lastProblem = LensPickProblem.notJSON.description
                extra = [ChatMessage(.assistant, reply.text),
                         ChatMessage(.user, "That reply can't be used: \(lastProblem). Answer again with only the JSON object.")]
                continue
            }
            let checked = check(parsed, plan: plan, options: options, ids: ids, format: format, body: body)
            let again = checked.problems.filter(\.asksAgain)
            if again.isEmpty || attempts == 2, let pick = checked.pick {
                let leftOut = checked.problems.isEmpty ? nil : checked.problems.map(\.description).joined(separator: "; ")
                return LensPickResult(plan: plan, format: format, body: body, pick: pick, runnerUp: checked.runnerUp,
                                      source: .ai(model: reply.model), leftOut: leftOut,
                                      mountedWon: pick.option.mounted,
                                      seconds: Date().timeIntervalSince(start))
            }
            lastProblem = again.map(\.description).joined(separator: "; ")
            extra = [
                ChatMessage(.assistant, reply.text),
                ChatMessage(.user, "Part of that answer can't be used: \(lastProblem). Answer again, naming lenses only by the ids listed and using only numbers from the list or the plan."),
            ]
        }
        return rules("The AI's answer didn't pass the checks (\(lastProblem)), so the pick came from simple rules.")
    }

    /// The choices that pass, and what was wrong. On a last try a reason with
    /// numbers from nowhere is swapped for the rules' reason, and the pick
    /// is nil only when the AI named a lens you don't own.
    public static func check(_ reply: LensPickReply, plan: ShootingPlan, options: [LensOption], ids: [String],
                             format: CameraFormat, body: String?)
        -> (pick: LensChoice?, runnerUp: LensChoice?, problems: [LensPickProblem]) {
        var problems: [LensPickProblem] = []
        let allowed = Set(numbers(in: LensPickPrompt.lines(options, ids: ids)) + numbers(in: plan.text)
                          + numbers(in: body ?? "") + numbers(in: "15 MP 1.5"))
        func choice(_ c: LensPickReply.Choice) -> LensChoice? {
            guard let i = ids.firstIndex(of: c.lens) else {
                problems.append(.notYourLens(c.lens))
                return nil
            }
            let option = options[i]
            var reason = c.reason
            let unknown = numbers(in: c.reason).filter { !allowed.contains($0) && !numbers(in: c.aperture).contains($0) }
            if !unknown.isEmpty {
                problems.append(.newNumbers(lens: option.name, numbers: unique(unknown)))
                reason = LensRules.reason(scene: plan.scene, option: option, mountedWon: false)
            }
            if reason.isEmpty { reason = LensRules.reason(scene: plan.scene, option: option, mountedWon: false) }
            var aperture: Double?
            let text = c.aperture.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                if let f = numbers(in: text).first.flatMap({ Double($0) }),
                   f >= option.apertureWide - 0.05, f <= option.apertureNarrowest + 0.05 {
                    aperture = f
                } else {
                    problems.append(.apertureOutOfRange(lens: option.name, aperture: text))
                }
            }
            return LensChoice(option: option, reason: reason, aperture: aperture)
        }
        let pick = choice(reply.pick)
        var runner: LensChoice?
        if let r = reply.runnerUp, r.lens.lowercased() != "none", !r.lens.isEmpty, r.lens != reply.pick.lens {
            runner = choice(r)
        }
        return (pick, runner, problems)
    }

    /// Numbers as written: "f/5.6" gives "5.6", "1/125" gives "1/125".
    public static func numbers(in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"\d+(?:[./]\d+)?"#) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range, in: text).map { String(text[$0]) }
        }
    }

    private static func unique(_ items: [String]) -> [String] {
        var seen: [String] = []
        for item in items where !seen.contains(item) { seen.append(item) }
        return seen
    }
}
