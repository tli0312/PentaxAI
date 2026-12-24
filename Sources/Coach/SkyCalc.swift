import Foundation

// The sky for Shoot Plan: where the sun, the moon and the Milky Way's core
// are at any moment, and when they cross the heights that matter to a
// photographer. All of it is arithmetic on this Mac, from published
// formulas: the sun from the NOAA solar calculator's (low-precision Meeus)
// series, the moon from the larger terms of Meeus, Astronomical
// Algorithms, chapter 47, and the core as a fixed star. Times come out
// within a minute or two of almanac values, which is plenty for planning.

/// A height and a compass direction in the sky, in degrees. Azimuth is
/// measured from north through east.
public struct SkyPosition: Sendable, Equatable {
    public var altitude: Double
    public var azimuth: Double

    public init(altitude: Double, azimuth: Double) {
        self.altitude = altitude
        self.azimuth = azimuth
    }
}

/// A stretch of time when something holds, inside the window that was
/// searched. `startsBefore` and `endsAfter` mark a stretch that was
/// already going at the window's start or still going at its end.
public struct SkySpan: Sendable, Equatable {
    public var start: Date
    public var end: Date
    public var startsBefore: Bool
    public var endsAfter: Bool

    public init(start: Date, end: Date, startsBefore: Bool, endsAfter: Bool) {
        self.start = start
        self.end = end
        self.startsBefore = startsBefore
        self.endsAfter = endsAfter
    }
}

/// The calendar day a plan is for, read as that day at the place.
public struct ShootDay: Sendable, Equatable, Hashable {
    public var year: Int
    public var month: Int
    public var day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// The day `date` falls on in `timeZone`, such as the day picked in a
    /// date picker on this Mac.
    public init(_ date: Date, in timeZone: TimeZone = .current) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: parts.year ?? 2000, month: parts.month ?? 1, day: parts.day ?? 1)
    }

    /// Local midnight at the start of the day, plus `hours`, in `timeZone`.
    public func start(in timeZone: TimeZone, hours: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let midnight = calendar.date(from: DateComponents(year: year, month: month, day: day)) ?? Date(timeIntervalSince1970: 0)
        return calendar.date(byAdding: .hour, value: hours, to: midnight) ?? midnight
    }

    public func adding(days: Int) -> ShootDay {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let date = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? Date()
        return ShootDay(calendar.date(byAdding: .day, value: days, to: date) ?? date, in: calendar.timeZone)
    }

    /// Whole days from `other` to this day.
    public func days(since other: ShootDay) -> Int {
        let utc = TimeZone(identifier: "UTC") ?? .current
        return Int((start(in: utc).timeIntervalSince(other.start(in: utc)) / 86400).rounded())
    }

    /// "2026-12-24", as Open-Meteo takes it.
    public var isoText: String { String(format: "%04d-%02d-%02d", year, month, day) }
}

public enum SkyCalc {
    // MARK: Heights that matter

    /// The sun's centre at sunrise and sunset: refraction and the sun's
    /// radius together.
    public static let sunriseAltitude = -0.833
    /// Golden hour runs from 4° below the horizon to 6° above it, blue hour
    /// from 6° below to 4° below.
    public static let goldenTop = 6.0
    public static let goldenBottom = -4.0
    public static let blueBottom = -6.0
    /// Full darkness: the sun 18° below the horizon.
    public static let darkAltitude = -18.0
    /// The Milky Way's core counts as up from 10° above the horizon.
    public static let coreUpAltitude = 10.0

    // MARK: Time

    static func julianDay(_ date: Date) -> Double { date.timeIntervalSince1970 / 86400 + 2440587.5 }

    static func centuries(_ date: Date) -> Double { (julianDay(date) - 2451545) / 36525 }

    static func radians(_ degrees: Double) -> Double { degrees * .pi / 180 }
    static func degrees(_ radians: Double) -> Double { radians * 180 / .pi }

    static func normalized(_ angle: Double) -> Double {
        let a = angle.truncatingRemainder(dividingBy: 360)
        return a < 0 ? a + 360 : a
    }

    /// The tilt of the Earth's axis, in degrees.
    static func obliquity(_ t: Double) -> Double {
        23 + (26 + (21.448 - t * (46.815 + t * (0.00059 - t * 0.001813))) / 60) / 60
    }

    // MARK: The sun

