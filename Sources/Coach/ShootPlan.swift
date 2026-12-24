import AIClient
import Foundation
import ManualIndex

// Shoot Plan: a place, a date and a photo type in; when to be there, what
// the sky does, the weather, the lens to bring and the star limits out,
// with a few sentences that put it together. The numbers all come from the
// page's own sums; the AI only writes the sentences, and a sentence with a
// number the page didn't work out is dropped. Without an AI server a
// template writes them from the same numbers.

/// Whether the weather came back, and why not when it didn't.
public enum WeatherOutcome: Sendable, Equatable {
    case off
    case unavailable(String)
    case hours([WeatherHour])
}

/// Everything the page worked out for one plan.
public struct ShootPlanFacts: Sendable, Equatable {
    public var place: ShootPlace
    public var day: ShootDay
    public var plan: ShootingPlan
    public var format: CameraFormat
    public var body: String?
    public var light: DayLight
    /// The next morning's light, for the end of a night.
    public var nextLight: DayLight
    public var night: NightSky
    public var weather: WeatherOutcome
    /// The forecast hours the card shows.
    public var weatherHours: [WeatherHour]
    public var lens: LensPickResult?
    /// Astro only.
    public var starLimits: StarLimitSet?
    public var units: WeatherUnits

    public init(place: ShootPlace, day: ShootDay, plan: ShootingPlan, format: CameraFormat, body: String?,
                light: DayLight, nextLight: DayLight, night: NightSky, weather: WeatherOutcome = .off,
                weatherHours: [WeatherHour] = [], lens: LensPickResult? = nil, starLimits: StarLimitSet? = nil,
                units: WeatherUnits = .metric) {
        self.place = place
        self.day = day
        self.plan = plan
        self.format = format
        self.body = body
        self.light = light
        self.nextLight = nextLight
        self.night = night
        self.weather = weather
        self.weatherHours = weatherHours
        self.lens = lens
        self.starLimits = starLimits
        self.units = units
    }

    /// The sky for a place and day: quick arithmetic, no network.
    public static func sky(place: ShootPlace, day: ShootDay, plan: ShootingPlan, format: CameraFormat, body: String?,
                           options: [LensOption], units: WeatherUnits) -> ShootPlanFacts {
        let zone = place.timeZone
        let light = SkyCalc.dayLight(day: day, latitude: place.latitude, longitude: place.longitude, timeZone: zone)
        let next = SkyCalc.dayLight(day: day.adding(days: 1), latitude: place.latitude, longitude: place.longitude, timeZone: zone)
        let night = SkyCalc.nightSky(day: day, latitude: place.latitude, longitude: place.longitude, timeZone: zone)
        let limits = plan.scene == .astro && !options.isEmpty ? StarLimits.limits(options: options, body: body) : nil
        return ShootPlanFacts(place: place, day: day, plan: plan, format: format, body: body, light: light,
                              nextLight: next, night: night, starLimits: limits, units: units)
    }

    /// Adds the forecast, keeping the hours worth showing.
    public mutating func setWeather(_ outcome: WeatherOutcome) {
        weather = outcome
        if case .hours(let hours) = outcome {
            weatherHours = WeatherClient.hoursToShow(hours, scene: plan.scene, day: day, timeZone: place.timeZone,
                                                     light: light, nextLight: nextLight)
        } else {
            weatherHours = []
        }
    }
}

/// Times as the Mac shows them (12- or 24-hour), in the place's time zone.
public struct ShootClock: Sendable {
    public var timeZone: TimeZone
    public var locale: Locale

    public init(timeZone: TimeZone, locale: Locale = .current) {
        self.timeZone = timeZone
        self.locale = locale
    }

    /// "7:22 AM" or "07:22".
    public func time(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = locale
        f.timeZone = timeZone
        f.setLocalizedDateFormatFromTemplate("jmm")
        return f.string(from: date).replacingOccurrences(of: "\u{202F}", with: " ")
    }

    /// "7 PM" or "19", for a weather row.
    public func hour(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = locale
        f.timeZone = timeZone
        f.setLocalizedDateFormatFromTemplate("j")
        return f.string(from: date).replacingOccurrences(of: "\u{202F}", with: " ")
    }

    /// "7:22 AM to 7:50 AM".
    public func span(_ interval: DateInterval) -> String { time(interval.start) + " to " + time(interval.end) }

