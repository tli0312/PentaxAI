import Foundation
import PTPKit

/// One setting of the connected camera as the Manual Helper shows it:
/// "White balance: Auto". Read over USB, never changed from here.
public struct CameraSetting: Sendable, Equatable, Identifiable {
    public enum Key: String, Sendable, CaseIterable {
        case exposureMode, aperture, shutter, iso, exposureComp, whiteBalance, focus, metering, drive, fileFormat

        public var name: String {
            switch self {
            case .exposureMode: return "Exposure mode"
            case .aperture: return "Aperture"
            case .shutter: return "Shutter speed"
            case .iso: return "ISO"
            case .exposureComp: return "Exposure compensation"
            case .whiteBalance: return "White balance"
            case .focus: return "Focus"
            case .metering: return "Metering"
            case .drive: return "Drive"
            case .fileFormat: return "File format"
            }
        }
    }

    public var id: Key { key }
    public var key: Key
    /// In words, such as "Auto" or "f/8".
    public var value: String
    /// Where the value came from and the camera's own code, for checking it
    /// against the camera, such as "0x5005 = 2".
    public var source: String
    /// False when the camera's code has no known meaning yet. Such a value
    /// shows in the settings list but never goes to the model.
    public var known: Bool

    public init(key: CameraSetting.Key, value: String, source: String, known: Bool) {
        self.key = key
        self.value = value
        self.source = source
        self.known = known
    }

    public var name: String { key.name }
}

/// An exposure control as the engine reads it (aperture, shutter, ISO,
/// exposure compensation), with the camera's own label.
public struct ExposureReading: Sendable, Equatable {
    public var key: CameraSetting.Key
    public var label: String

    public init(key: CameraSetting.Key, label: String) {
        self.key = key
        self.label = label
    }
}

/// The connected camera's settings at one moment, for the Manual Helper.
public struct CameraSnapshot: Sendable, Equatable {
    /// The body, such as "K-1".
    public var body: String
    public var settings: [CameraSetting]
    public var readAt: Date

    public init(body: String, settings: [CameraSetting], readAt: Date) {
        self.body = body
        self.settings = settings
        self.readAt = readAt
    }

    /// The standard PTP properties the helper asks the camera for. Values
    /// below 0x8000 have meanings in the PTP standard; Pentax's own values
    /// (0x8000 and up) are shown as codes.
    public static let whiteBalanceCode: UInt16 = 0x5005
    public static let focusModeCode: UInt16 = 0x500A
    public static let meteringCode: UInt16 = 0x500B
    public static let programCode: UInt16 = 0x500E
    public static let propertyCodes: [UInt16] = [programCode, whiteBalanceCode, focusModeCode, meteringCode]

    public func setting(_ key: CameraSetting.Key) -> CameraSetting? {
        settings.first { $0.key == key }
    }

    /// The settings whose value has a known meaning: the only ones the model sees.
    public var known: [CameraSetting] { settings.filter(\.known) }

    /// Whether the snapshot belongs with a question about `body`: the same
    /// camera, or every manual.
    public func applies(to questionBody: String) -> Bool {
        questionBody.isEmpty || ManualCatalog.sameBody(questionBody, body)
    }

    /// Builds the list from what the engine read. `exposure` comes from the
    /// exposure controls, `conditions` from the status block, `properties`
    /// from the standard properties (code to current value). Each setting
    /// comes from the most exact source that answered.
    public static func make(body: String, exposure: [ExposureReading], conditions: PentaxConditions?,
                            properties: [UInt16: Int64], readAt: Date) -> CameraSnapshot {
        var out: [CameraSetting] = []
        if let mode = exposureMode(properties[programCode], conditions: conditions) { out.append(mode) }

        let fromControls = Dictionary(exposure.map { ($0.key, $0.label) }, uniquingKeysWith: { first, _ in first })
        if let label = fromControls[.aperture] {
            out.append(CameraSetting(key: .aperture, value: label, source: "property 0x5007", known: true))
        } else if let text = conditions?.apertureText {
            out.append(CameraSetting(key: .aperture, value: text, source: "status block", known: true))
        }
        if let label = fromControls[.shutter] {
            out.append(CameraSetting(key: .shutter, value: label, source: "property 0xD00F", known: true))
        }
        if let label = fromControls[.iso] {
            out.append(CameraSetting(key: .iso, value: label, source: "property 0xD01E", known: true))
        } else if let c = conditions, c.iso > 0 {
            // With Auto ISO the status block holds the ISO the camera is choosing.
            out.append(CameraSetting(key: .iso, value: "ISO \(c.iso)", source: "status block", known: true))
        }
        if let label = fromControls[.exposureComp] {
            out.append(CameraSetting(key: .exposureComp, value: label + " EV", source: "property 0x5010", known: true))
        } else if let text = conditions?.exposureCompText {
            out.append(CameraSetting(key: .exposureComp, value: text + " EV", source: "status block", known: true))
        }
        if let wb = whiteBalance(properties[whiteBalanceCode], conditions: conditions) { out.append(wb) }
        if let focus = focus(properties[focusModeCode], conditions: conditions) { out.append(focus) }
        if let meter = metering(properties[meteringCode]) { out.append(meter) }
        if let c = conditions {
            out.append(CameraSetting(key: .drive, value: c.isContinuousDrive ? "Continuous shooting" : "Single frame or self-timer",
                                     source: "status block 492 = \(c.driveMode)", known: true))
            if let format = c.writingFormat {
                let names = ["JPEG", "RAW", "RAW+JPEG"]
                let known = Int(format) < names.count
                out.append(CameraSetting(key: .fileFormat, value: known ? names[Int(format)] : "Camera code \(format)",
                                         source: "status block 524 = \(format)", known: known))
            }
        }
        return CameraSnapshot(body: body, settings: out, readAt: readAt)
    }