    /// The sun's right ascension and declination, and its ecliptic longitude.
    public static func sunEquatorial(_ date: Date) -> (ra: Double, dec: Double, longitude: Double) {
        let t = centuries(date)
        let l0 = normalized(280.46646 + 36000.76983 * t + 0.0003032 * t * t)
        let m = 357.52911 + 35999.05029 * t - 0.0001537 * t * t
        let c = (1.914602 - 0.004817 * t - 0.000014 * t * t) * sin(radians(m))
            + (0.019993 - 0.000101 * t) * sin(radians(2 * m))
            + 0.000289 * sin(radians(3 * m))
        let omega = 125.04 - 1934.136 * t
        let lambda = l0 + c - 0.00569 - 0.00478 * sin(radians(omega))
        let epsilon = obliquity(t) + 0.00256 * cos(radians(omega))
        let ra = degrees(atan2(cos(radians(epsilon)) * sin(radians(lambda)), cos(radians(lambda))))
        let dec = degrees(asin(sin(radians(epsilon)) * sin(radians(lambda))))
        return (normalized(ra), dec, normalized(lambda))
    }

    public static func sun(at date: Date, latitude: Double, longitude: Double) -> SkyPosition {
        let s = sunEquatorial(date)
        return horizontal(date: date, latitude: latitude, longitude: longitude, ra: s.ra, dec: s.dec)
    }

    // MARK: The moon

    /// One term of the moon's series: multiples of D, M, M′ and F, and the
    /// coefficient.
    private struct Term {
        let d: Double, m: Double, mp: Double, f: Double, c: Double
        init(_ d: Double, _ m: Double, _ mp: Double, _ f: Double, _ c: Double) {
            self.d = d; self.m = m; self.mp = mp; self.f = f; self.c = c
        }
    }

    private static let longitudeTerms: [Term] = [
        Term(0, 0, 1, 0, 6288774), Term(2, 0, -1, 0, 1274027), Term(2, 0, 0, 0, 658314), Term(0, 0, 2, 0, 213618),
        Term(0, 1, 0, 0, -185116), Term(0, 0, 0, 2, -114332), Term(2, 0, -2, 0, 58793), Term(2, -1, -1, 0, 57066),
        Term(2, 0, 1, 0, 53322), Term(2, -1, 0, 0, 45758), Term(0, 1, -1, 0, -40923), Term(1, 0, 0, 0, -34720),
        Term(0, 1, 1, 0, -30383), Term(2, 0, 0, -2, 15327), Term(0, 0, 1, 2, -12528), Term(0, 0, 1, -2, 10980),
        Term(4, 0, -1, 0, 10675), Term(0, 0, 3, 0, 10034), Term(4, 0, -2, 0, 8548), Term(2, 1, -1, 0, -7888),
        Term(2, 1, 0, 0, -6766), Term(1, 0, -1, 0, -5163), Term(1, 1, 0, 0, 4987), Term(2, -1, 1, 0, 4036),
    ]

    private static let latitudeTerms: [Term] = [
        Term(0, 0, 0, 1, 5128122), Term(0, 0, 1, 1, 280602), Term(0, 0, 1, -1, 277693), Term(2, 0, 0, -1, 173237),
        Term(2, 0, -1, 1, 55413), Term(2, 0, -1, -1, 46271), Term(2, 0, 0, 1, 32573), Term(0, 0, 2, 1, 17198),
        Term(2, 0, 1, -1, 9266), Term(0, 0, 2, -1, 8822), Term(2, -1, 0, -1, 8216), Term(2, 0, -2, -1, 4324),
        Term(2, 0, 1, 1, 4200),
    ]

    private static let distanceTerms: [Term] = [
        Term(0, 0, 1, 0, -20905355), Term(2, 0, -1, 0, -3699111), Term(2, 0, 0, 0, -2955968), Term(0, 0, 2, 0, -569925),
        Term(0, 1, 0, 0, 48888), Term(0, 0, 0, 2, -3149), Term(2, 0, -2, 0, 246158), Term(2, -1, -1, 0, -152138),
        Term(2, 0, 1, 0, -170733), Term(2, -1, 0, 0, -204586), Term(0, 1, -1, 0, -129620), Term(1, 0, 0, 0, 108743),
        Term(0, 1, 1, 0, 104755),
    ]