    /// "Thursday, December 24, 2026".
    public func dayText(_ day: ShootDay) -> String {
        let f = DateFormatter()
        f.locale = locale
        f.timeZone = timeZone
        f.dateStyle = .full
        f.timeStyle = .none
        return f.string(from: day.start(in: timeZone, hours: 12))
    }
}

// MARK: The facts in words

/// The lines each card shows, and the facts the AI is given: the same text,
/// so the AI can only repeat what the page shows.
public enum ShootPlanText {
    public static func lightLines(_ f: ShootPlanFacts, clock: ShootClock) -> [String] {
        let l = f.light
        var out: [String] = []
        switch l.allDay {
        case .sunUp?: out.append("The sun stays up all day and night.")
        case .sunDown?: out.append("The sun stays below the horizon all day.")
        case nil: break
        }
        if let b = l.morningBlue { out.append("Morning blue hour: \(clock.span(b))") }
        if let g = l.morningGolden { out.append("Morning golden hour: \(clock.span(g))") }
        if let r = l.sunrise { out.append("Sunrise: \(clock.time(r.time)), toward the \(r.direction)") }
        if let g = l.lowSunGolden { out.append("The sun stays low, so the light is golden from \(clock.span(g))") }
        if let s = l.sunset { out.append("Sunset: \(clock.time(s.time)), toward the \(s.direction)") }
        if let g = l.eveningGolden { out.append("Evening golden hour: \(clock.span(g))") }
        if let b = l.eveningBlue { out.append("Evening blue hour: \(clock.span(b))") }
        return out
    }

    public static func nightLines(_ f: ShootPlanFacts, clock: ShootClock) -> [String] {
        let n = f.night
        var out: [String] = []
        if let dark = n.fullDarkness {
            out.append("Full darkness: \(clock.span(dark))")
        } else {
            out.append("It doesn't get fully dark tonight: the sun stays less than 18° below the horizon.")
        }
        var moon = "Moon: \(n.phase.name.lowercased()), \(n.phase.percent)% lit"
        switch n.moonAllNight {
        case .up?: moon += ", up all night"
        case .down?: moon += ", down all night"
        case nil:
            var parts: [String] = []
            if let rise = n.moonrise { parts.append("rises \(clock.time(rise))") }
            if let set = n.moonset { parts.append("sets \(clock.time(set))") }
            if let rise = n.moonrise, let set = n.moonset, set < rise { parts.reverse() }
            if !parts.isEmpty { moon += ", " + parts.joined(separator: ", ") }
        }
        out.append(moon)
        if n.fullDarkness != nil {
            if n.moonlessDark.isEmpty {
                out.append("Dark with no moon: none tonight, the moon is up through the darkness.")
            } else {
                out.append("Dark with no moon: " + n.moonlessDark.map(clock.span).joined(separator: " and "))
            }
            if n.coreInDarkness.isEmpty {
                out.append("Milky Way core: not above 10° while it's dark tonight.")
            } else {
                var core = "Milky Way core above 10°: " + n.coreInDarkness.map(clock.span).joined(separator: " and ")
                if let top = n.coreHighest, let height = n.coreHighestAltitude {
                    core += "; highest at \(clock.time(top.time)), \(Int(height.rounded()))° up toward the \(top.direction)"
                }
                out.append(core)
            }
        }
        return out
    }

    /// "7 PM: cloud 20%, rain 10%, wind 8 mph, 12°C, good".
    public static func weatherLine(_ h: WeatherHour, scene: ShootingPlan.Scene, units: WeatherUnits, clock: ShootClock) -> String {
        var parts = ["cloud \(h.cloud)%"]
        if let rain = h.rain { parts.append("rain \(rain)%") }
        parts.append("wind " + units.wind(h.wind))
        parts.append(units.temperature(h.temperature))
        parts.append(WeatherRating.mark(h, scene: scene).rawValue)
        return clock.hour(h.time) + ": " + parts.joined(separator: ", ")
    }

