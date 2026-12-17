import Foundation
import PTPKit

/// More settings from the camera's status block (GetAllConditions, 0x900F)
/// for the K-1 and K-1 Mark II.
///
/// The engine already reads a few fields from the block (exposure mode at
/// 184, AF mode at 196, aperture at 280, ISO at 312). pktriggercord, an
/// open-source Pentax remote, decodes the same block for these bodies, and
/// the engine's offsets are pktriggercord's plus 4 (exposure mode 0xB4 + 4 =
/// 184, white balance 0x74 + 4 = 120), or equal to its K-1 fixes (aperture
/// 0x118 = 280, ISO 0x138 = 312, open aperture 0x148 = 328). The other fields
/// here follow the same rule and are checked on a K-1 with the settings list.
/// Other bodies' blocks aren't mapped yet, so they get none of these.
public enum PentaxStatusBlock {
    /// Byte offsets (little-endian UINT32) in the K-1's block.
    public enum Offset {
        public static let flashMode = 44
        public static let flashComp = 48
        public static let bracketMode = 80
        public static let bracketStepNumerator = 84
        public static let bracketStepDenominator = 88
        public static let bracketCount = 92
        public static let autoISOMin = 112
        public static let autoISOMax = 116
        public static let whiteBalance = 120
        public static let whiteBalanceGreenMagenta = 124
        public static let whiteBalanceAmberBlue = 128
        public static let jpegSize = 136
        public static let jpegQuality = 140
        public static let rawFormat = 144
        public static let customImage = 148
        public static let colorSpace = 164
        public static let exposureMode = 184
        public static let metering = 192
        public static let afMode = 196
        public static let afArea = 200
        public static let shakeReduction = 228
        public static let widestApertureNumerator = 328
        public static let widestApertureDenominator = 332
        public static let narrowestApertureNumerator = 336
        public static let narrowestApertureDenominator = 340
        public static let lensSeries = 404
        public static let lensModel = 416
        public static let focalLengthNumerator = 420
        public static let focalLengthDenominator = 424
    }

    /// Whether the block's layout is known for this body.
    public static func isMapped(body: String) -> Bool {
        let key = body.lowercased().filter { $0.isLetter || $0.isNumber }
        return ["k1", "k1markii", "k1mkii", "k1ii"].contains(key)
    }

    static func u32(_ raw: [UInt8], _ offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= raw.count else { return nil }
        return UInt32(raw[offset]) | UInt32(raw[offset + 1]) << 8 | UInt32(raw[offset + 2]) << 16 | UInt32(raw[offset + 3]) << 24
    }

    static func i32(_ raw: [UInt8], _ offset: Int) -> Int32? {
        u32(raw, offset).map { Int32(bitPattern: $0) }
    }

    static func fraction(_ raw: [UInt8], _ numerator: Int, _ denominator: Int) -> Double? {
        guard let n = u32(raw, numerator), let d = u32(raw, denominator), d != 0 else { return nil }
        return Double(n) / Double(d)
    }

    // MARK: Names for the codes (pktriggercord's, in Pentax's words)

    /// Exposure modes at offset 184. 8 (M), 9 (B), 12 and 20 were seen by the engine.
    public static let exposureModes: [UInt32: String] = [
        0: "P (program)", 4: "Tv (shutter priority)", 5: "Av (aperture priority)", 8: "M (manual)", 9: "B (bulb)",
        10: "Av, aperture set on the lens", 11: "M, aperture set on the lens", 12: "B (bulb, aperture set on the lens)",
        13: "TAv (shutter and aperture priority)", 15: "Sv (sensitivity priority)", 16: "X (flash sync speed)",
        20: "Astrotracer",
    ]

    public static let whiteBalances: [UInt32: String] = [
        0: "Auto (AWB)", 1: "Daylight", 2: "Shade", 3: "Cloudy", 4: "Fluorescent, daylight color (D)",
        5: "Fluorescent, daylight white (N)", 6: "Fluorescent, cool white (W)", 7: "Tungsten light", 8: "Flash",
        9: "Manual 1", 10: "Manual 2", 11: "Manual 3", 12: "Color temperature 1", 13: "Color temperature 2",
        14: "Color temperature 3", 15: "Fluorescent, warm white (L)", 16: "CTE", 17: "Multi Auto WB",
    ]

    public static let afModes: [UInt32: String] = [
        0: "Manual focus (MF)", 1: "Autofocus, AF.S (single)", 2: "Autofocus, AF.C (continuous)", 3: "Autofocus, AF.A (automatic)",
    ]

