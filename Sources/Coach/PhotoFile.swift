import Foundation
import ImageKit

/// The shooting settings a photo's file records (EXIF), read from the
/// properties ImageIO gives for the file. Built from a plain dictionary so it
/// is tested without ImageIO: the keys are ImageIO's own ("{Exif}",
/// "ExposureTime", and so on). RAW files (PEF, DNG) give these without being
/// decoded.
public struct PhotoExif: Sendable, Equatable, Codable {
    public var make: String?
    public var model: String?
    public var lens: String?
    /// Millimetres.
    public var focalLength: Double?
    public var focalLength35: Int?
    public var fNumber: Double?
    /// Seconds.
    public var exposureTime: Double?
    public var iso: Int?
    /// EV.
    public var exposureBias: Double?
    /// EXIF ExposureProgram: 1 manual, 2 program, 3 aperture priority, 4 shutter priority...
    public var exposureProgram: Int?
    /// EXIF MeteringMode: 1 average, 2 centre-weighted, 3 spot, 5 multi-segment...
    public var meteringMode: Int?
    /// EXIF Flash; bit 0 is set when it fired.
    public var flash: Int?
    /// EXIF WhiteBalance: 0 auto, 1 manual.
    public var whiteBalance: Int?
    /// As written in the file, "2026:12:17 20:10:00".
    public var taken: String?
    public var width: Int?
    public var height: Int?
    /// EXIF orientation, 1 to 8.
    public var orientation: Int?

    public init() {}

    public init(properties: [String: Any]) {
        let exif = properties["{Exif}"] as? [String: Any] ?? [:]
        let tiff = properties["{TIFF}"] as? [String: Any] ?? [:]
        let aux = properties["{ExifAux}"] as? [String: Any] ?? [:]
        let dng = properties["{DNG}"] as? [String: Any] ?? [:]
        make = Self.text(tiff["Make"])
        model = Self.text(tiff["Model"]) ?? Self.text(dng["UniqueCameraModel"])
        lens = Self.text(exif["LensModel"]) ?? Self.text(aux["LensModel"]) ?? Self.text(dng["LensModel"])
        focalLength = Self.number(exif["FocalLength"])
        focalLength35 = Self.number(exif["FocalLenIn35mmFilm"]).map { Int($0.rounded()) }
        fNumber = Self.number(exif["FNumber"])
        exposureTime = Self.number(exif["ExposureTime"])
        iso = (Self.number(exif["ISOSpeedRatings"]) ?? Self.number(exif["PhotographicSensitivity"])).map { Int($0.rounded()) }
        exposureBias = Self.number(exif["ExposureBiasValue"])
        exposureProgram = Self.number(exif["ExposureProgram"]).map { Int($0) }
        meteringMode = Self.number(exif["MeteringMode"]).map { Int($0) }
        flash = Self.number(exif["Flash"]).map { Int($0) }
        whiteBalance = Self.number(exif["WhiteBalance"]).map { Int($0) }
        taken = Self.text(exif["DateTimeOriginal"]) ?? Self.text(tiff["DateTime"])
        width = Self.number(properties["PixelWidth"]).map { Int($0) }
        height = Self.number(properties["PixelHeight"]).map { Int($0) }
        orientation = Self.number(properties["Orientation"]).map { Int($0) } ?? Self.number(tiff["Orientation"]).map { Int($0) }
        if let o = orientation, !(1...8).contains(o) { orientation = nil }
    }

    /// The camera's name as the file gives it, such as "PENTAX K-1".
    public var body: String? { model }

    /// True when the file records any shooting setting at all.
    public var hasSettings: Bool {
        fNumber != nil || exposureTime != nil || iso != nil || exposureBias != nil
    }

    // MARK: Written out

    /// "1/30 s", "2 s" or "0.5 s".
    public static func shutterText(_ seconds: Double) -> String {
        guard seconds > 0 else { return "\(seconds) s" }
        if seconds < 0.4 {
            return "1/\(Int((1 / seconds).rounded())) s"
        }
        return trimmed(seconds) + " s"
    }

    /// "f/5.6", "f/8".
    public static func apertureText(_ f: Double) -> String { "f/" + trimmed(f) }

    /// "+0.7 EV", "-1.3 EV", "0.0 EV".
    public static func evText(_ ev: Double) -> String {
        abs(ev) < 0.05 ? "0.0 EV" : String(format: "%+.1f EV", ev)
    }

    static func trimmed(_ v: Double) -> String {
        if abs(v - v.rounded()) < 0.05 { return String(Int(v.rounded())) }
        return String(format: "%.1f", v)
    }

    public static func programName(_ code: Int) -> String? {
        switch code {
        case 1: return "Manual"
        case 2: return "Program"
        case 3: return "Aperture priority"
        case 4: return "Shutter priority"
        case 5: return "Creative program"
        case 6: return "Action program"
        case 7: return "Portrait program"
        case 8: return "Landscape program"
        default: return nil
        }
    }