    /// The moon's right ascension and declination, its ecliptic longitude
    /// and latitude, and its distance in kilometres.
    public static func moonEquatorial(_ date: Date)
        -> (ra: Double, dec: Double, longitude: Double, latitude: Double, distance: Double) {
        let t = centuries(date)
        let lp = 218.3164477 + 481267.88123421 * t
        let d = 297.8501921 + 445267.1114034 * t
        let m = 357.5291092 + 35999.0502909 * t
        let mp = 134.9633964 + 477198.8675055 * t
        let f = 93.2720950 + 483202.0175233 * t
        let e = 1 - 0.002516 * t
        func sum(_ terms: [Term], _ wave: (Double) -> Double) -> Double {
            var total = 0.0
            for term in terms {
                let angle = term.d * d + term.m * m + term.mp * mp + term.f * f
                let factor = term.m == 0 ? 1 : (abs(term.m) == 1 ? e : e * e)
                total += term.c * factor * wave(radians(angle))
            }
            return total
        }
        let lambda = normalized(lp + sum(longitudeTerms, sin) / 1_000_000)
        let beta = sum(latitudeTerms, sin) / 1_000_000
        let distance = 385000.56 + sum(distanceTerms, cos) / 1000
        let l = radians(lambda), b = radians(beta), eps = radians(obliquity(t))
        let ra = degrees(atan2(sin(l) * cos(eps) - tan(b) * sin(eps), cos(l)))
        let dec = degrees(asin(sin(b) * cos(eps) + cos(b) * sin(eps) * sin(l)))
        return (normalized(ra), dec, lambda, beta, distance)
    }

    /// The moon's height as seen from the Earth's centre, and its direction.
    public static func moon(at date: Date, latitude: Double, longitude: Double) -> SkyPosition {
        let m = moonEquatorial(date)
        return horizontal(date: date, latitude: latitude, longitude: longitude, ra: m.ra, dec: m.dec)
    }

    /// The height `moon(at:)` gives when the moon's upper edge touches the
    /// horizon: its parallax lowers it, refraction and its radius raise it.
    public static func moonriseAltitude(at date: Date) -> Double {
        let parallax = degrees(asin(6378.14 / moonEquatorial(date).distance))
        return 0.7275 * parallax - 0.5667
    }

    /// Whether the moon is above the horizon, by its upper edge.
    public static func moonIsUp(at date: Date, latitude: Double, longitude: Double) -> Bool {
        moon(at: date, latitude: latitude, longitude: longitude).altitude > moonriseAltitude(at: date)
    }

    /// How much of the moon is lit (0 to 1), and whether it's waxing.
    public static func moonPhase(at date: Date) -> MoonPhase {
        let sunLongitude = sunEquatorial(date).longitude
        let m = moonEquatorial(date)
        let elongation = normalized(m.longitude - sunLongitude)
        let psi = acos(cos(radians(m.latitude)) * cos(radians(m.longitude - sunLongitude)))
        return MoonPhase(illuminated: (1 - cos(psi)) / 2, elongation: elongation)
    }

    // MARK: The Milky Way's core

    /// Sagittarius A*, the galaxy's centre, at J2000, moved on by
    /// precession (about 0.016° of right ascension a year here).
    public static func coreEquatorial(_ date: Date) -> (ra: Double, dec: Double) {
        let years = (julianDay(date) - 2451545) / 365.25
        return (266.41683 + 0.0159 * years, -29.00781 - 0.00035 * years)
    }

    public static func core(at date: Date, latitude: Double, longitude: Double) -> SkyPosition {
        let c = coreEquatorial(date)
        return horizontal(date: date, latitude: latitude, longitude: longitude, ra: c.ra, dec: c.dec)
    }

    // MARK: From the sky to the horizon

    /// Height and direction of a body at `ra` and `dec` seen from a place.
    /// Longitude is east positive.
    public static func horizontal(date: Date, latitude: Double, longitude: Double, ra: Double, dec: Double) -> SkyPosition {
        let days = julianDay(date) - 2451545
        let t = days / 36525
        let gmst = normalized(280.46061837 + 360.98564736629 * days + 0.000387933 * t * t - t * t * t / 38_710_000)
        let h = radians(gmst + longitude - ra)
        let phi = radians(latitude), delta = radians(dec)
        let altitude = asin(sin(phi) * sin(delta) + cos(phi) * cos(delta) * cos(h))
        let azimuth = atan2(-sin(h) * cos(delta), sin(delta) * cos(phi) - cos(delta) * sin(phi) * cos(h))
        return SkyPosition(altitude: degrees(altitude), azimuth: normalized(degrees(azimuth)))
    }

    // MARK: Finding when things happen