    /// "The forecast marks 6 of 9 hours good, 2 fair and 1 poor."
    public static func weatherSummary(_ f: ShootPlanFacts) -> String? {
        guard !f.weatherHours.isEmpty else { return nil }
        let marks = f.weatherHours.map { WeatherRating.mark($0, scene: f.plan.scene) }
        let good = marks.filter { $0 == .good }.count
        let fair = marks.filter { $0 == .fair }.count
        let poor = marks.filter { $0 == .poor }.count
        var parts = ["\(good) good"]
        if fair > 0 { parts.append("\(fair) fair") }
        if poor > 0 { parts.append("\(poor) poor") }
        let list = parts.count == 1 ? parts[0] : parts.dropLast().joined(separator: ", ") + " and " + parts.last!
        return "The forecast marks \(list) of \(marks.count) hours for \(f.plan.scene == .ownWords ? "this shot" : f.plan.scene.name.lowercased())."
    }

    public static func lensLines(_ f: ShootPlanFacts) -> [String] {
        guard let lens = f.lens else { return [] }
        var out = ["Lens pick: \(lens.pick.option.name) (\(lens.pick.option.focalText), \(lens.pick.option.apertureText))"]
        if let a = lens.pick.apertureText { out[0] += ", start at \(a)" }
        if let r = lens.runnerUp { out.append("Runner-up: \(r.option.name) (\(r.option.focalText), \(r.option.apertureText))") }
        return out
    }

    public static func starLines(_ f: ShootPlanFacts) -> [String] {
        guard let set = f.starLimits else { return [] }
        var out = set.limits.map { "\($0.lensName), \($0.setting): \($0.secondsText) before stars trail (\(set.ruleText))" }
        out.append(set.astrotracer)
        return out
    }

    /// Every fact, in the order of the cards.
    public static func facts(_ f: ShootPlanFacts, clock: ShootClock) -> String {
        var lines = ["Place: \(f.place.name)" + (f.place.timeZoneGuessed ? " (time zone guessed from the longitude)" : ""),
                     "Date: \(clock.dayText(f.day))",
                     "Shooting: \(f.plan.text)",
                     LensPickPrompt.cameraLine(format: f.format, body: f.body),
                     "",
                     "Light on the day:"]
        lines += lightLines(f, clock: clock).map { "- " + $0 }
        lines += ["", "The night that starts that evening:"]
        lines += nightLines(f, clock: clock).map { "- " + $0 }
        lines += ["", "Weather:"]
        switch f.weather {
        case .off: lines.append("- Not looked up.")
        case .unavailable(let why): lines.append("- Not available: \(why)")
        case .hours:
            if f.weatherHours.isEmpty {
                lines.append("- No forecast hours for these times.")
            } else {
                lines += f.weatherHours.map { "- " + weatherLine($0, scene: f.plan.scene, units: f.units, clock: clock) }
                if let summary = weatherSummary(f) { lines.append("- " + summary) }
            }
        }
        let lens = lensLines(f)
        if !lens.isEmpty { lines += [""] + lens }
        let stars = starLines(f)
        if !stars.isEmpty { lines += ["", "Star limits:"] + stars.map { "- " + $0 } }
        return lines.joined(separator: "\n")
    }
}

// MARK: The plan in words

/// The JSON reply asked for: a few sentences.
public struct ShootPlanReply: Codable, Equatable, Sendable {
    public var sentences: [String]

    public init(sentences: [String]) { self.sentences = sentences }

    public static let schema: JSONValue = [
        "type": "object",
        "additionalProperties": false,
        "required": ["sentences"],
        "properties": [
            "sentences": [
                "type": "array",
                "minItems": 2,
                "maxItems": 6,
                "items": ["type": "string", "description": "One plain sentence."],
            ],
        ],
    ]

    public static let schemaInWords = """
        Reply with one JSON object and nothing else: {"sentences": [...]}, with two to six plain sentences.
        """

    public static func decode(_ text: String) throws -> ShootPlanReply {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
              let reply = try? JSONDecoder().decode(ShootPlanReply.self, from: Data(String(text[start...end]).utf8)) else {
            throw LensPickProblem.notJSON
        }
        return ShootPlanReply(sentences: reply.sentences.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty })
    }
}

public enum ShootPlanPrompt {
    public static let version = 1

    public static let system = """
        You write a short shooting plan for a Pentax photographer. You get the place, the date, what they want to \
        shoot, the light, the night sky, the weather, the lens picked from their bag and, for night skies, how long \
        an exposure can run before stars trail. Write two to six plain sentences: when to arrive, where to point, \
        what to bring and what the weather may change. Use only times, numbers and lens names from the facts, \
        written as they appear there; never work out a new time or number, such as "30 minutes before". If a card \
        says something isn't available, don't guess it. No headings, lists or greetings.
        """