    public static func meteringName(_ code: Int) -> String? {
        switch code {
        case 1: return "Average"
        case 2: return "Centre-weighted"
        case 3: return "Spot"
        case 4: return "Multi-spot"
        case 5: return "Multi-segment"
        case 6: return "Partial"
        default: return nil
        }
    }

    /// The settings as "Name: value" lines, the same on screen and in the
    /// prompt, so the numbers the model repeats can be checked against them.
    /// The camera's name and the date are kept apart (see `cameraLine`,
    /// `takenText`): the date's numbers mean nothing to the model.
    public var lines: [String] {
        var out: [String] = []
        if let lens { out.append("Lens: \(lens)") }
        if let focalLength {
            var text = "Focal length: \(Self.trimmed(focalLength)) mm"
            if let f35 = focalLength35, abs(Double(f35) - focalLength) >= 1 { text += " (\(f35) mm in full-frame terms)" }
            out.append(text)
        }
        if let program = exposureProgram.flatMap(Self.programName) { out.append("Exposure mode: \(program)") }
        if let fNumber { out.append("Aperture: \(Self.apertureText(fNumber))") }
        if let exposureTime { out.append("Shutter speed: \(Self.shutterText(exposureTime))") }
        if let iso { out.append("ISO: \(iso)") }
        if let exposureBias { out.append("Exposure compensation: \(Self.evText(exposureBias))") }
        if let metering = meteringMode.flatMap(Self.meteringName) { out.append("Metering: \(metering)") }
        if let whiteBalance { out.append("White balance: \(whiteBalance == 0 ? "Auto" : "Manual (set on the camera)")") }
        if let flash { out.append(flash & 1 == 1 ? "Flash: fired" : "Flash: didn't fire") }
        return out
    }

    /// "17 Dec 2026, 20:10", for the screen only.
    public var takenText: String? {
        guard let taken else { return nil }
        let parse = DateFormatter()
        parse.locale = Locale(identifier: "en_US_POSIX")
        parse.dateFormat = "yyyy:MM:dd HH:mm:ss"
        guard let date = parse.date(from: taken) else { return taken }
        let show = DateFormatter()
        show.dateStyle = .medium
        show.timeStyle = .short
        return show.string(from: date)
    }

    // MARK: Reading values

    static func text(_ any: Any?) -> String? {
        guard let s = any as? String else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
        return t.isEmpty ? nil : t
    }

    static func number(_ any: Any?) -> Double? {
        switch any {
        case let n as NSNumber: return n.doubleValue
        case let d as Double: return d
        case let i as Int: return Double(i)
        case let s as String: return Double(s.trimmingCharacters(in: .whitespaces))
        case let a as [Any]: return a.first.flatMap { number($0) }
        default: return nil
        }
    }
}

/// What a RAW file holds besides its sensor data: the JPEG previews the
/// camera wrote into it, and how many raw frames it has (four for Pixel
/// Shift). Read by walking the file's TIFF directories, so nothing is decoded:
/// PEF and DNG are both TIFF-based. Foundation only, so it is tested with
/// made-up files.
public enum RawFileContents {
    /// One JPEG inside the file.
    public struct Preview: Sendable, Equatable {
        public var offset: Int
        public var length: Int
        public var width: Int
        public var height: Int
        public var longEdge: Int { max(width, height) }
    }

    public struct Contents: Sendable, Equatable {
        public var previews: [Preview]
        /// Directories that hold raw sensor data (CFA or linear raw). Pixel
        /// Shift files have four; ordinary ones one. Zero when the file
        /// doesn't say.
        public var rawFrames: Int

        /// The biggest preview, the one to coach from.
        public var largest: Preview? {
            previews.max { ($0.width * $0.height, $0.length) < ($1.width * $1.height, $1.length) }
        }

        public var isPixelShift: Bool { rawFrames >= 2 }
    }

    public static func read(_ data: Data) -> Contents {
        data.withUnsafeBytes { raw -> Contents in
            var walker = TIFFWalker(bytes: raw)
            return walker.walk()
        }
    }

    /// Width and height from a baseline or progressive JPEG's frame header,
    /// or nil for anything else (a lossless JPEG, as DNG raw tiles use, is
    /// sensor data, not a preview).
    public static func jpegSize(_ data: Data) -> (width: Int, height: Int)? {
        data.withUnsafeBytes { raw in jpegSize(raw, offset: 0, length: raw.count) }
    }