    /// The stretches between `start` and `end` when `holds` is true, found
    /// by checking every `step` seconds and narrowing each change to about
    /// a second.
    public static func spans(from start: Date, to end: Date, step: TimeInterval = 120,
                             where holds: (Date) -> Bool) -> [SkySpan] {
        var out: [SkySpan] = []
        var t = start
        var previous = holds(t)
        var openedAt: Date? = previous ? start : nil
        var openedBefore = previous
        while t < end {
            let next = min(t.addingTimeInterval(step), end)
            let current = holds(next)
            if current != previous {
                var a = t, b = next
                for _ in 0..<14 {
                    let mid = Date(timeIntervalSince1970: (a.timeIntervalSince1970 + b.timeIntervalSince1970) / 2)
                    if holds(mid) == previous { a = mid } else { b = mid }
                }
                let change = Date(timeIntervalSince1970: (a.timeIntervalSince1970 + b.timeIntervalSince1970) / 2)
                if current {
                    openedAt = change
                    openedBefore = false
                } else if let opened = openedAt {
                    out.append(SkySpan(start: opened, end: change, startsBefore: openedBefore, endsAfter: false))
                    openedAt = nil
                }
                previous = current
            }
            t = next
        }
        if let opened = openedAt {
            out.append(SkySpan(start: opened, end: end, startsBefore: openedBefore, endsAfter: true))
        }
        return out
    }

    /// The times a stretch begins inside the window: risings.
    static func beginnings(_ spans: [SkySpan]) -> [Date] { spans.filter { !$0.startsBefore }.map(\.start) }
    /// The times a stretch ends inside the window: settings.
    static func endings(_ spans: [SkySpan]) -> [Date] { spans.filter { !$0.endsAfter }.map(\.end) }

    /// The 16 compass points: "N", "NNE", ... "NNW".
    public static func compass(_ azimuth: Double) -> String {
        let names = ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE", "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"]
        return names[Int((normalized(azimuth) / 22.5).rounded()) % 16]
    }

    // MARK: The day and the night

    /// Sunrise, sunset, golden and blue hours on `day` at a place.
    public static func dayLight(day: ShootDay, latitude: Double, longitude: Double, timeZone: TimeZone) -> DayLight {
        let start = day.start(in: timeZone)
        let end = day.adding(days: 1).start(in: timeZone)
        func above(_ height: Double) -> [SkySpan] {
            spans(from: start, to: end) { sun(at: $0, latitude: latitude, longitude: longitude).altitude > height }
        }
        func event(_ date: Date?) -> SkyEvent? {
            date.map { SkyEvent(time: $0, azimuth: sun(at: $0, latitude: latitude, longitude: longitude).azimuth) }
        }
        let up = above(sunriseAltitude)
        let golden = above(goldenTop)
        let notBlue = above(goldenBottom)
        let notNight = above(blueBottom)

        var light = DayLight()
        if up.isEmpty {
            light.allDay = .sunDown
        } else if up.count == 1, up[0].startsBefore, up[0].endsAfter {
            light.allDay = .sunUp
        }
        light.sunrise = event(beginnings(up).first)
        light.sunset = event(endings(up).last)

        let goldenStartMorning = beginnings(notBlue).first
        let goldenEndMorning = beginnings(golden).first
        let goldenStartEvening = endings(golden).last
        let goldenEndEvening = endings(notBlue).last
        if let a = goldenStartMorning, let b = goldenEndMorning, b > a {
            light.morningGolden = DateInterval(start: a, end: b)
        }
        if let a = goldenStartEvening, let b = goldenEndEvening, b > a {
            light.eveningGolden = DateInterval(start: a, end: b)
        }
        // A low winter sun that never climbs 6°: golden light all day.
        if golden.isEmpty, let a = goldenStartMorning, let b = goldenEndEvening, b > a {
            light.lowSunGolden = DateInterval(start: a, end: b)
            light.morningGolden = nil
            light.eveningGolden = nil
        }
        if let a = beginnings(notNight).first, let b = goldenStartMorning, b > a {
            light.morningBlue = DateInterval(start: a, end: b)
        }
        if let a = goldenEndEvening, let b = endings(notNight).last, b > a {
            light.eveningBlue = DateInterval(start: a, end: b)
        }
        return light
    }

