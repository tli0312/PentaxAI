import Foundation
import ManualIndex

/// A setting the coach may suggest a change to: exposure compensation,
/// aperture, shutter speed, ISO or white balance, with the values the
/// camera itself lists for it. Built by the app from what the camera reports.
public struct CoachControl: Sendable, Equatable {
    public enum Key: String, Sendable, CaseIterable, Codable {
        case exposureComp, aperture, shutter, iso, whiteBalance

        /// The name the model writes and the screen shows.
        public var name: String {
            switch self {
            case .exposureComp: return "Exposure compensation"
            case .aperture: return "Aperture"
            case .shutter: return "Shutter speed"
            case .iso: return "ISO"
            case .whiteBalance: return "White balance"
            }
        }

        public init?(name: String) {
            let n = CoachControl.simple(name)
            if let key = Key.allCases.first(where: { CoachControl.simple($0.name) == n || CoachControl.simple($0.rawValue) == n }) {
                self = key
            } else if n == "ev" || n == "evcompensation" {
                self = .exposureComp
            } else if n == "wb" {
                self = .whiteBalance
            } else if n == "shutter" {
                self = .shutter
            } else {
                return nil
            }
        }
    }

    public struct Option: Sendable, Equatable, Codable {
        /// The camera's own value, as sent over USB.
        public var value: Int64
        /// As shown, such as "f/8", "1/125", "ISO 800", "-0.7" or "Daylight".
        public var label: String

        public init(value: Int64, label: String) {
            self.value = value
            self.label = label
        }
    }

    public var key: Key
    /// The property the change is written to.
    public var code: UInt16
    public var current: Int64
    public var options: [Option]
    /// False when the camera's mode doesn't let this one change (aperture in Tv, for example).
    public var changeable: Bool

    public init(key: Key, code: UInt16, current: Int64, options: [Option], changeable: Bool) {
        self.key = key
        self.code = code
        self.current = current
        self.options = options
        self.changeable = changeable
    }

    public var currentLabel: String {
        options.first { $0.value == current }?.label ?? "camera value \(current)"
    }

    /// White balance presets with a name in the PTP standard, the only ones
    /// the coach suggests. Manual (1) needs a measurement first, and Pentax's
    /// own values (0x8000 and up) have no known names.
    public static let whiteBalanceNames: [Int64: String] = [
        2: "Auto", 4: "Daylight", 5: "Fluorescent", 6: "Tungsten", 7: "Flash",
    ]

    /// White balance from the camera's 0x5005 reading: the named presets it lists.
    public static func whiteBalance(current: Int64, allowed: [Int64], writable: Bool) -> CoachControl? {
        let options = allowed.compactMap { v in whiteBalanceNames[v].map { Option(value: v, label: $0) } }
        guard !options.isEmpty else { return nil }
        return CoachControl(key: .whiteBalance, code: CameraSnapshot.whiteBalanceCode, current: current,
                            options: options, changeable: writable)
    }

    /// Finds the camera's option the model meant by `text`: "-0.7 EV" or
    /// "−0.7", "f/5.6" or "F5.6", "1/250" or "1/250 s", "2\"" or "2 seconds",
    /// "ISO 800" or "800", "Daylight". Nil when the camera doesn't list it.
    public func option(matching text: String) -> Option? {
        switch key {
        case .exposureComp:
            guard let v = Self.firstNumber(text) else { return nil }
            return options.first { o in Self.firstNumber(o.label).map { abs($0 - v) < 0.05 } ?? false }
        case .aperture:
            guard let v = Self.firstNumber(text) else { return nil }
            return options.first { o in Self.firstNumber(o.label).map { abs($0 - v) < 0.05 } ?? false }
        case .shutter:
            guard let v = Self.seconds(text) else { return nil }
            return options.first { o in Self.seconds(o.label).map { abs($0 - v) <= v * 0.02 } ?? false }
        case .iso:
            if Self.simple(text).contains("auto") { return options.first { Self.simple($0.label).contains("auto") } }
            guard let v = Self.firstNumber(text) else { return nil }
            return options.first { o in Self.firstNumber(o.label).map { abs($0 - v) < 0.5 } ?? false }
        case .whiteBalance:
            let t = Self.simple(text)
            let synonyms: [String: [String]] = [
                "Auto": ["auto", "awb"], "Daylight": ["daylight", "sun", "sunny"], "Fluorescent": ["fluorescent"],
                "Tungsten": ["tungsten", "incandescent"], "Flash": ["flash"],
            ]
            return options.first { o in (synonyms[o.label] ?? [Self.simple(o.label)]).contains { t.contains($0) } }
        }
    }

