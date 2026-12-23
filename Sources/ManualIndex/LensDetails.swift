import Foundation

/// The sensor size a lens is made for.
public enum LensFormat: String, Codable, Sendable, CaseIterable, Identifiable {
    case fullFrame, apsc, unknown
    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .fullFrame: return "Full frame"
        case .apsc: return "APS-C"
        case .unknown: return "Not known"
        }
    }
}

/// How a lens mounts and focuses, which decides what the camera can report
/// for it: a lens with electronic contacts reports its own code, while A, K,
/// M and M42 lenses report only a code shared by every lens of their kind.
public enum LensKind: String, Codable, Sendable, CaseIterable, Identifiable {
    /// Autofocus, with contacts: the camera reports which lens it is.
    case autofocus
    /// Manual focus with contacts (Irix and the like): the camera still
    /// reports which lens it is.
    case manualWithContacts
    /// Manual focus, K mount, with an A setting on the aperture ring: the
    /// camera reports "A Series Lens".
    case aSeries
    /// Manual focus, K mount, no A setting: the camera reports "K or M Lens".
    case kOrM
    /// Screw mount, on the M42 adapter: the camera reports no lens at all.
    case m42

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .autofocus: return "Autofocus"
        case .manualWithContacts: return "Manual focus with contacts"
        case .aSeries: return "A series (manual focus)"
        case .kOrM: return "K or M (manual focus)"
        case .m42: return "M42 screw mount"
        }
    }

    public var autofocus: Bool { self == .autofocus }

    /// Whether the camera reports this lens by its own code.
    public var reportsItsName: Bool { self == .autofocus || self == .manualWithContacts }

    /// Whether the aperture is set on the lens ring rather than from the camera.
    public var apertureOnRing: Bool { self == .kOrM || self == .m42 }

    public var mount: String { self == .m42 ? "M42" : "K" }

    /// The code every lens of this kind reports, for the kinds that share one.
    public var sharedCode: UInt32? {
        switch self {
        case .aSeries: return 0x020000
        case .kOrM: return 0x010000
        case .m42: return 0x000000
        case .autofocus, .manualWithContacts: return nil
        }
    }
}

/// What a lens can do, as Lens Pick needs it: focal length, aperture, the
/// format it covers, and a few traits. Read from a lens's name by
/// `LensNameParser`, or typed in Settings > Lenses.
public struct LensDetails: Codable, Equatable, Sendable {
    /// Shortest and longest focal length in mm; equal for a prime.
    public var focalMin: Double?
    public var focalMax: Double?
    /// Widest aperture (f-number) at the short end.
    public var apertureWide: Double?
    /// Widest aperture at the long end, for a zoom whose aperture changes.
    public var apertureWideLong: Double?
    /// Narrowest aperture, when known. Lens Pick takes f/22 when it isn't.
    public var apertureNarrowest: Double?
    public var format: LensFormat
    public var kind: LensKind
    public var macro: Bool
    public var sealed: Bool
    public var fisheye: Bool

    public init(focalMin: Double? = nil, focalMax: Double? = nil, apertureWide: Double? = nil,
                apertureWideLong: Double? = nil, apertureNarrowest: Double? = nil, format: LensFormat = .unknown,
                kind: LensKind = .autofocus, macro: Bool = false, sealed: Bool = false, fisheye: Bool = false) {
        self.focalMin = focalMin
        self.focalMax = focalMax ?? focalMin
        self.apertureWide = apertureWide
        self.apertureWideLong = apertureWideLong ?? apertureWide
        self.apertureNarrowest = apertureNarrowest
        self.format = format
        self.kind = kind
        self.macro = macro
        self.sealed = sealed
        self.fisheye = fisheye
    }

    /// A saved lens missing newer fields still reads.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        focalMin = try c.decodeIfPresent(Double.self, forKey: .focalMin)
        focalMax = try c.decodeIfPresent(Double.self, forKey: .focalMax) ?? focalMin
        apertureWide = try c.decodeIfPresent(Double.self, forKey: .apertureWide)
        apertureWideLong = try c.decodeIfPresent(Double.self, forKey: .apertureWideLong) ?? apertureWide
        apertureNarrowest = try c.decodeIfPresent(Double.self, forKey: .apertureNarrowest)
        format = (try? c.decodeIfPresent(LensFormat.self, forKey: .format)) ?? .unknown
        kind = (try? c.decodeIfPresent(LensKind.self, forKey: .kind)) ?? .autofocus
        macro = try c.decodeIfPresent(Bool.self, forKey: .macro) ?? false
        sealed = try c.decodeIfPresent(Bool.self, forKey: .sealed) ?? false
        fisheye = try c.decodeIfPresent(Bool.self, forKey: .fisheye) ?? false
    }

    public var isPrime: Bool {
        guard let a = focalMin, let b = focalMax else { return false }
        return a == b
    }

    /// Focal length and widest aperture are what Lens Pick can't do without.
    public var isComplete: Bool { focalMin != nil && apertureWide != nil }

    /// "70-200mm", "35mm", or "" when not known.
    public var focalText: String {
        guard let a = focalMin else { return "" }
        let b = focalMax ?? a
        return a == b ? "\(Self.trim(a))mm" : "\(Self.trim(a))-\(Self.trim(b))mm"
    }

    /// "F2.8", "F4.5-5.6", or "" when not known.
    public var apertureText: String {
        guard let a = apertureWide else { return "" }
        let b = apertureWideLong ?? a
        return a == b ? "F\(Self.trim(a))" : "F\(Self.trim(a))-\(Self.trim(b))"
    }

    /// One line for a list: "16-85mm · F3.5-5.6 · APS-C · weather sealed".
    public var summary: String {
        var parts: [String] = []
        if !focalText.isEmpty { parts.append(focalText) }
        if !apertureText.isEmpty { parts.append(apertureText) }
        if format != .unknown { parts.append(format.name) }
        if kind != .autofocus { parts.append(kind.name) }
        if macro { parts.append("macro") }
        if fisheye { parts.append("fisheye") }
        if sealed { parts.append("weather sealed") }
        return parts.joined(separator: " · ")
    }

    /// 85.0 gives "85", 4.5 gives "4.5".
    public static func trim(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.1f", rounded)
    }
}

