import Foundation

/// A K-mount lens from ExifTool's Pentax lens list, as Settings > Lenses
/// lists it: one row per lens, even when the lens reports more than one code.
public struct CatalogLens: Sendable, Equatable, Hashable, Identifiable {
    /// The name in lower case with only letters, digits and "*", such as
    /// "smcpentaxda*55mmf14sdm". Stays the same when the list is updated.
    public var id: String
    public var name: String
    /// The codes (series << 16 | model) the camera reports for this lens.
    public var codes: [UInt32]
    /// True when another lens can report the same code, so the camera's
    /// report may mean that other lens.
    public var sharedCode: Bool
    public var details: LensDetails
    public var isPentax: Bool

    public static func == (a: CatalogLens, b: CatalogLens) -> Bool { a.id == b.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// What the camera's lens code means.
public enum LensCode: Sendable, Equatable {
    /// A lens in the list.
    case lens(CatalogLens)
    /// A code every lens of a manual kind reports: K or M, A series, or
    /// none (M42 on the adapter, or no lens at all).
    case shared(LensKind)
    /// A code the list doesn't name, or names only by maker.
    case unknown(String)
}

/// The lens list Settings > Lenses shows, built from `PentaxLenses` (the
/// list in ExifTool's Pentax.pm). 645, Q and GR lenses are left out, and so
/// are codes that name no single lens ("K or M Lens", "Sigma Lens (3 255)").
/// A code that two lenses share ("smc PENTAX-F 100-300mm F4.5-5.6 or Sigma
/// Lens") is listed under its first lens and marked as shared.
public enum LensCatalog {
    public static let lenses: [CatalogLens] = build()

    private static let byID: [String: CatalogLens] = Dictionary(lenses.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

    private static let byCode: [UInt32: CatalogLens] = {
        var out: [UInt32: CatalogLens] = [:]
        for lens in lenses { for code in lens.codes { out[code] = lens } }
        return out
    }()

    /// Codes in ExifTool's list that aren't listed here, with their names.
    public static var hidden: [(code: UInt32, name: String)] {
        PentaxLenses.names.filter { byCode[$0.key] == nil }.map { (code: $0.key, name: $0.value) }.sorted { $0.code < $1.code }
    }

    public static func lens(id: String) -> CatalogLens? { byID[id] }

    /// The lens list's key for a name: lower case, letters, digits and "*".
    public static func key(for name: String) -> String {
        String(name.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "*" })
    }

    /// The name a list entry is shown under, or nil for an entry that isn't
    /// one K-mount lens.
    static func listedName(code: UInt32, name: String) -> (name: String, shared: Bool)? {
        let series = code >> 16
        // 645 bodies, Q bodies (series 20 to 22) and the GR's fixed lenses.
        if series >= 0x14 || name.contains("645") { return nil }
        guard hasFocalLength(name) else { return nil }
        var shown = name
        var shared = false
        if let or = name.range(of: " or ") {
            let first = String(name[..<or.lowerBound])
            guard hasFocalLength(first) else { return nil }
            shown = first
            shared = true
        }
        shown = shown.replacingOccurrences(of: " (SDM unused)", with: "").trimmingCharacters(in: .whitespaces)
        return (shown, shared)
    }

    private static func hasFocalLength(_ name: String) -> Bool {
        name.range(of: #"\d\s*mm"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func build() -> [CatalogLens] {
        var found: [String: CatalogLens] = [:]
        // In code order, so a lens listed under two spellings always shows the first.
        for (code, name) in PentaxLenses.names.sorted(by: { $0.key < $1.key }) {
            guard let listed = listedName(code: code, name: name) else { continue }
            let shown = listed.name
            let id = key(for: shown)
            let shared = listed.shared || PentaxLenses.shared.contains(code)
            if var lens = found[id] {
                lens.codes.append(code)
                lens.codes.sort()
                lens.sharedCode = lens.sharedCode || shared
                found[id] = lens
            } else {
                found[id] = CatalogLens(id: id, name: shown, codes: [code], sharedCode: shared,
                                        details: LensNameParser.parse(shown),
                                        isPentax: shown.uppercased().contains("PENTAX"))
            }
        }
        return found.values.sorted { order($0) < order($1) }
    }

    /// Pentax first, then by shortest focal length, then by name.
    private static func order(_ lens: CatalogLens) -> (Int, Double, Double, String) {
        (lens.isPentax ? 0 : 1, lens.details.focalMin ?? 0, lens.details.focalMax ?? 0, lens.name.lowercased())
    }

    /// What a code the camera reports means.
    public static func meaning(of code: UInt32) -> LensCode {
        if let lens = byCode[code] { return .lens(lens) }
        switch code {
        case 0x000000: return .shared(.m42)
        case 0x010000: return .shared(.kOrM)
        case 0x020000: return .shared(.aSeries)
        default:
            let series = code >> 16, model = code & 0xFFFF
            return .unknown(PentaxLenses.names[code] ?? "Lens code \(series) \(model)")
        }
    }

    // MARK: Matching a name from a photo's EXIF

    /// The list row for a lens name as a photo's EXIF writes it, such as
    /// "HD PENTAX-D FA 24-70mm F2.8 ED SDM WR" or "smc PENTAX-DA 35mm F2.4
    /// AL". Exact names match first; otherwise the lens with the same focal
    /// length and aperture whose name shares the most words, if only one does.
    public static func match(name: String) -> CatalogLens? {
        let simple = simplified(name)
        guard !simple.isEmpty else { return nil }
        if let exact = lenses.first(where: { simplified($0.name) == simple }) { return exact }
        let wanted = LensNameParser.parse(name)
        guard wanted.focalMin != nil else { return nil }
        let words = nameWords(name)
        let sameNumbers = lenses.filter {
            $0.details.focalMin == wanted.focalMin && $0.details.focalMax == wanted.focalMax
                && (wanted.apertureWide == nil || $0.details.apertureWide == wanted.apertureWide)
        }
        let scored = sameNumbers.map { ($0, nameWords($0.name).intersection(words).count) }.sorted { $0.1 > $1.1 }
        guard let best = scored.first, best.1 >= 1 else { return nil }
        if scored.count > 1, scored[1].1 == best.1 { return nil }
        return best.0
    }

    /// A name with the parts makers drop or spell differently taken out:
    /// "smc", "HD", "PENTAX", "(SDM unused)", spaces, hyphens and brackets.
    public static func simplified(_ name: String) -> String {
        var text = name.lowercased().replacingOccurrences(of: "(sdm unused)", with: "")
        for word in ["smc ", "hd ", "pentax"] { text = text.replacingOccurrences(of: word, with: "") }
        return String(text.filter { $0.isLetter || $0.isNumber || $0 == "*" || $0 == "." })
    }

    /// The words of a name beyond its numbers and the maker, for matching.
    private static func nameWords(_ name: String) -> Set<String> {
        let ignored: Set<String> = ["smc", "hd", "pentax", "f", "mm"]
        return Set(name.lowercased().split(whereSeparator: { !($0.isLetter || $0 == "*") }).map(String.init))
            .subtracting(ignored)
    }
}
