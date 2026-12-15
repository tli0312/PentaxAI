import Foundation
import ImageKit

/// What a Camera Health report tells the model, from PentaxUtility's Camera
/// Health Log for one body. The log's notes (which can name photos) are
/// never sent.
public struct HealthReportInput: Codable, Sendable, Equatable {
    public struct ShutterChange: Codable, Sendable, Equatable {
        public var sinceDate: String
        public var daysSince: Int
        public var then: Int
        public var now: Int
        public var change: Int

        enum CodingKeys: String, CodingKey {
            case sinceDate, daysSince
            case then = "shutterCountThen"
            case now = "shutterCountNow"
            case change = "shotsTakenSince"
        }
    }

    public struct WentDown: Codable, Sendable, Equatable {
        public var date: String
        public var from: Int
        public var to: Int

        enum CodingKeys: String, CodingKey {
            case date
            case from = "shutterCountBefore"
            case to = "shutterCountAfter"
        }
    }

    public struct FirmwareChange: Codable, Sendable, Equatable {
        public var date: String
        public var from: String
        public var to: String
    }

    public struct Count: Codable, Sendable, Equatable {
        public var date: String
        public var count: Int
        public var previousDate: String?
        public var previousCount: Int?
    }

    public struct Dust: Codable, Sendable, Equatable {
        public var date: String
        public var spots: Int
        public var dark: Int?
        public var previousDate: String?
        public var previousSpots: Int?
        public var previousDark: Int?

        enum CodingKeys: String, CodingKey {
            case date, previousDate
            case spots = "dustSpots"
            case dark = "darkDustSpots"
            case previousSpots = "previousDustSpots"
            case previousDark = "previousDarkDustSpots"
        }
    }

    public var camera: String
    public var date: String
    public var firstEntryDate: String
    public var entriesInLog: Int
    public var shutterCount: Int?
    public var shutterCountDate: String?
    public var shutterChange: ShutterChange?
    public var shotsSinceFirstEntry: Int?
    public var shutterCountWentDown: WentDown?
    public var firmware: String?
    public var firmwareChange: FirmwareChange?
    public var batteryChargePercent: Int?
    public var temperatureC: Int?
    public var warmestC: Int?
    public var hotPixels: Count?
    public var dust: Dust?
    public var verdict: Verdict
    public var verdictReason: String

    enum CodingKeys: String, CodingKey {
        case camera, firstEntryDate, entriesInLog, shutterCount, shutterCountDate, shotsSinceFirstEntry,
             shutterCountWentDown, firmware, firmwareChange, temperatureC, verdict, verdictReason
        case date = "latestEntryDate"
        case shutterChange = "shutterCountChange"
        case batteryChargePercent = "batteryChargePercent_notBatteryHealth"
        case warmestC = "warmestEverC"
        case hotPixels = "hotPixelsAllLevelsAnyExposure"
        case dust = "sensorDust"
    }
}

/// Builds the Camera Health report: one per body in the log.
public enum HealthReport {
    public static let test = "Camera Health Log"
    public static let version = 1

    public static let background = """
    About this log: PentaxUtility's Camera Health Log keeps a reading when the camera is connected, when Camera \
    Info is read, when a photo is read, and when a hot pixel or dust check is saved. The shutter count is how \
    many shots the shutter has taken; it's a record of use, and this report doesn't judge it against a rated \
    life. A shutter count that goes down usually means two bodies' readings ended up in one history. The battery \
    figure is the charge level the camera reports over USB, not the battery's health. Temperature is the body's \
    own reading from photos; it follows the weather and use and isn't judged. Hot pixel counts here include every \
    level, from dark frames of any length and temperature, so they move with exposure and heat and aren't judged \
    here; the Hot Pixel Report does that. Dust spots come from Sensor Dust Checks; dark ones are the most likely \
    to show in photos, mostly at small apertures. A sensor clean removes most dust.
    """

    /// The entries of one body.
    public struct Group: Sendable, Equatable, Identifiable {
        public var key: String
        public var model: String
        public var bodyID: String?
        /// Oldest first.
        public var entries: [HealthEntry]
        public var id: String { key }
        public var latest: Date { entries.last?.date ?? .distantPast }
    }