    /// The night that starts on the evening of `day`: from noon that day to
    /// noon the next.
    public static func nightSky(day: ShootDay, latitude: Double, longitude: Double, timeZone: TimeZone) -> NightSky {
        let start = day.start(in: timeZone, hours: 12)
        let end = day.adding(days: 1).start(in: timeZone, hours: 12)
        let sunDark: (Date) -> Bool = { sun(at: $0, latitude: latitude, longitude: longitude).altitude < darkAltitude }
        let moonUp: (Date) -> Bool = { moonIsUp(at: $0, latitude: latitude, longitude: longitude) }
        let coreUp: (Date) -> Bool = { core(at: $0, latitude: latitude, longitude: longitude).altitude > coreUpAltitude }

        var night = NightSky()
        let dark = spans(from: start, to: end, where: sunDark)
        night.fullDarkness = dark.first.map { DateInterval(start: $0.start, end: $0.end) }

        let moon = spans(from: start, to: end, where: moonUp)
        night.moonrise = beginnings(moon).first
        night.moonset = endings(moon).first
        if moon.isEmpty {
            night.moonAllNight = .down
        } else if moon.count == 1, moon[0].startsBefore, moon[0].endsAfter {
            night.moonAllNight = .up
        }
        night.phase = moonPhase(at: day.adding(days: 1).start(in: timeZone))

        night.moonlessDark = spans(from: start, to: end) { sunDark($0) && !moonUp($0) }
            .map { DateInterval(start: $0.start, end: $0.end) }

        night.coreInDarkness = spans(from: start, to: end) { sunDark($0) && coreUp($0) }
            .map { DateInterval(start: $0.start, end: $0.end) }
        // The core's highest point while it's dark, checked every 5 minutes.
        var best: (Date, SkyPosition)?
        for span in night.coreInDarkness {
            var t = span.start
            while t <= span.end {
                let p = core(at: t, latitude: latitude, longitude: longitude)
                if best == nil || p.altitude > best!.1.altitude { best = (t, p) }
                t = t.addingTimeInterval(300)
            }
            let p = core(at: span.end, latitude: latitude, longitude: longitude)
            if best == nil || p.altitude > best!.1.altitude { best = (span.end, p) }
        }
        if let best {
            night.coreHighest = SkyEvent(time: best.0, azimuth: best.1.azimuth)
            night.coreHighestAltitude = best.1.altitude
        }
        return night
    }
}

/// A moment and the compass direction of what happens then.
public struct SkyEvent: Sendable, Equatable {
    public var time: Date
    public var azimuth: Double

    public init(time: Date, azimuth: Double) {
        self.time = time
        self.azimuth = azimuth
    }

    public var direction: String { SkyCalc.compass(azimuth) }
}

/// The moon's phase.
public struct MoonPhase: Sendable, Equatable {
    /// 0 for new, 1 for full.
    public var illuminated: Double
    /// The moon's angle east of the sun along the ecliptic: under 180° waxing.
    public var elongation: Double

    public init(illuminated: Double, elongation: Double) {
        self.illuminated = illuminated
        self.elongation = elongation
    }

    public var waxing: Bool { elongation < 180 }
    /// Whole percent lit.
    public var percent: Int { Int((illuminated * 100).rounded()) }

    public var name: String {
        switch elongation {
        case ..<22.5, 337.5...: return "New moon"
        case ..<67.5: return "Waxing crescent"
        case ..<112.5: return "First quarter"
        case ..<157.5: return "Waxing gibbous"
        case ..<202.5: return "Full moon"
        case ..<247.5: return "Waning gibbous"
        case ..<292.5: return "Last quarter"
        default: return "Waning crescent"
        }
    }
}

/// The light on the plan's day.
public struct DayLight: Sendable, Equatable {
    public enum AllDay: Sendable, Equatable { case sunUp, sunDown }

    public var sunrise: SkyEvent?
    public var sunset: SkyEvent?
    public var morningBlue: DateInterval?
    public var morningGolden: DateInterval?
    public var eveningGolden: DateInterval?
    public var eveningBlue: DateInterval?
    /// Golden light all day, when the sun never climbs above 6°.
    public var lowSunGolden: DateInterval?
    /// The midnight sun or the polar night.
    public var allDay: AllDay?

    public init() {}
}

/// The night after the plan's day.
public struct NightSky: Sendable, Equatable {
    public enum AllNight: Sendable, Equatable { case up, down }

    /// The sun 18° or more below the horizon. Nil when it never gets that dark.
    public var fullDarkness: DateInterval?
    public var moonrise: Date?
    public var moonset: Date?
    public var moonAllNight: AllNight?
    public var phase = MoonPhase(illuminated: 0, elongation: 0)
    /// Full darkness with the moon down.
    public var moonlessDark: [DateInterval] = []
    /// Full darkness with the core 10° or more above the horizon.
    public var coreInDarkness: [DateInterval] = []
    public var coreHighest: SkyEvent?
    public var coreHighestAltitude: Double?

    public init() {}
}
