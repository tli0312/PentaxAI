import Foundation
import ManualIndex

/// A guide for one kind of photography: a plain text file that teaches the
/// AI coach what a photographer of that kind looks for. It goes with every
/// tip and review for that kind. Each kind has its own file, named after it,
/// such as "portrait.md".
///
/// The file is Markdown. Text between <!-- and --> is a note for whoever
/// edits it and is never sent. A section headed "# Live View" goes only with
/// live view tips, one headed "# Photo Review" only with photo reviews, and
/// every other section with both.
///
/// A line "Version: 2, 2027-01-15" inside the note at the top numbers the
/// file. The number goes into the guide's label, which is saved with every
/// tip and review next to your rating, so a new version of a guide can later
/// be judged against how its tips were rated.
public struct CoachGuide: Sendable, Equatable {
    public enum Use: Sendable { case liveView, photoReview }

    /// Where the file came from.
    public enum Origin: String, Sendable, Codable {
        case builtIn = "built in"
        case yours = "your copy"
    }

    public var mode: ShootingMode
    public var origin: Origin
    public var url: URL
    /// The whole file as written.
    public var raw: String

    /// Larger files aren't sent: they would slow every tip down.
    public static let maxBytes = 48_000

    public init(mode: ShootingMode, origin: Origin, url: URL, raw: String) {
        self.mode = mode
        self.origin = origin
        self.url = url
        self.raw = raw
    }

    /// "Studio guide v2, built in", for the screen and saved tips and reviews.
    /// Without a version line, "Studio guide, built in".
    public var label: String {
        let number = version.map { " v\($0)" } ?? ""
        return "\(mode.name) guide\(number), \(origin.rawValue)"
    }

    /// The file's version number, from its "Version:" line.
    public var version: Int? { Self.versionLine(raw)?.number }

    /// The date on its "Version:" line, as written, such as "2027-01-15".
    public var versionDate: String? { Self.versionLine(raw)?.date }

    /// Reads "Version: 2, 2027-01-15" (the date is optional) from the first
    /// line that starts with "Version:".
    public static func versionLine(_ raw: String) -> (number: Int, date: String?)? {
        for line in raw.components(separatedBy: .newlines) {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.lowercased().hasPrefix("version:") else { continue }
            let rest = t.dropFirst("version:".count)
            let parts = rest.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let first = parts.first, let number = Int(first) else { return nil }
            let date = parts.count > 1 && !parts[1].isEmpty ? parts[1] : nil
            return (number: number, date: date)
        }
        return nil
    }

    /// The text sent for one use: the notes left out, and the other use's section.
    public func text(for use: Use) -> String {
        Self.text(raw, for: use)
    }

    public static func text(_ raw: String, for use: Use) -> String {
        var t = raw.replacingOccurrences(of: "\r\n", with: "\n")
        if let comments = try? NSRegularExpression(pattern: "<!--.*?-->", options: [.dotMatchesLineSeparators]) {
            t = comments.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: "")
        }
        var kept: [String] = []
        var keep = true
        for line in t.components(separatedBy: "\n") {
            if line.hasPrefix("# ") {
                let heading = line.dropFirst(2).trimmingCharacters(in: .whitespaces).lowercased()
                switch heading {
                case "live view": keep = use == .liveView
                case "photo review": keep = use == .photoReview
                default: keep = true
                }
            }
            if keep { kept.append(line.trimmingCharacters(in: .whitespaces).isEmpty ? "" : line) }
        }
        // No more than one empty line in a row.
        var out: [String] = []
        for line in kept where !(line.isEmpty && (out.last?.isEmpty ?? true)) { out.append(line) }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public enum CoachGuideProblem: Error, Equatable, CustomStringConvertible {
    case tooLarge(String)
    case unreadable(String)

    public var description: String {
        switch self {
        case .tooLarge(let name): return "\(name) is larger than \(CoachGuide.maxBytes / 1000) KB, so it wasn't sent"
        case .unreadable(let name): return "\(name) couldn't be read as text"
        }
    }
}

/// Where the guides are: your own copies first, then the ones that come
/// with the app. A guide is read again for every request, so an edit counts
/// from the next tip or review on.
public struct CoachGuideLibrary: Sendable {
    /// The folder for your own copies.
    public var yours: URL
    /// The folders the app's own guides may be in, first found wins.
    public var builtIn: [URL]

    public init(yours: URL, builtIn: [URL]) {
        self.yours = yours
        self.builtIn = builtIn
    }

    public static func fileName(for mode: ShootingMode) -> String { mode.rawValue + ".md" }

    public func yourURL(for mode: ShootingMode) -> URL {
        yours.appendingPathComponent(Self.fileName(for: mode))
    }

