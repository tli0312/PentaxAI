import Foundation

/// One live view session's tips, with the readings each came from and your
/// thumbs up or down, saved on this Mac. Over time this shows which tips
/// are useful. Never committed, never sent anywhere.
public struct CoachSession: Codable, Sendable, Equatable {
    public struct Entry: Codable, Sendable, Equatable, Identifiable {
        public var id: UUID { tip.id }
        public var tip: CoachTip
        public var readings: LiveReadings
        /// The settings as the model saw them, "Name: value".
        public var settings: [String]
        /// True for useful, false for not, nil until rated.
        public var useful: Bool?
        /// The frame's small picture, in the session's folder.
        public var thumbnail: String?
        /// When the suggested change was applied, if it was.
        public var appliedAt: Date?

        public init(tip: CoachTip, readings: LiveReadings, settings: [String], useful: Bool? = nil,
                    thumbnail: String? = nil, appliedAt: Date? = nil) {
            self.tip = tip
            self.readings = readings
            self.settings = settings
            self.useful = useful
            self.thumbnail = thumbnail
            self.appliedAt = appliedAt
        }
    }

    public var started: Date
    public var body: String
    public var promptVersion: Int
    public var entries: [Entry]

    public init(started: Date, body: String, promptVersion: Int = CoachPrompt.version, entries: [Entry] = []) {
        self.started = started
        self.body = body
        self.promptVersion = promptVersion
        self.entries = entries
    }

    public var usefulCount: Int { entries.filter { $0.useful == true }.count }
    public var notUsefulCount: Int { entries.filter { $0.useful == false }.count }

    /// "6 of 8 rated useful", or nil before any rating.
    public var ratingSummary: String? {
        let rated = usefulCount + notUsefulCount
        guard rated > 0 else { return nil }
        return "\(usefulCount) of \(rated) rated useful"
    }

    /// The session's file and folder name, such as "2026-12-17 21-40-05".
    public var name: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH-mm-ss"
        return f.string(from: started)
    }
}

/// Saves sessions as JSON, with thumbnails in a folder of the same name.
public struct CoachHistoryStore: Sendable {
    public let folder: URL

    public init(folder: URL) { self.folder = folder }

    public func save(_ session: CoachSession) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(session).write(to: folder.appendingPathComponent(session.name + ".json"), options: .atomic)
    }

    /// Writes a thumbnail and returns its name inside the session's folder.
    public func saveThumbnail(_ jpeg: Data, for session: CoachSession, tip: UUID) throws -> String {
        let sub = folder.appendingPathComponent(session.name, isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        let name = tip.uuidString + ".jpg"
        try jpeg.write(to: sub.appendingPathComponent(name), options: .atomic)
        return session.name + "/" + name
    }

    public func load(_ url: URL) throws -> CoachSession {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(CoachSession.self, from: Data(contentsOf: url))
    }
}