    public static func messages(facts: String, inWords: Bool) -> [ChatMessage] {
        var text = "The facts:\n" + facts + "\n"
        if inWords { text += "\n" + ShootPlanReply.schemaInWords }
        return [ChatMessage(.system, system), ChatMessage(.user, text)]
    }
}

/// The plan in words, where it came from, and what was left out.
public struct ShootPlanWords: Sendable, Equatable {
    public enum Source: Sendable, Equatable {
        case ai(model: String)
        /// Written by the template, and why the AI didn't.
        case template(why: String)
    }

    public var sentences: [String]
    public var source: Source
    public var leftOut: String?

    public init(sentences: [String], source: Source, leftOut: String? = nil) {
        self.sentences = sentences
        self.source = source
        self.leftOut = leftOut
    }
}

public enum ShootPlanWriter {
    /// Numbers as written, with times kept whole: "7:42", "2.8", "18".
    public static func numbers(in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"\d+(?::\d{2})?(?:\.\d+)?"#) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range, in: text).map { String(text[$0]) }
        }
    }

    /// "07:42" and "7:42" match, as do "2.80" and "2.8".
    static func key(_ written: String) -> String {
        if let colon = written.firstIndex(of: ":") {
            let hour = Int(written[..<colon]) ?? 0
            return "\(hour):" + written[written.index(after: colon)...]
        }
        return Double(written).map { LensDetails.trim($0) } ?? written
    }

    /// The keys a sentence may use: every number in the facts, and decimals
    /// rounded to whole numbers.
    public static func allowed(in facts: String) -> Set<String> {
        var out = Set<String>()
        for n in numbers(in: facts) {
            out.insert(key(n))
            if !n.contains(":"), let x = Double(n) { out.insert(LensDetails.trim(x.rounded())) }
        }
        return out
    }

    /// The numbers in a sentence that the facts don't have.
    public static func unexpected(in sentence: String, allowed: Set<String>) -> [String] {
        var bad: [String] = []
        for n in numbers(in: sentence) where !allowed.contains(key(n)) && !bad.contains(n) { bad.append(n) }
        return bad
    }

    /// Asks the quick model to write the plan and checks each sentence. When
    /// a reply can't be read, or more than one sentence has numbers from
    /// nowhere, it asks once more; after that the sentences that pass are
    /// used, and with none, or no server, the template writes the plan.
    public static func write(facts f: ShootPlanFacts, clock: ShootClock, model: String, client: ChatAnswering?,
                             timeout: TimeInterval) async -> ShootPlanWords {
        func template(_ why: String) -> ShootPlanWords {
            ShootPlanWords(sentences: ShootPlanTemplate.sentences(f, clock: clock), source: .template(why: why))
        }
        guard let client else { return template("No AI server is set up, so the plan was written from the numbers.") }
        guard !model.trimmingCharacters(in: .whitespaces).isEmpty else {
            return template("No quick model is chosen under Settings > AI Server, so the plan was written from the numbers.")
        }
        let factText = ShootPlanText.facts(f, clock: clock)
        let allowedNumbers = allowed(in: factText)
        var useSchema = true
        var extra: [ChatMessage] = []
        var attempts = 0
        var lastProblem = ""
        while attempts < 2 {
            let base = ShootPlanPrompt.messages(facts: factText, inWords: !useSchema)
            let request = ChatRequest(model: model, messages: base + extra, temperature: 0.3, maxTokens: 700,
                                      jsonSchema: useSchema ? (name: "shoot_plan", schema: ShootPlanReply.schema) : nil)
            let reply: ChatReply
            do {
                reply = try await client.chat(request, timeout: timeout)
            } catch let error as AIError {
                if case .http(let status, _) = error, status == 400 || status == 422, useSchema {
                    useSchema = false
                    continue
                }
                return template(error.description + " The plan was written from the numbers.")
            } catch {
                return template("The AI server didn't answer, so the plan was written from the numbers.")
            }
            attempts += 1
            guard let parsed = try? ShootPlanReply.decode(reply.text), !parsed.sentences.isEmpty else {
                lastProblem = "the reply wasn't the JSON asked for"
                extra = [ChatMessage(.assistant, reply.text),
                         ChatMessage(.user, "That reply can't be used: \(lastProblem). Answer again with only the JSON object.")]
                continue
            }
            var kept: [String] = []
            var dropped: [String] = []
            for sentence in parsed.sentences {
                let bad = unexpected(in: sentence, allowed: allowedNumbers)
                if bad.isEmpty { kept.append(sentence) } else { dropped.append(contentsOf: bad.filter { !dropped.contains($0) }) }
            }
            let droppedCount = parsed.sentences.count - kept.count
            if droppedCount <= 1 || attempts == 2, !kept.isEmpty {
                let leftOut = droppedCount == 0 ? nil
                    : "\(droppedCount) \(droppedCount == 1 ? "sentence" : "sentences") used numbers the page didn't work out (\(dropped.joined(separator: ", "))), so \(droppedCount == 1 ? "it was" : "they were") left out"
                return ShootPlanWords(sentences: kept, source: .ai(model: reply.model), leftOut: leftOut)
            }
            lastProblem = "these numbers aren't in the facts: \(dropped.joined(separator: ", "))"
            extra = [ChatMessage(.assistant, reply.text),
                     ChatMessage(.user, "Part of that answer can't be used: \(lastProblem). Answer again, using only times and numbers written in the facts.")]
        }
        return template("The AI's plan didn't pass the checks (\(lastProblem)), so the plan was written from the numbers.")
    }
}