    /// The log split by body, the most recently seen first. Entries with no
    /// reading are left out.
    public static func groups(_ entries: [HealthEntry], context: ReportContext) -> [Group] {
        var byKey: [String: [HealthEntry]] = [:]
        for e in entries where !e.isEmpty {
            byKey[context.bodyKey(e.model, e.bodyID), default: []].append(e)
        }
        return byKey.map { key, list -> Group in
            let sorted = list.sorted { $0.date < $1.date }
            let named = sorted.last { $0.bodyID != nil } ?? sorted.last!
            return Group(key: key, model: named.model, bodyID: named.bodyID, entries: sorted)
        }.sorted { $0.latest > $1.latest }
    }

    /// A short, stable name for a body's report that doesn't spell out its
    /// key: FNV-1a over the key, in hex.
    static func shortHash(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }

    public static func stem(_ group: Group) -> String {
        "health-\(shortHash(group.key))-\(TestRunStampFormat.stamp(group.latest))"
    }

    public static func makeInput(_ group: Group, context: ReportContext) -> HealthReportInput {
        let t = context.thresholds.health
        let entries = group.entries
        let day = ReportPrompt.day
        let last = entries.last?.date ?? Date()

        let shutter = entries.compactMap { e -> (date: Date, value: Int)? in e.shutterCount.map { (date: e.date, value: $0) } }
        var change: HealthReportInput.ShutterChange?
        if let now = shutter.last {
            let monthAgo = now.date.addingTimeInterval(-28 * 86400)
            if let then = shutter.last(where: { $0.date <= monthAgo }) ?? shutter.first, then.date < now.date {
                change = .init(sinceDate: day(then.date), daysSince: ReportPrompt.days(from: then.date, to: now.date),
                               then: then.value, now: now.value, change: now.value - then.value)
            }
        }
        var wentDown: HealthReportInput.WentDown?
        for i in shutter.indices.dropFirst() where shutter[i].value < shutter[i - 1].value {
            wentDown = .init(date: day(shutter[i].date), from: shutter[i - 1].value, to: shutter[i].value)
        }
        let first = shutter.first, latest = shutter.last
        let shotsSinceFirst = (first != nil && latest != nil && latest!.date > first!.date) ? latest!.value - first!.value : nil

        let firmware = entries.compactMap { e -> (date: Date, value: String)? in
            guard let f = e.firmware, !f.isEmpty else { return nil }
            return (date: e.date, value: f)
        }
        var firmwareChange: HealthReportInput.FirmwareChange?
        for i in firmware.indices.dropFirst() where firmware[i].value != firmware[i - 1].value {
            firmwareChange = .init(date: day(firmware[i].date), from: firmware[i - 1].value, to: firmware[i].value)
        }

        let hot = entries.compactMap { e -> (date: Date, value: Int)? in e.hotPixels.map { (date: e.date, value: $0) } }
        let hotPixels = hot.last.map { now -> HealthReportInput.Count in
            let before: (date: Date, value: Int)? = hot.count >= 2 ? hot[hot.count - 2] : nil
            return .init(date: day(now.date), count: now.value, previousDate: before.map { day($0.date) },
                         previousCount: before?.value)
        }
        let dusty = entries.filter { $0.dustSpots != nil }
        let dust = dusty.last.map { now -> HealthReportInput.Dust in
            let before: HealthEntry? = dusty.count >= 2 ? dusty[dusty.count - 2] : nil
            return .init(date: day(now.date), spots: now.dustSpots ?? 0, dark: now.darkDustSpots,
                         previousDate: before.map { day($0.date) }, previousSpots: before?.dustSpots,
                         previousDark: before?.darkDustSpots)
        }
        let temperatures = entries.compactMap(\.temperature)

        let (verdict, reason) = judge(hasReadings: !entries.isEmpty, wentDown: wentDown, dust: dust,
                                      change: change, thresholds: t)
        return HealthReportInput(
            camera: context.cameraName(group.model, group.bodyID), date: day(last),
            firstEntryDate: day(entries.first?.date ?? last), entriesInLog: entries.count,
            shutterCount: latest?.value, shutterCountDate: latest.map { day($0.date) }, shutterChange: change,
            shotsSinceFirstEntry: shotsSinceFirst, shutterCountWentDown: wentDown,
            firmware: firmware.last?.value, firmwareChange: firmwareChange,
            batteryChargePercent: entries.last(where: { $0.batteryPercent != nil })?.batteryPercent,
            temperatureC: entries.last(where: { $0.temperature != nil })?.temperature, warmestC: temperatures.max(),
            hotPixels: hotPixels, dust: dust, verdict: verdict, verdictReason: reason)
    }