    public static let meterings: [UInt32: String] = [0: "Multi-segment", 1: "Center-weighted", 2: "Spot"]

    public static let customImages: [UInt32: String] = [
        0: "Natural", 1: "Bright", 2: "Portrait", 3: "Landscape", 4: "Vibrant", 5: "Monochrome", 6: "Muted",
        7: "Reversal Film", 8: "Bleach Bypass", 9: "Radiant", 10: "Cross Processing", 11: "Flat", 12: "Auto Select",
    ]

    public static let flashModes: [UInt32: String] = [
        0: "Flash On", 1: "Flash On with red-eye reduction", 2: "Slow-speed Sync", 3: "Slow-speed Sync with red-eye reduction",
        4: "Trailing Curtain Sync", 5: "Auto Flash Discharge", 6: "Auto Flash with red-eye reduction", 8: "Wireless",
    ]

    /// The K-1's JPEG sizes, by the index the block gives.
    public static let jpegSizes = ["L (36 MP)", "M (22 MP)", "S (12 MP)", "XS (2 MP)"]

    // MARK: The settings

    /// The settings this block adds for a mapped body, each with the offset
    /// and the camera's code in its source.
    static func settings(_ raw: [UInt8], fileFormat: UInt32?) -> [CameraSetting] {
        var out: [CameraSetting] = []
        func coded(_ key: CameraSetting.Key, _ offset: Int, _ names: [UInt32: String]) {
            guard let v = u32(raw, offset) else { return }
            let name = names[v]
            out.append(CameraSetting(key: key, value: name ?? "Camera code \(v)", source: "status block \(offset) = \(v)", known: name != nil))
        }

        if let mg = u32(raw, Offset.whiteBalanceGreenMagenta), let ba = u32(raw, Offset.whiteBalanceAmberBlue) {
            let source = "status block \(Offset.whiteBalanceGreenMagenta) = \(mg), \(Offset.whiteBalanceAmberBlue) = \(ba)"
            if mg <= 14, ba <= 14 {
                var parts: [String] = []
                if mg < 7 { parts.append("M\(7 - mg) (magenta)") } else if mg > 7 { parts.append("G\(mg - 7) (green)") }
                if ba < 7 { parts.append("B\(7 - ba) (blue)") } else if ba > 7 { parts.append("A\(ba - 7) (amber)") }
                out.append(CameraSetting(key: .whiteBalanceAdjust, value: parts.isEmpty ? "None" : parts.joined(separator: ", "),
                                         source: source, known: true))
            } else {
                out.append(CameraSetting(key: .whiteBalanceAdjust, value: "Camera codes \(mg), \(ba)", source: source, known: false))
            }
        }
        coded(.afArea, Offset.afArea, [:])
        if let sr = u32(raw, Offset.shakeReduction) {
            let names: [UInt32: String] = [0: "Off", 1: "On"]
            out.append(CameraSetting(key: .shakeReduction, value: names[sr] ?? "Camera code \(sr)",
                                     source: "status block \(Offset.shakeReduction) = \(sr)", known: names[sr] != nil))
        }
        if let mode = u32(raw, Offset.bracketMode) {
            var source = "status block \(Offset.bracketMode) = \(mode)"
            if mode == 0 {
                out.append(CameraSetting(key: .bracketing, value: "Off", source: source, known: true))
            } else {
                var value = "On"
                let count = u32(raw, Offset.bracketCount) ?? 0
                source += ", \(Offset.bracketCount) = \(count)"
                if (2...9).contains(count) { value += ", \(count) frames" }
                if let step = fraction(raw, Offset.bracketStepNumerator, Offset.bracketStepDenominator), step > 0, step <= 5 {
                    value += String(format: ", %.1f EV apart", step)
                }
                out.append(CameraSetting(key: .bracketing, value: value, source: source, known: true))
            }
        }
        // JPEG quality and size only matter when the camera writes JPEGs.
        if fileFormat != 1 {
            if let q = u32(raw, Offset.jpegQuality) {
                let names: [UInt32: String] = [0: "Best (3 stars)", 1: "Better (2 stars)", 2: "Good (1 star)"]
                out.append(CameraSetting(key: .jpegQuality, value: names[q] ?? "Camera code \(q)",
                                         source: "status block \(Offset.jpegQuality) = \(q)", known: names[q] != nil))
            }
            if let s = u32(raw, Offset.jpegSize) {
                let known = Int(s) < jpegSizes.count
                out.append(CameraSetting(key: .jpegSize, value: known ? jpegSizes[Int(s)] : "Camera code \(s)",
                                         source: "status block \(Offset.jpegSize) = \(s)", known: known))
            }
        }
        coded(.customImage, Offset.customImage, customImages)
        coded(.colorSpace, Offset.colorSpace, [0: "sRGB", 1: "AdobeRGB"])
        coded(.flashMode, Offset.flashMode, flashModes)
        if let fc = i32(raw, Offset.flashComp) {
            let ev = Double(fc) / 256
            let known = abs(ev) <= 5
            out.append(CameraSetting(key: .flashComp, value: known ? PentaxFormat.ev(ev) + " EV" : "Camera code \(fc)",
                                     source: "status block \(Offset.flashComp) = \(fc)", known: known))
        }
        if let low = u32(raw, Offset.autoISOMin), let high = u32(raw, Offset.autoISOMax) {
            let known = low >= 50 && high <= 3_276_800 && low <= high
            out.append(CameraSetting(key: .autoISO, value: known ? "ISO \(low) to ISO \(high)" : "Camera codes \(low), \(high)",
                                     source: "status block \(Offset.autoISOMin) = \(low), \(Offset.autoISOMax) = \(high)", known: known))
        }
        out += lens(raw)
        return out
    }