    static func jpegSize(_ b: UnsafeRawBufferPointer, offset: Int, length: Int) -> (width: Int, height: Int)? {
        let end = min(b.count, offset + length)
        guard offset >= 0, offset + 4 <= end, b[offset] == 0xFF, b[offset + 1] == 0xD8 else { return nil }
        var i = offset + 2
        var steps = 0
        while i + 4 <= end, steps < 200 {
            steps += 1
            guard b[i] == 0xFF else { return nil }
            var m = i + 1
            while m < end, b[m] == 0xFF { m += 1 } // fill bytes
            guard m + 2 < end else { return nil }
            let marker = b[m]
            if marker == 0x01 || (0xD0...0xD7).contains(marker) {
                i = m + 1
                continue
            }
            let segment = Int(b[m + 1]) << 8 | Int(b[m + 2])
            guard segment >= 2 else { return nil }
            if marker == 0xC0 || marker == 0xC1 || marker == 0xC2 {
                guard m + 8 < end else { return nil }
                let height = Int(b[m + 4]) << 8 | Int(b[m + 5])
                let width = Int(b[m + 6]) << 8 | Int(b[m + 7])
                return width > 0 && height > 0 ? (width, height) : nil
            }
            // Any other frame type (lossless, arithmetic) or the scan
            // before a frame header: not a preview.
            if (0xC3...0xCF).contains(marker) && marker != 0xC4 && marker != 0xC8 && marker != 0xCC { return nil }
            if marker == 0xDA || marker == 0xD9 { return nil }
            i = m + 1 + segment
        }
        return nil
    }
}

/// Walks a TIFF file's directories: the main chain, SubIFDs, the EXIF
/// directory and Pentax's maker note, collecting JPEG previews and counting
/// raw frames. Every offset is checked against the file's size, and each
/// directory is read once, so a broken file can't loop or read past its end.
struct TIFFWalker {
    let b: UnsafeRawBufferPointer
    private var visited: Set<Int> = []
    private var previews: [RawFileContents.Preview] = []
    private var rawFrames = 0

    static let maxDirectories = 64
    static let maxEntries = 512

    init(bytes: UnsafeRawBufferPointer) { b = bytes }

    mutating func walk() -> RawFileContents.Contents {
        guard b.count >= 8 else { return .init(previews: [], rawFrames: 0) }
        let little: Bool
        if b[0] == 0x49, b[1] == 0x49 { little = true } else if b[0] == 0x4D, b[1] == 0x4D { little = false } else {
            return .init(previews: [], rawFrames: 0)
        }
        guard u16(2, little) == 42, var offset = u32(4, little) else { return .init(previews: [], rawFrames: 0) }
        var chain = 0
        while offset != 0, chain < Self.maxDirectories {
            chain += 1
            guard let next = directory(at: offset, little: little, depth: 0) else { break }
            offset = next
        }
        var seen = Set<Int>()
        let unique = previews.filter { seen.insert($0.offset).inserted }
        return .init(previews: unique, rawFrames: rawFrames)
    }

    /// Reads one directory and what hangs off it; returns the link to the
    /// next directory in its chain, or nil when this isn't a directory.
    private mutating func directory(at offset: Int, little: Bool, depth: Int, base: Int = 0, makerNote: Bool = false) -> Int? {
        guard depth <= 3, visited.count < Self.maxDirectories, !visited.contains(offset),
              let count = u16(offset, little), count > 0, count <= Self.maxEntries,
              offset + 2 + count * 12 + 4 <= b.count else { return nil }
        visited.insert(offset)
        var tags: [Int: [Int]] = [:]
        for k in 0..<count {
            let e = offset + 2 + k * 12
            guard let tag = u16(e, little), let type = u16(e + 2, little), let n = u32(e + 4, little) else { continue }
            tags[tag] = values(entry: e, type: type, count: n, little: little, base: base)
        }
        let next = u32(offset + 2 + count * 12, little) ?? 0

        if makerNote {
            // Pentax: 0x0004 PreviewImageLength, 0x0005 PreviewImageStart.
            if let length = tags[0x0004]?.first, let start = tags[0x0005]?.first {
                // PEF counts from the file's start; some files count from
                // the maker note. The JPEG's own start marker says which.
                for at in [start, start + base] { addPreview(offset: at, length: length) }
            }
            return next
        }

        let photometric = tags[0x0106]?.first
        if photometric == 32803 || photometric == 34892 { rawFrames += 1 }
        if let start = tags[0x0201]?.first, let length = tags[0x0202]?.first {
            addPreview(offset: start, length: length)
        }
        if let compression = tags[0x0103]?.first, compression == 6 || compression == 7,
           photometric != 32803, photometric != 34892,
           let strips = tags[0x0111], strips.count == 1, let lengths = tags[0x0117], lengths.count == 1 {
            addPreview(offset: strips[0], length: lengths[0])
        }
        for sub in tags[0x014A] ?? [] { _ = directory(at: sub, little: little, depth: depth + 1) }
        if let exif = tags[0x8769]?.first { _ = directory(at: exif, little: little, depth: depth + 1) }
        if let note = tags[0x927C], note.count == 2 { makerNoteDirectory(start: note[0], length: note[1], little: little, depth: depth) }
        return next
    }