    public func builtInURL(for mode: ShootingMode) -> URL? {
        builtIn.map { $0.appendingPathComponent(Self.fileName(for: mode)) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    public func hasYourCopy(for mode: ShootingMode) -> Bool {
        FileManager.default.fileExists(atPath: yourURL(for: mode).path)
    }

    /// True when this kind of photography has a guide, yours or the app's.
    public func hasGuide(for mode: ShootingMode) -> Bool {
        hasYourCopy(for: mode) || builtInURL(for: mode) != nil
    }

    /// The guide to use, or nil when this kind has none.
    public func guide(for mode: ShootingMode) throws -> CoachGuide? {
        let found: (URL, CoachGuide.Origin)?
        if hasYourCopy(for: mode) {
            found = (yourURL(for: mode), .yours)
        } else {
            found = builtInURL(for: mode).map { ($0, .builtIn) }
        }
        guard let found else { return nil }
        let (url, origin) = found
        let name = "The \(mode.name) guide (\(origin.rawValue))"
        guard let data = try? Data(contentsOf: url) else { throw CoachGuideProblem.unreadable(name) }
        guard data.count <= CoachGuide.maxBytes else { throw CoachGuideProblem.tooLarge(name) }
        guard let raw = String(data: data, encoding: .utf8) else { throw CoachGuideProblem.unreadable(name) }
        guard !CoachGuide.text(raw, for: .photoReview).isEmpty || !CoachGuide.text(raw, for: .liveView).isEmpty else { return nil }
        return CoachGuide(mode: mode, origin: origin, url: url, raw: raw)
    }

    /// Your copy, made from the app's own first if you don't have one yet.
    @discardableResult
    public func makeYourCopy(for mode: ShootingMode) throws -> URL {
        let url = yourURL(for: mode)
        guard !FileManager.default.fileExists(atPath: url.path) else { return url }
        try FileManager.default.createDirectory(at: yours, withIntermediateDirectories: true)
        if let source = builtInURL(for: mode) {
            try FileManager.default.copyItem(at: source, to: url)
        } else {
            try Data("# \(mode.name) guide\n\n".utf8).write(to: url)
        }
        return url
    }

    /// Moves your copy to the Trash, so the app's own is used again.
    public func removeYourCopy(for mode: ShootingMode) throws {
        let url = yourURL(for: mode)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }
}

/// How the studio is lit, as far as the app can tell. With flash (strobes)
/// the live view shows only the modelling lamps, and the flash's power and
/// the aperture set the exposure, so exposure compensation and ISO aren't
/// suggested and the live view's brightness isn't judged.
public enum StudioLight: String, Sendable, Codable {
    case strobes, continuous

    /// From the camera's settings in live view: M, X and B are how flash is
    /// shot; P, Av, Tv, Sv and TAv mean continuous light. Unknown counts as flash.
    public static func from(settings: [CameraSetting]) -> StudioLight {
        guard let mode = settings.first(where: { $0.key == .exposureMode && $0.known })?.value else { return .strobes }
        let first = mode.trimmingCharacters(in: .whitespaces).prefix(1).uppercased()
        return ["M", "X", "B"].contains(first) ? .strobes : .continuous
    }

    /// From the photo's file: the flash fired, or it was shot in manual.
    /// A photo that says neither, in an automatic mode, was continuous light.
    public static func from(exif: PhotoExif) -> StudioLight {
        if let flash = exif.flash, flash & 1 == 1 { return .strobes }
        guard let program = exif.exposureProgram else { return .strobes }
        return program == 1 || program == 0 ? .strobes : .continuous
    }

    /// The settings the coach may suggest under this light.
    public var settingKeys: [CoachControl.Key] {
        switch self {
        case .strobes: return [.aperture, .shutter, .whiteBalance]
        case .continuous: return CoachControl.Key.allCases
        }
    }

    /// The line the model gets, for live view or a photo.
    public func promptLine(liveView: Bool) -> String {
        switch self {
        case .strobes where liveView:
            return "Studio light: flash (strobes), from the camera's exposure mode. The live view shows only the modelling lamps and room light, so its brightness, clipping and colour don't show the photo: don't judge them, and don't suggest exposure compensation or ISO."
        case .strobes:
            return "Studio light: flash (strobes), from the file. The flash's power and the aperture set this exposure: to change it, say which light to make stronger or weaker, or change the aperture; never suggest exposure compensation or ISO."
        case .continuous where liveView:
            return "Studio light: continuous (the camera is in an automatic exposure mode), so the live view shows the light as the photo will have it."
        case .continuous:
            return "Studio light: continuous, from the file (no flash fired, automatic exposure mode)."
        }
    }
}