/// The plan in words without an AI: a few sentences from the same numbers.
public enum ShootPlanTemplate {
    public static func sentences(_ f: ShootPlanFacts, clock: ShootClock) -> [String] {
        var out: [String] = []
        let l = f.light, n = f.night
        if f.plan.scene == .astro {
            if let dark = n.fullDarkness {
                out.append("Full darkness runs from \(clock.span(dark)).")
            } else {
                out.append("It doesn't get fully dark tonight, so the sky stays bright for stars.")
            }
            switch n.moonAllNight {
            case .up?: out.append("The moon is \(n.phase.percent)% lit and up all night.")
            case .down?: out.append("The moon stays down all night.")
            case nil:
                if let moonless = n.moonlessDark.first {
                    out.append("The darkest stretch, with no moon, is \(clock.span(moonless)).")
                } else if n.fullDarkness != nil {
                    out.append("The moon, \(n.phase.percent)% lit, is up through the darkness.")
                }
            }
            if let top = n.coreHighest, let height = n.coreHighestAltitude {
                out.append("The Milky Way core is highest at \(clock.time(top.time)), \(Int(height.rounded()))° up toward the \(top.direction).")
            }
        } else {
            let wantsMorning = [.landscape, .blackAndWhite, .wildlife].contains(f.plan.scene)
            if let g = l.eveningGolden, let s = l.sunset {
                out.append("For the evening light, be there before golden hour starts at \(clock.time(g.start)); the sun sets at \(clock.time(s.time)) toward the \(s.direction).")
            } else if let s = l.sunset {
                out.append("The sun sets at \(clock.time(s.time)) toward the \(s.direction).")
            }
            if wantsMorning, let g = l.morningGolden, let r = l.sunrise {
                out.append("For the morning light, golden hour starts at \(clock.time(g.start)) and the sun rises at \(clock.time(r.time)) toward the \(r.direction).")
            }
            if let g = l.lowSunGolden { out.append("The sun stays low all day, so the light is golden from \(clock.span(g)).") }
            if l.allDay == .sunDown { out.append("The sun doesn't rise on this day.") }
        }
        if let lens = f.lens {
            var s = "Bring the \(lens.pick.option.name)"
            if let a = lens.pick.apertureText { s += " and start at \(a)" }
            out.append(s + ".")
        }
        let picked = f.lens?.pick.option.lens.name
        if let limit = f.starLimits?.limits.first(where: { $0.lensName == picked }) ?? f.starLimits?.limits.first {
            out.append("With the \(limit.lensName) at \(limit.setting), keep exposures to \(limit.secondsText) or less so stars stay round.")
        }
        switch f.weather {
        case .hours:
            if let summary = ShootPlanText.weatherSummary(f) { out.append(summary) }
        case .unavailable:
            out.append("Check the weather before you go: the forecast wasn't available.")
        case .off:
            break
        }
        return out
    }
}