    /// The lens's name from the two numbers the body reports, the focal
    /// length now, and the lens's aperture range.
    static func lens(_ raw: [UInt8]) -> [CameraSetting] {
        var out: [CameraSetting] = []
        if let s = u32(raw, Offset.lensSeries), let m = u32(raw, Offset.lensModel) {
            let series = s & 0x0F
            let source = "status block \(Offset.lensSeries) = \(s), \(Offset.lensModel) = \(m)"
            let key = series << 16 | (m & 0xFFFF)
            if m <= 0xFFFF, let name = PentaxLenses.names[key] {
                let value = PentaxLenses.shared.contains(key) ? name + " (or another lens that reports the same code)" : name
                out.append(CameraSetting(key: .lens, value: value, source: source, known: true))
            } else {
                out.append(CameraSetting(key: .lens, value: "Lens code \(series) \(m)", source: source, known: false))
            }
        }
        if let f = fraction(raw, Offset.focalLengthNumerator, Offset.focalLengthDenominator) {
            let known = f >= 5 && f <= 2000
            out.append(CameraSetting(key: .focalLength, value: known ? "\(Int(f.rounded())) mm" : "Camera code \(f)",
                                     source: "status block \(Offset.focalLengthNumerator)/\(Offset.focalLengthDenominator)", known: known))
        }
        if let a = fraction(raw, Offset.widestApertureNumerator, Offset.widestApertureDenominator),
           let b = fraction(raw, Offset.narrowestApertureNumerator, Offset.narrowestApertureDenominator) {
            let (wide, narrow) = (min(a, b), max(a, b))
            let known = wide >= 0.7 && narrow <= 64
            out.append(CameraSetting(key: .lensApertures,
                                     value: known ? "\(PentaxFormat.aperture(wide)) to \(PentaxFormat.aperture(narrow))" : "Camera codes",
                                     source: "status block \(Offset.widestApertureNumerator) to \(Offset.narrowestApertureDenominator)",
                                     known: known))
        }
        return out
    }

    // MARK: Checking the map on a camera

    /// One 4-byte word of the block that changed between two reads.
    public struct Change: Sendable, Equatable, Identifiable {
        public var offset: Int
        public var old: UInt32
        public var new: UInt32
        public var id: Int { offset }

        public init(offset: Int, old: UInt32, new: UInt32) {
            self.offset = offset
            self.old = old
            self.new = new
        }

        public var text: String { "\(offset): \(old) → \(new)" }
    }

    /// Words that change by themselves (camera state, the ISO Auto ISO is
    /// choosing, battery, the focused point), left out of the changes.
    static let restless: Set<Int> = [12, 24, 32, 36, 104, 312, 320, 352, 364, 372, 376, 504]

    /// The words that changed from one read to the next, for matching a
    /// setting changed on the camera to its offset.
    public static func changes(from old: [UInt8], to new: [UInt8]) -> [Change] {
        guard old.count == new.count else { return [] }
        var out: [Change] = []
        var offset = 0
        while offset + 4 <= new.count {
            if !restless.contains(offset), let a = u32(old, offset), let b = u32(new, offset), a != b {
                out.append(Change(offset: offset, old: a, new: b))
            }
            offset += 4
        }
        return out
    }
}
