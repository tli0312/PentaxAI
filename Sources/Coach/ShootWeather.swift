import Foundation
import ManualIndex

// The Weather card: Open-Meteo's hourly forecast for the plan's day, with a
// good, fair or poor mark per hour for the kind of photo. Only the
// coordinates, the time zone and the dates are sent; the address is fixed
// here, not taken from settings. Open-Meteo's data is CC BY 4.0, so the
// card credits it with a link.

/// How temperatures and wind are shown, from the Mac's region.
public enum WeatherUnits: String, Sendable, Equatable {
    /// °C and km/h.
    case metric
    /// °F and mph.
    case us
    /// °C and mph.
    case uk

    public static func of(_ locale: Locale) -> WeatherUnits {
        switch locale.measurementSystem {
        case .us: return .us
        case .uk: return .uk
        default: return .metric
        }
    }

    public func temperature(_ celsius: Double) -> String {
        self == .us ? "\(Int((celsius * 9 / 5 + 32).rounded()))°F" : "\(Int(celsius.rounded()))°C"
    }

    public func wind(_ kmh: Double) -> String {
        self == .metric ? "\(Int(kmh.rounded())) km/h" : "\(Int((kmh / 1.609344).rounded())) mph"
    }
}

/// One hour of forecast, as Open-Meteo gives it in metric units.
public struct WeatherHour: Sendable, Equatable {
    public var time: Date
    /// Percent of the sky covered: all, and low, mid and high clouds.
    public var cloud: Int
    public var cloudLow: Int
    public var cloudMid: Int
    public var cloudHigh: Int
    /// Chance of rain or snow, in percent. Nil when the model gives none.
    public var rain: Int?
    /// Wind at 10 m, in km/h.
    public var wind: Double
    public var temperature: Double

    public init(time: Date, cloud: Int, cloudLow: Int, cloudMid: Int, cloudHigh: Int, rain: Int?, wind: Double, temperature: Double) {
        self.time = time
        self.cloud = cloud
        self.cloudLow = cloudLow
        self.cloudMid = cloudMid
        self.cloudHigh = cloudHigh
        self.rain = rain
        self.wind = wind
        self.temperature = temperature
    }
}

public enum WeatherMark: String, Sendable, Equatable {
    case good, fair, poor
}

/// Plain rules for each kind of photo. Astro wants a clear sky; Macro a
/// still day; Landscape and B&W can use clouds but not low cloud and rain;
/// the rest mostly mind rain and strong wind.
public enum WeatherRating {
    public static func mark(_ h: WeatherHour, scene: ShootingPlan.Scene) -> WeatherMark {
        let rain = h.rain ?? 0
        var mark: WeatherMark
        switch scene {
        case .astro:
            mark = h.cloud <= 20 && rain <= 10 ? .good : (h.cloud <= 50 && rain <= 30 ? .fair : .poor)
            if h.wind > 40 { mark = mark == .good ? .fair : .poor }
        case .macro:
            mark = h.wind <= 10 && rain <= 20 ? .good : (h.wind <= 20 && rain <= 40 ? .fair : .poor)
        case .landscape, .blackAndWhite:
            mark = rain <= 20 && h.cloudLow <= 75 ? .good : (rain <= 50 ? .fair : .poor)
            if h.wind > 50 { mark = .poor }
        case .studio:
            mark = rain <= 50 ? .good : .fair
        case .ownWords, .portrait, .sports, .street, .wildlife:
            mark = rain <= 20 ? .good : (rain <= 50 ? .fair : .poor)
            if h.wind > 50 { mark = .poor }
        }
        return mark
    }
}

/// Fetches a web address: URLSession in the app, saved replies in tests.
public protocol WebFetching: Sendable {
    func get(_ url: URL, timeout: TimeInterval) async throws -> Data
}

public struct URLSessionFetcher: WebFetching {
    public init() {}

    public func get(_ url: URL, timeout: TimeInterval) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("PentaxAI", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw WeatherProblem.server(http.statusCode)
        }
        return data
    }
}

public enum WeatherProblem: Error, Equatable, Sendable, CustomStringConvertible {
    case server(Int)
    case unreadable
    case unreachable(String)

    public var description: String {
        switch self {
        case .server(let code): return "Open-Meteo answered with an error (HTTP \(code))."
        case .unreadable: return "Open-Meteo's reply couldn't be read."
        case .unreachable(let why): return "Open-Meteo couldn't be reached (\(why))."
        }
    }
}

public enum WeatherClient {
    public static let address = "https://api.open-meteo.com/v1/forecast"
    public static let creditText = "Weather data by Open-Meteo.com"
    public static let creditURL = URL(string: "https://open-meteo.com/")!
    /// Open-Meteo forecasts today and the next 15 days.
    public static let daysAhead = 15

    static let variables = ["temperature_2m", "precipitation_probability", "cloud_cover", "cloud_cover_low",
                            "cloud_cover_mid", "cloud_cover_high", "wind_speed_10m"]