/// Reads a lens's details from its name, such as "HD PENTAX-DA 16-85mm
/// F3.5-5.6 ED DC WR". The rules follow the lens makers' own naming:
///
/// - Focal length: the number or range before "mm".
/// - Widest aperture: the number or range after "F", after the focal length.
/// - Format: Pentax DA, Samsung D-XENON, Sigma DC and Tamron Di II are APS-C;
///   Pentax FA, D FA, F and A, Sigma DG, and the other makers' lenses in the
///   list are full frame. On a Pentax lens "DC" is the DC motor, not the format.
/// - Macro: "Macro" in a prime's name. Zooms that say Macro only focus close.
/// - Weather sealed: WR or AW.
/// - Autofocus: every lens in the list except Irix's, which focus by hand.
///
/// What a name doesn't say is left blank, to be filled in under Settings > Lenses.
public enum LensNameParser {
    private static let number = #"(\d+(?:\.\d+)?)"#
    private static let focalPattern = try! NSRegularExpression(pattern: number + #"(?:-"# + number + #")?\s*mm"#,
                                                               options: [.caseInsensitive])
    private static let aperturePattern = try! NSRegularExpression(pattern: "F" + number + #"(?:-"# + number + ")?")

    public static func parse(_ name: String) -> LensDetails {
        var details = LensDetails()
        let range = NSRange(name.startIndex..., in: name)
        var apertureFrom = 0
        if let m = focalPattern.firstMatch(in: name, range: range) {
            details.focalMin = double(name, m.range(at: 1))
            details.focalMax = double(name, m.range(at: 2)) ?? details.focalMin
            apertureFrom = m.range.location + m.range.length
        }
        let rest = NSRange(location: apertureFrom, length: range.length - apertureFrom)
        if let m = aperturePattern.firstMatch(in: name, range: rest) {
            details.apertureWide = double(name, m.range(at: 1))
            details.apertureWideLong = double(name, m.range(at: 2)) ?? details.apertureWide
        }
        let upper = name.uppercased()
        let words = Set(upper.split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "*") }).map(String.init))
        details.format = format(upper: upper, words: words)
        details.macro = words.contains("MACRO") && details.isPrime
        details.sealed = words.contains("WR") || words.contains("AW")
        details.fisheye = upper.contains("FISH-EYE") || upper.contains("FISHEYE")
        details.kind = upper.contains("IRIX") ? .manualWithContacts : .autofocus
        return details
    }

    static func format(upper: String, words: Set<String>) -> LensFormat {
        func has(_ pattern: String) -> Bool { upper.range(of: pattern, options: .regularExpression) != nil }
        if upper.contains("SAMSUNG") {
            // Two Samsung lenses are full-frame Pentax lenses under another name.
            if upper.contains("D-XENON 100MM") || upper.contains("D-XENOGON 35MM") { return .fullFrame }
            return .apsc
        }
        if upper.contains("SIGMA") { return words.contains("DC") ? .apsc : .fullFrame }
        if upper.contains("TAMRON") { return has(#"DI[ -]?II"#) ? .apsc : .fullFrame }
        if upper.contains("PENTAX") {
            if has(#"PENTAX[- ]DA(\b|\*)"#) { return .apsc }
            if has(#"PENTAX[- ](D )?FA(\b|\*)"#) || has(#"PENTAX[- ]F(\b|\*)"#) || has(#"PENTAX[- ]A\b"#) { return .fullFrame }
            return .unknown
        }
        if upper.contains("IRIX") || upper.contains("COSINA") || upper.contains("TOKINA") { return .fullFrame }
        return .unknown
    }

    private static func double(_ text: String, _ range: NSRange) -> Double? {
        guard range.location != NSNotFound, let r = Range(range, in: text) else { return nil }
        return Double(text[r])
    }
}