    /// Pentax maker notes start "AOC\0" (byte order next, or two spaces for
    /// the file's own) or "PENTAX \0" (byte order next, offsets from the
    /// note's start).
    private mutating func makerNoteDirectory(start: Int, length: Int, little: Bool, depth: Int) {
        guard start >= 0, start + 12 <= b.count else { return }
        func bytesEqual(_ text: String, at: Int) -> Bool {
            let u = Array(text.utf8)
            guard at + u.count <= b.count else { return false }
            return (0..<u.count).allSatisfy { b[at + $0] == u[$0] }
        }
        func order(at: Int) -> Bool {
            if b[at] == 0x49, b[at + 1] == 0x49 { return true }
            if b[at] == 0x4D, b[at + 1] == 0x4D { return false }
            return little
        }
        if bytesEqual("AOC\0", at: start) {
            _ = directory(at: start + 6, little: order(at: start + 4), depth: depth + 1, base: 0, makerNote: true)
        } else if bytesEqual("PENTAX \0", at: start) {
            _ = directory(at: start + 10, little: order(at: start + 8), depth: depth + 1, base: start, makerNote: true)
        }
    }

    private mutating func addPreview(offset: Int, length: Int) {
        guard offset > 0, length > 64, offset + length <= b.count,
              let size = RawFileContents.jpegSize(b, offset: offset, length: length) else { return }
        previews.append(.init(offset: offset, length: length, width: size.width, height: size.height))
    }

    /// The numbers in a SHORT, LONG or IFD entry (up to 64 of them), or the
    /// (offset, length) of an UNDEFINED one such as the maker note.
    private func values(entry e: Int, type: Int, count: Int, little: Bool, base: Int) -> [Int] {
        let size: Int
        switch type {
        case 3: size = 2
        case 4, 9, 13: size = 4
        case 7: // UNDEFINED: hand back where it is and how long
            if count <= 4 { return [e + 8, count] }
            guard let at = u32(e + 8, little) else { return [] }
            return [at + base, count]
        default: return []
        }
        let n = min(count, 64)
        let start: Int
        if size * count <= 4 { start = e + 8 } else {
            guard let at = u32(e + 8, little) else { return [] }
            start = at + base
        }
        var out: [Int] = []
        for k in 0..<n {
            let v = size == 2 ? u16(start + k * 2, little) : u32(start + k * 4, little)
            guard let v else { break }
            out.append(v)
        }
        return out
    }

    private func u16(_ at: Int, _ little: Bool) -> Int? {
        guard at >= 0, at + 2 <= b.count else { return nil }
        return little ? Int(b[at]) | Int(b[at + 1]) << 8 : Int(b[at]) << 8 | Int(b[at + 1])
    }

    private func u32(_ at: Int, _ little: Bool) -> Int? {
        guard at >= 0, at + 4 <= b.count else { return nil }
        let v = (0..<4).map { Int(b[at + $0]) }
        return little ? v[0] | v[1] << 8 | v[2] << 16 | v[3] << 24 : v[0] << 24 | v[1] << 16 | v[2] << 8 | v[3]
    }
}

/// A photo in the folder Photo Review shows.
public struct PhotoFile: Sendable, Equatable, Hashable, Identifiable {
    public var url: URL
    public var modified: Date
    public var size: Int64
    public var id: URL { url }
    public var name: String { url.lastPathComponent }
    public var isRaw: Bool { ImageFormats.isRaw(url) }

    public init(url: URL, modified: Date, size: Int64) {
        self.url = url
        self.modified = modified
        self.size = size
    }

    /// "PEF (RAW)", "JPEG", for the prompt: the kind, never the name.
    public var kind: String {
        let ext = url.pathExtension.uppercased()
        switch ext {
        case "JPG", "JPEG": return "JPEG"
        default: return isRaw ? "\(ext) (RAW)" : ext
        }
    }

    /// The photos in `folder` (not its subfolders), newest first. Hidden
    /// files and anything that isn't a photo are left out.
    public static func list(_ folder: URL) -> [PhotoFile] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        guard let items = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                                      options: [.skipsHiddenFiles]) else { return [] }
        return items.compactMap { url -> PhotoFile? in
            guard ImageFormats.isCandidate(url),
                  let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { return nil }
            return PhotoFile(url: url, modified: values.contentModificationDate ?? .distantPast,
                             size: Int64(values.fileSize ?? 0))
        }
        .sorted { ($0.modified, $0.name) > ($1.modified, $1.name) }
    }
}