    private static func hex(_ v: Int64) -> String { String(format: "0x%04X", UInt32(truncatingIfNeeded: v)) }

    /// The PTP standard's ExposureProgramMode first, then the status block's
    /// exposure mode, whose codes are known only for M, B and Astrotracer.
    static func exposureMode(_ standard: Int64?, conditions: PentaxConditions?) -> CameraSetting? {
        let names: [Int64: String] = [
            1: "M (manual)", 2: "Program (automatic)", 3: "Av (aperture priority)", 4: "Tv (shutter priority)",
        ]
        if let v = standard, let name = names[v] {
            return CameraSetting(key: .exposureMode, value: name, source: "property 0x500E = \(v)", known: true)
        }
        if let c = conditions {
            let block: [UInt32: String] = [8: "M (manual)", 9: "B (bulb)", 12: "B (bulb, set on the lens)", 20: "Astrotracer"]
            let source = "status block 184 = \(c.exposureMode)" + (standard.map { ", property 0x500E = \(hex($0))" } ?? "")
            if let name = block[c.exposureMode] {
                return CameraSetting(key: .exposureMode, value: name, source: source, known: true)
            }
            return CameraSetting(key: .exposureMode, value: "Camera code \(c.exposureMode)", source: source, known: false)
        }
        if let v = standard {
            return CameraSetting(key: .exposureMode, value: "Camera code \(hex(v))", source: "property 0x500E = \(hex(v))", known: false)
        }
        return nil
    }

    /// The PTP standard's WhiteBalance values. Pentax's own values and the
    /// status block's code have no known names yet.
    static func whiteBalance(_ standard: Int64?, conditions: PentaxConditions?) -> CameraSetting? {
        let names: [Int64: String] = [
            1: "Manual", 2: "Auto (AWB)", 4: "Daylight", 5: "Fluorescent light", 6: "Tungsten light", 7: "Flash",
        ]
        if let v = standard {
            if let name = names[v] {
                return CameraSetting(key: .whiteBalance, value: name, source: "property 0x5005 = \(v)", known: true)
            }
            return CameraSetting(key: .whiteBalance, value: "Camera code \(hex(v))", source: "property 0x5005 = \(hex(v))", known: false)
        }
        if let c = conditions {
            return CameraSetting(key: .whiteBalance, value: "Camera code \(c.whiteBalance)",
                                 source: "status block 120 = \(c.whiteBalance)", known: false)
        }
        return nil
    }

    /// AF or MF from the status block (tested), with the standard FocusMode
    /// when it says more. Which AF mode (AF.S, AF.C) isn't known yet.
    static func focus(_ standard: Int64?, conditions: PentaxConditions?) -> CameraSetting? {
        let extra = standard.map { ", property 0x500A = \(hex($0))" } ?? ""
        if let c = conditions {
            let source = "status block 196 = \(c.afMode)" + extra
            if c.afMode == 0 {
                return CameraSetting(key: .focus, value: "Manual focus (MF)", source: source, known: true)
            }
            if standard == 3 {
                return CameraSetting(key: .focus, value: "Autofocus, macro", source: source, known: true)
            }
            return CameraSetting(key: .focus, value: "Autofocus (AF)", source: source, known: true)
        }
        switch standard {
        case 1?: return CameraSetting(key: .focus, value: "Manual focus (MF)", source: "property 0x500A = 1", known: true)
        case 2?: return CameraSetting(key: .focus, value: "Autofocus (AF)", source: "property 0x500A = 2", known: true)
        case let v?: return CameraSetting(key: .focus, value: "Camera code \(hex(v))", source: "property 0x500A = \(hex(v))", known: false)
        case nil: return nil
        }
    }