    // MARK: Reading values

    /// The first number in the text, with its sign (a "−" counts as minus).
    static func firstNumber(_ text: String) -> Double? {
        let t = text.replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: ",", with: ".")
        guard let r = t.range(of: #"[-+]?\d+(\.\d+)?"#, options: .regularExpression) else { return nil }
        return Double(t[r].replacingOccurrences(of: "+", with: ""))
    }

    /// Seconds from "1/250", "1/250 s", "2\"", "2 s", "2 seconds", "0.5\"".
    static func seconds(_ text: String) -> Double? {
        let t = text.replacingOccurrences(of: ",", with: ".")
        if let r = t.range(of: #"(\d+)\s*/\s*(\d+)"#, options: .regularExpression) {
            let parts = t[r].split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, let a = Double(parts[0]), let b = Double(parts[1]), b > 0 { return a / b }
        }
        if let r = t.range(of: #"\d+(\.\d+)?"#, options: .regularExpression) { return Double(t[r]) }
        return nil
    }

    /// Letters and digits only, lower case.
    static func simple(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}

/// A change the coach suggests, after the app has found it on the camera's
/// own list. Nothing is sent to the camera until you press Apply.
public struct CoachChange: Sendable, Equatable, Codable {
    public var key: CoachControl.Key
    public var code: UInt16
    public var option: CoachControl.Option
    /// What it is now, as the camera reported it.
    public var from: String
    /// False when the camera's mode doesn't let this setting change now.
    public var changeable: Bool

    public init(key: CoachControl.Key, code: UInt16, option: CoachControl.Option, from: String, changeable: Bool) {
        self.key = key
        self.code = code
        self.option = option
        self.from = from
        self.changeable = changeable
    }

    /// "Exposure compensation −0.7", for the button and the screen.
    public var title: String {
        let label = option.label.replacingOccurrences(of: "-", with: "−")
        return key == .exposureComp ? "\(key.name) \(label) EV" : "\(key.name) \(label)"
    }
}

/// Why the model's suggested change can't be offered.
public enum CoachChangeProblem: Error, Equatable, CustomStringConvertible {
    case unknownSetting(String)
    case notListed(setting: String)
    case notOnList(setting: String, value: String)
    case sameAsNow(setting: String)
    case notChangeable(setting: String)

    public var description: String {
        switch self {
        case .unknownSetting(let name): return "\"\(name)\" isn't a setting the coach can change"
        case .notListed(let setting): return "the camera didn't list its \(Self.lower(setting)) values"
        case .notOnList(let setting, let value): return "\(value) isn't on the camera's list for \(Self.lower(setting))"
        case .sameAsNow(let setting): return "\(Self.lower(setting)) is already set that way"
        case .notChangeable(let setting): return "the camera's current mode doesn't let \(Self.lower(setting)) change from the Mac"
        }
    }

    /// "shutter speed", but "ISO".
    static func lower(_ setting: String) -> String { setting == "ISO" ? setting : setting.lowercased() }
}

public enum CoachChanges {
    /// The change the model suggested, found on the camera's list, or why not.
    public static func resolve(setting: String, value: String, controls: [CoachControl]) -> Result<CoachChange, CoachChangeProblem> {
        guard let key = CoachControl.Key(name: setting) else { return .failure(.unknownSetting(setting)) }
        guard let control = controls.first(where: { $0.key == key }) else { return .failure(.notListed(setting: key.name)) }
        guard let option = control.option(matching: value) else { return .failure(.notOnList(setting: key.name, value: value)) }
        guard option.value != control.current else { return .failure(.sameAsNow(setting: key.name)) }
        return .success(CoachChange(key: key, code: control.code, option: option, from: control.currentLabel,
                                    changeable: control.changeable))
    }

    /// Whether Apply can send a tip's change now, against the settings as
    /// the camera reports them now (they may have changed since the tip):
    /// nil when it can, or why not.
    public static func problem(applying change: CoachChange, controls: [CoachControl]) -> CoachChangeProblem? {
        guard let control = controls.first(where: { $0.key == change.key }) else { return .notListed(setting: change.key.name) }
        guard control.options.contains(where: { $0.value == change.option.value }) else {
            return .notOnList(setting: change.key.name, value: change.option.label)
        }
        guard control.current != change.option.value else { return .sameAsNow(setting: change.key.name) }
        guard control.changeable else { return .notChangeable(setting: change.key.name) }
        return nil
    }
}