    /// The verdict, from the thresholds alone.
    static func judge(hasReadings: Bool, wentDown: HealthReportInput.WentDown?, dust: HealthReportInput.Dust?,
                      change: HealthReportInput.ShutterChange?, thresholds t: HealthThresholds) -> (Verdict, String) {
        guard hasReadings else { return (.inconclusive, "the log has no readings for this camera yet") }
        if let wentDown {
            return (.watch, "the shutter count went down from \(wentDown.from) to \(wentDown.to) on \(wentDown.date), "
                    + "which usually means two bodies share this history")
        }
        if let dust, let before = dust.previousSpots, dust.spots - before >= t.dustIncrease {
            return (.watch, "dust spots went up from \(before) to \(dust.spots) since \(dust.previousDate ?? "the check before")")
        }
        if let dust, let dark = dust.dark, let before = dust.previousDark, dark - before >= t.darkDustIncrease {
            return (.watch, "dark dust spots went up from \(before) to \(dark) since \(dust.previousDate ?? "the check before")")
        }
        if let change, change.change > 0 {
            return (.pass, "nothing in the log needs attention; the shutter count went up \(change.change) "
                    + "since \(change.sinceDate)")
        }
        return (.pass, "nothing in the log needs attention")
    }

    public static func build(_ group: Group, context: ReportContext) -> BuiltReport {
        let input = makeInput(group, context: context)
        var rows = [FactRow("Camera", input.camera),
                    FactRow("Readings", "\(input.entriesInLog) since \(input.firstEntryDate)")]
        if let s = input.shutterCount, let d = input.shutterCountDate {
            rows.append(FactRow("Shutter count", "\(s.formatted()) on \(d)"))
        }
        if let c = input.shutterChange {
            rows.append(FactRow("Since \(c.sinceDate)", "\(c.change >= 0 ? "+" : "")\(c.change.formatted()) shots"))
        }
        if let f = input.firmware {
            rows.append(FactRow("Firmware", f + (input.firmwareChange.map { ", updated from \($0.from) on \($0.date)" } ?? "")))
        }
        if let b = input.batteryChargePercent { rows.append(FactRow("Battery charge", "\(b)% (last reading)")) }
        if let t = input.temperatureC {
            rows.append(FactRow("Temperature", "\(t) °C" + (input.warmestC.map { $0 > t ? ", warmest \($0) °C" : "" } ?? "")))
        }
        if let h = input.hotPixels { rows.append(FactRow("Hot pixels (all levels)", "\(h.count) on \(h.date)")) }
        if let d = input.dust {
            rows.append(FactRow("Dust spots", "\(d.spots)" + (d.dark.map { ", \($0) dark" } ?? "") + " on \(d.date)"
                                + (d.previousSpots.map { "; \($0) before" } ?? "")))
        }

        var charts: [ReportChart] = []
        let shutter = group.entries.compactMap { e in
            e.shutterCount.map { ReportChart.Point(x: e.date.timeIntervalSince1970, y: Double($0)) }
        }
        let shutterChart = ReportChart(title: "Shutter count", xTitle: "Date", yTitle: "Shots", xIsDate: true,
                                       series: [.init(name: "Shutter count", points: shutter)])
        if shutterChart.hasLine { charts.append(shutterChart) }
        let counts = ReportChart(
            title: "Hot pixels and dust", xTitle: "Date", yTitle: "Count", xIsDate: true,
            series: [
                ReportChart.Series(name: "Hot pixels (all levels)", points: group.entries.compactMap { e in
                    e.hotPixels.map { ReportChart.Point(x: e.date.timeIntervalSince1970, y: Double($0)) } }),
                ReportChart.Series(name: "Dust spots", points: group.entries.compactMap { e in
                    e.dustSpots.map { ReportChart.Point(x: e.date.timeIntervalSince1970, y: Double($0)) } }),
            ].filter { !$0.points.isEmpty },
            note: "Hot pixel counts here move with exposure and heat; the Hot Pixel Report compares them fairly.")
        if counts.hasLine { charts.append(counts) }

        let facts = ReportPrompt.json(input)
        return BuiltReport(test: test, stem: stem(group), camera: input.camera, date: group.latest,
                           verdict: input.verdict, verdictReason: input.verdictReason, rows: rows, charts: charts,
                           background: background, quickFacts: facts, carefulFacts: facts)
    }

    public static func listLine(_ group: Group) -> String {
        let count = group.entries.last(where: { $0.shutterCount != nil })?.shutterCount
        return "\(group.entries.count) readings" + (count.map { ", \($0.formatted()) shots" } ?? "")
    }
}

/// Dates in file names, as PentaxUtility writes them: "20261215-201503".
enum TestRunStampFormat {
    static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }
}
