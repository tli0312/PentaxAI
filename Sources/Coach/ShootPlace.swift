import Foundation

// Where a Shoot Plan is for: a place typed by name, found with Apple's map
// search (in the app, behind PlaceSearching), or typed as coordinates. The
// last 20 places found are remembered with their coordinates and time
// zone, so planning for one again needs no lookup and works offline.

/// A place, with its coordinates and time zone.
public struct ShootPlace: Codable, Sendable, Equatable, Identifiable {
    public var name: String
    public var latitude: Double
    public var longitude: Double
    /// An IANA name such as "America/Los_Angeles", or "GMT-8" when guessed.
    public var timeZoneID: String
    /// True when the time zone was worked out from the longitude alone,
    /// with no map search to ask: summer time and borders aren't known.
    public var timeZoneGuessed: Bool

    public init(name: String, latitude: Double, longitude: Double, timeZoneID: String, timeZoneGuessed: Bool = false) {
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.timeZoneID = timeZoneID
        self.timeZoneGuessed = timeZoneGuessed
    }

    public var id: String { "\(name)|\(coordinateText)" }

    public var timeZone: TimeZone { TimeZone(identifier: timeZoneID) ?? PlaceInput.guessedTimeZone(longitude: longitude) }

    /// "37.8700, -122.2600".
    public var coordinateText: String { String(format: "%.4f, %.4f", latitude, longitude) }
}

/// Reading what was typed in the place box.
public enum PlaceInput {
    /// "37.87, -122.26", "37.87 -122.26" or "37.87°N 122.26°W" as latitude
    /// and longitude, or nil when the text isn't coordinates.
    public static func coordinates(in text: String) -> (latitude: Double, longitude: Double)? {
        let upper = text.uppercased().replacingOccurrences(of: "°", with: " ")
        let pattern = #"^\s*(-?\d{1,2}(?:\.\d+)?)\s*([NS])?\s*[,;\s]\s*(-?\d{1,3}(?:\.\d+)?)\s*([EW])?\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: upper, range: NSRange(upper.startIndex..., in: upper)) else { return nil }
        func group(_ i: Int) -> String? {
            Range(match.range(at: i), in: upper).map { String(upper[$0]) }
        }
        guard var lat = group(1).flatMap(Double.init), var lon = group(3).flatMap(Double.init) else { return nil }
        if group(2) == "S" { lat = -abs(lat) }
        if group(4) == "W" { lon = -abs(lon) }
        guard abs(lat) <= 90, abs(lon) <= 180 else { return nil }
        return (lat, lon)
    }

    /// A time zone from the longitude alone: one hour per 15°.
    public static func guessedTimeZone(longitude: Double) -> TimeZone {
        let hours = Int((longitude / 15).rounded())
        return TimeZone(secondsFromGMT: hours * 3600) ?? .current
    }
}

/// The places found before, newest first.
public struct RecentPlaces: Codable, Sendable, Equatable {
    public static let limit = 20
    public private(set) var places: [ShootPlace]

    public init(places: [ShootPlace] = []) {
        self.places = Array(places.prefix(Self.limit))
    }

    /// Puts a place first, dropping an older entry with the same name and
    /// the oldest past the limit.
    public mutating func add(_ place: ShootPlace) {
        places.removeAll { $0.name.lowercased() == place.name.lowercased() || $0.coordinateText == place.coordinateText }
        places.insert(place, at: 0)
        if places.count > Self.limit { places.removeLast(places.count - Self.limit) }
    }

    public mutating func remove(_ place: ShootPlace) {
        places.removeAll { $0.id == place.id }
    }

    /// A remembered place whose name is what was typed, ignoring case and
    /// spaces at the ends.
    public func match(_ text: String) -> ShootPlace? {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !typed.isEmpty else { return nil }
        return places.first { $0.name.lowercased() == typed }
    }

    public static let defaultsKey = "ShootPlan.recentPlaces"

    public static func load(from defaults: UserDefaults = .standard) -> RecentPlaces {
        guard let data = defaults.data(forKey: defaultsKey),
              let recent = try? JSONDecoder().decode(RecentPlaces.self, from: data) else { return RecentPlaces() }
        return recent
    }

    public func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.defaultsKey) }
    }
}

/// Finds places by name, and a place's time zone: Apple's map search in
/// the app, or a fake in tests.
public protocol PlaceSearching: Sendable {
    /// Matches for the name, best first.
    func search(_ text: String) async throws -> [ShootPlace]
    /// The time zone at coordinates, or nil when it can't be found.
    func timeZone(latitude: Double, longitude: Double) async -> TimeZone?
}

/// Why a place couldn't be found.
public enum PlaceProblem: Error, Equatable, Sendable, CustomStringConvertible {
    case empty
    case notFound(String)
    case unreachable(String)

    public var description: String {
        switch self {
        case .empty:
            return "Type a place name, such as \"Point Reyes Lighthouse\", or its coordinates, such as 37.87, -122.26."
        case .notFound(let text):
            return "Apple's map search found nothing for \"\(text)\". Try a nearby town, or type the coordinates, such as 37.87, -122.26."
        case .unreachable(let why):
            return "Finding a new place needs the internet once, and Apple's map search couldn't be reached (\(why)). Connect, or type the place's coordinates, such as 37.87, -122.26."
        }
    }
}

/// What the place box led to: the place, other matches to pick instead,
/// and whether it came from the recent places.
public struct PlaceFound: Sendable, Equatable {
    public var place: ShootPlace
    public var others: [ShootPlace]
    public var fromRecent: Bool

    public init(place: ShootPlace, others: [ShootPlace] = [], fromRecent: Bool = false) {
        self.place = place
        self.others = others
        self.fromRecent = fromRecent
    }
}

public enum PlaceLookup {
    /// Coordinates first, then a recent place with that name, then the map
    /// search. Coordinates get their time zone from the searcher when it
    /// answers, and a guess from the longitude when it doesn't.
    public static func find(_ text: String, recent: RecentPlaces, searcher: PlaceSearching?) async -> Result<PlaceFound, PlaceProblem> {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return .failure(.empty) }
        if let c = PlaceInput.coordinates(in: typed) {
            let name = String(format: "%.4f, %.4f", c.latitude, c.longitude)
            if let known = recent.places.first(where: { $0.coordinateText == name && !$0.timeZoneGuessed }) {
                return .success(PlaceFound(place: known, fromRecent: true))
            }
            if let zone = await searcher?.timeZone(latitude: c.latitude, longitude: c.longitude) {
                return .success(PlaceFound(place: ShootPlace(name: name, latitude: c.latitude, longitude: c.longitude,
                                                             timeZoneID: zone.identifier)))
            }
            let guess = PlaceInput.guessedTimeZone(longitude: c.longitude)
            return .success(PlaceFound(place: ShootPlace(name: name, latitude: c.latitude, longitude: c.longitude,
                                                         timeZoneID: guess.identifier, timeZoneGuessed: true)))
        }
        if let known = recent.match(typed) {
            return .success(PlaceFound(place: known, fromRecent: true))
        }
        guard let searcher else { return .failure(.unreachable("no map search")) }
        do {
            let found = try await searcher.search(typed)
            guard let first = found.first else { return .failure(.notFound(typed)) }
            return .success(PlaceFound(place: first, others: Array(found.dropFirst().prefix(5))))
        } catch let problem as PlaceProblem {
            return .failure(problem)
        } catch {
            return .failure(.unreachable(error.localizedDescription))
        }
    }
}