    /// The PTP standard's ExposureMeteringMode. Only centre-weighted and spot
    /// have a sure Pentax name; how Pentax reports its multi-segment metering
    /// isn't known yet, so the other values aren't sent to the model.
    static func metering(_ standard: Int64?) -> CameraSetting? {
        guard let v = standard else { return nil }
        switch v {
        case 2: return CameraSetting(key: .metering, value: "Center-weighted", source: "property 0x500B = 2", known: true)
        case 4: return CameraSetting(key: .metering, value: "Spot", source: "property 0x500B = 4", known: true)
        case 1: return CameraSetting(key: .metering, value: "Average (not yet checked on a Pentax)", source: "property 0x500B = 1", known: false)
        case 3: return CameraSetting(key: .metering, value: "Multi-spot (not yet checked on a Pentax)", source: "property 0x500B = 3", known: false)
        default: return CameraSetting(key: .metering, value: "Camera code \(hex(v))", source: "property 0x500B = \(hex(v))", known: false)
        }
    }

    // MARK: Which settings a question is about

    /// Words that tie a question to a setting. Matched as whole words,
    /// ignoring case, so "ev" doesn't match "every".
    static let topics: [(CameraSetting.Key, [String])] = [
        (.exposureMode, ["exposure mode", "mode dial", "av mode", "tv mode", "tav", "sv mode", "m mode", "manual mode",
                         "program", "p mode", "bulb", "astrotracer", "priority"]),
        (.aperture, ["aperture", "f-stop", "f stop", "f-number", "f number", "depth of field", "stop down"]),
        (.shutter, ["shutter speed", "shutter speeds", "exposure time", "long exposure", "bulb", "slow shutter"]),
        (.iso, ["iso", "auto iso", "sensitivity", "noise"]),
        (.exposureComp, ["exposure compensation", "ev", "ev compensation", "brighter", "darker", "overexposed",
                         "underexposed", "overexposure", "underexposure"]),
        (.whiteBalance, ["white balance", "wb", "awb", "color temperature", "colour temperature", "kelvin",
                         "color cast", "colour cast", "tungsten", "daylight", "fluorescent"]),
        (.focus, ["focus", "focusing", "autofocus", "af", "mf", "manual focus", "af.s", "af.c", "af.a",
                  "af mode", "af area", "focus peaking", "catch-in focus"]),
        (.metering, ["metering", "meter", "spot metering", "multi-segment", "center-weighted", "centre-weighted"]),
        (.drive, ["drive", "drive mode", "continuous", "burst", "self-timer", "self timer", "interval",
                  "bracketing", "remote control", "mirror up"]),
        (.fileFormat, ["raw", "jpeg", "jpg", "dng", "pef", "file format", "raw+jpeg", "image quality"]),
    ]

    /// The settings a question is about, in the order the snapshot lists them.
    public func relevant(to question: String) -> [CameraSetting] {
        let keys = Self.keys(for: question)
        return settings.filter { keys.contains($0.key) }
    }

    static func keys(for question: String) -> Set<CameraSetting.Key> {
        let text = " " + question.lowercased().replacingOccurrences(of: "’", with: "'") + " "
        var out: Set<CameraSetting.Key> = []
        for (key, words) in topics {
            for word in words where Self.containsWord(text, word) {
                out.insert(key)
                break
            }
        }
        return out
    }

    private static func containsWord(_ text: String, _ word: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: word)
        return text.range(of: "(?<![a-z0-9])" + escaped + "(?![a-z0-9])", options: .regularExpression) != nil
    }

    // MARK: For the model

    /// The lines the model sees: known settings only, with no serial number,
    /// file name or code.
    public func promptText(for question: String) -> String {
        let shown = known
        guard !shown.isEmpty else { return "" }
        let relevantKeys = Self.keys(for: question)
        var lines = ["The owner's \(body) is set like this right now (read over USB):"]
        for s in shown {
            lines.append("- \(s.name): \(s.value)" + (relevantKeys.contains(s.key) ? " (the question is about this)" : ""))
        }
        return lines.joined(separator: "\n")
    }

    /// A note from the model about the camera's settings, kept only when every
    /// number in it is one of the settings' values. A note that names a
    /// value the camera doesn't have is dropped, so it never says "yours is
    /// set to" something it isn't.
    public func check(note: String) -> (note: String, dropped: String?) {
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ("", nil) }
        // The body's name ("K-1") and excerpt markers ("[2]") aren't settings.
        let allowed = Set(known.flatMap { Self.numbers(in: $0.value) } + Self.numbers(in: body))
        let unmarked = trimmed.replacingOccurrences(of: #"\[\d{1,3}\]"#, with: "", options: .regularExpression)
        let unknown = Self.numbers(in: unmarked).filter { !allowed.contains($0) }
        if unknown.isEmpty { return (trimmed, nil) }
        var seen: [String] = []
        for n in unknown where !seen.contains(n) { seen.append(n) }
        return ("", "the note on your camera named \(seen.joined(separator: ", ")), which isn't what the camera reported")
    }

    /// Numbers as written, with a fraction's slash kept: "f/5.6" gives "5.6",
    /// "1/125" gives "1/125", "+0.7 EV" gives "0.7".
    static func numbers(in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"\d+(?:[./]\d+)?"#) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range, in: text).map { String(text[$0]) }
        }
    }
}