    /// Why there's no forecast for the day, or nil when there can be one.
    public static func outOfRange(day: ShootDay, today: ShootDay) -> String? {
        let ahead = day.days(since: today)
        if ahead < 0 { return "The forecast covers today and the next \(daysAhead) days, and this date has passed." }
        if ahead > daysAhead { return "The forecast reaches \(daysAhead) days ahead, so this date has no weather yet." }
        return nil
    }

    /// The request for `first` to `last` (both days), in the place's own time.
    public static func url(place: ShootPlace, first: ShootDay, last: ShootDay) -> URL {
        var parts = URLComponents(string: address)!
        parts.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", place.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", place.longitude)),
            URLQueryItem(name: "hourly", value: variables.joined(separator: ",")),
            URLQueryItem(name: "timezone", value: place.timeZoneGuessed ? "auto" : place.timeZoneID),
            URLQueryItem(name: "start_date", value: first.isoText),
            URLQueryItem(name: "end_date", value: last.isoText),
        ]
        return parts.url!
    }

    private struct Reply: Decodable {
        struct Hourly: Decodable {
            var time: [String]
            var temperature_2m: [Double?]?
            var precipitation_probability: [Double?]?
            var cloud_cover: [Double?]?
            var cloud_cover_low: [Double?]?
            var cloud_cover_mid: [Double?]?
            var cloud_cover_high: [Double?]?
            var wind_speed_10m: [Double?]?
        }
        var utc_offset_seconds: Int?
        var hourly: Hourly
    }

    /// Reads Open-Meteo's reply. Its times are local wall-clock times
    /// ("2026-12-24T19:00"), read in `timeZone`, or in the reply's own UTC
    /// offset when the place's time zone was only guessed (Open-Meteo then
    /// works it out from the coordinates).
    public static func decode(_ data: Data, timeZone: TimeZone, useReplyOffset: Bool = false) throws -> [WeatherHour] {
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw WeatherProblem.unreadable }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm"
        formatter.timeZone = timeZone
        if useReplyOffset, let offset = reply.utc_offset_seconds, let zone = TimeZone(secondsFromGMT: offset) {
            formatter.timeZone = zone
        }
        let h = reply.hourly
        func value(_ list: [Double?]?, _ i: Int) -> Double? {
            guard let list, i < list.count else { return nil }
            return list[i]
        }
        var out: [WeatherHour] = []
        for (i, text) in h.time.enumerated() {
            guard let time = formatter.date(from: text) else { continue }
            guard let cloud = value(h.cloud_cover, i), let wind = value(h.wind_speed_10m, i),
                  let temperature = value(h.temperature_2m, i) else { continue }
            out.append(WeatherHour(time: time, cloud: Int(cloud.rounded()),
                                   cloudLow: Int((value(h.cloud_cover_low, i) ?? 0).rounded()),
                                   cloudMid: Int((value(h.cloud_cover_mid, i) ?? 0).rounded()),
                                   cloudHigh: Int((value(h.cloud_cover_high, i) ?? 0).rounded()),
                                   rain: value(h.precipitation_probability, i).map { Int($0.rounded()) },
                                   wind: wind, temperature: temperature))
        }
        if out.isEmpty { throw WeatherProblem.unreadable }
        return out
    }

    /// The forecast for the plan's day and the morning after (a night runs
    /// past midnight).
    public static func fetch(place: ShootPlace, day: ShootDay, fetcher: WebFetching,
                             timeout: TimeInterval = 20) async throws -> [WeatherHour] {
        let address = url(place: place, first: day, last: day.adding(days: 1))
        let data: Data
        do {
            data = try await fetcher.get(address, timeout: timeout)
        } catch let problem as WeatherProblem {
            throw problem
        } catch {
            throw WeatherProblem.unreachable(error.localizedDescription)
        }
        return try decode(data, timeZone: place.timeZone, useReplyOffset: place.timeZoneGuessed)
    }

    /// The hours worth showing: the night for Astro (sunset to sunrise, or
    /// full darkness's edges), daylight with an hour either side otherwise,
    /// and the whole day when the sun doesn't rise or set.
    public static func hoursToShow(_ hours: [WeatherHour], scene: ShootingPlan.Scene, day: ShootDay,
                                   timeZone: TimeZone, light: DayLight, nextLight: DayLight?) -> [WeatherHour] {
        let dayStart = day.start(in: timeZone)
        let dayEnd = day.adding(days: 1).start(in: timeZone)
        var from = dayStart, to = dayEnd
        if scene == .astro {
            from = (light.sunset?.time ?? day.start(in: timeZone, hours: 18)).addingTimeInterval(-3600)
            to = (nextLight?.sunrise?.time ?? day.adding(days: 1).start(in: timeZone, hours: 6)).addingTimeInterval(3600)
        } else if let rise = light.sunrise?.time, let set = light.sunset?.time {
            from = rise.addingTimeInterval(-3600)
            to = set.addingTimeInterval(3600)
        }
        return hours.filter { $0.time >= from && $0.time <= to }
    }
}
