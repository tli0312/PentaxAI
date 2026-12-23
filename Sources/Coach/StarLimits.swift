import Foundation
import ManualIndex

// The Star limits card: the longest exposure before stars start to trail,
// for each lens in the bag at its widest focal length and aperture. With a
// known body it uses the NPF rule, t = (35 × N + 30 × p) ÷ f, where N is the
// f-number, p the pixel size in microns and f the focal length in mm. With
// no camera, or a body whose pixel size isn't listed, it uses the 500 rule,
// t = 500 ÷ (f × crop). Both are guides for sharp stars on screen.

public struct StarLimit: Sendable, Equatable {
    public var lensName: String
    public var focal: Double
    public var aperture: Double
    public var seconds: Double

    public init(lensName: String, focal: Double, aperture: Double, seconds: Double) {
        self.lensName = lensName
        self.focal = focal
        self.aperture = aperture
        self.seconds = seconds
    }

    /// "15mm at F2.8".
    public var setting: String { "\(Int(focal.rounded()))mm at F\(LensOptions.stop(aperture))" }
    public var secondsText: String { StarLimits.secondsText(seconds) }
}

public struct StarLimitSet: Sendable, Equatable {
    public enum Rule: Sendable, Equatable {
        case npf(pixelSize: Double)
        case fiveHundred
    }

    public var rule: Rule
    public var limits: [StarLimit]
    public var astrotracer: String

    public init(rule: Rule, limits: [StarLimit], astrotracer: String) {
        self.rule = rule
        self.limits = limits
        self.astrotracer = astrotracer
    }

    /// "NPF rule, 4.9 µm pixels" or "500 rule".
    public var ruleText: String {
        switch rule {
        case .npf(let p): return "NPF rule, \(LensDetails.trim(p)) µm pixels"
        case .fiveHundred: return "500 rule"
        }
    }
}

public enum StarLimits {
    /// Pixel sizes in microns: sensor width over pixels across.
    public static func pixelSize(body: String?) -> Double? {
        guard let key = body.map(bodyKey) else { return nil }
        switch key {
        case "k1", "k1markii", "k1mkii", "k1ii": return 4.9
        case "kp": return 3.9
        case "k3markiii", "k3iii", "k3mkiii", "k3markiiimonochrome": return 3.8
        case "k3", "k3ii", "k3markii", "k70", "kf", "ks1": return 3.9
        case "ks2": return 4.2
        case "k5", "k5ii", "k5iis", "k30", "k50", "k500", "k01": return 4.8
        default: return nil
        }
    }

    /// "PENTAX K-3 Mark III" → "k3markiii".
    static func bodyKey(_ body: String) -> String {
        var key = body.lowercased().filter { $0.isLetter || $0.isNumber }
        if key.hasPrefix("pentax") { key.removeFirst(6) }
        if key.hasPrefix("ricoh") { key.removeFirst(5) }
        return key
    }

    public static func npf(focal: Double, aperture: Double, pixelSize: Double) -> Double {
        (35 * aperture + 30 * pixelSize) / focal
    }

    public static func fiveHundred(focal: Double, crop: Double) -> Double {
        500 / (focal * crop)
    }

    /// The limits for each lens in the bag (teleconverters left out), longest
    /// first, with the rule for the body and its Astrotracer note.
    public static func limits(options: [LensOption], body: String?) -> StarLimitSet {
        let pixel = pixelSize(body: body)
        var limits: [StarLimit] = []
        for o in options where o.teleconverter == nil {
            let seconds = pixel.map { npf(focal: o.focalMin, aperture: o.apertureWide, pixelSize: $0) }
                ?? fiveHundred(focal: o.focalMin, crop: o.crop)
            limits.append(StarLimit(lensName: o.lens.name, focal: o.focalMin, aperture: o.apertureWide, seconds: seconds))
        }
        limits.sort { $0.seconds != $1.seconds ? $0.seconds > $1.seconds : $0.lensName < $1.lensName }
        return StarLimitSet(rule: pixel.map { StarLimitSet.Rule.npf(pixelSize: $0) } ?? StarLimitSet.Rule.fiveHundred, limits: limits,
                            astrotracer: astrotracerNote(body: body))
    }

    /// "13 s", or "2.5 s" under 5 seconds. Rounded down, to stay inside the limit.
    public static func secondsText(_ seconds: Double) -> String {
        if seconds < 5 { return LensDetails.trim((seconds * 10).rounded(.down) / 10) + " s" }
        return "\(Int(seconds.rounded(.down))) s"
    }

    /// What Astrotracer needs on this body, as text: nothing on the camera changes.
    public static func astrotracerNote(body: String?) -> String {
        guard let body else {
            return "Astrotracer moves the sensor to follow the stars for longer exposures. The K-1 has the GPS it needs built in; most other bodies need the O-GPS1 or O-GPS2 unit on the hot shoe."
        }
        switch bodyKey(body) {
        case "k1", "k1markii", "k1mkii", "k1ii", "k3ii", "k3markii":
            return "The \(body) has GPS built in, so Astrotracer can follow the stars for longer exposures with no extra unit."
        case "kp":
            return "The KP needs the O-GPS1 or O-GPS2 unit on the hot shoe for Astrotracer."
        case "k3markiii", "k3iii", "k3mkiii", "k3markiiimonochrome":
            return "The K-3 Mark III needs the O-GPS1 or O-GPS2 unit on the hot shoe for Astrotracer; Type 2 tracking needs the O-GPS2."
        default:
            return "Astrotracer needs a GPS unit on the hot shoe (O-GPS1 or O-GPS2) on bodies that support it; the \(body) manual says whether yours does."
        }
    }
}
