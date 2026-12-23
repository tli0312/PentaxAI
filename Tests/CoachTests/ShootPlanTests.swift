import AIClient
import Coach
import Foundation
import ManualIndex

// Shoot Plan's tests. The almanac times are from PyEphem (the XEphem
// library, which agrees with the US Naval Observatory's tables to within a
// minute), with the sun's centre 50′ below the horizon at sunrise and
// sunset, and the moon's upper edge with refraction at moonrise and moonset.

private let losAngeles = TimeZone(identifier: "America/Los_Angeles")!
private let berkeley = ShootPlace(name: "Berkeley, CA", latitude: 37.87, longitude: -122.26, timeZoneID: "America/Los_Angeles")
private let enUS = Locale(identifier: "en_US")

/// A moment given as wall-clock time in a time zone.
private func at(_ text: String, _ zone: TimeZone) -> Date {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = zone
    f.dateFormat = "yyyy-MM-dd HH:mm:ss"
    return f.date(from: text)!
}

private func near(_ date: Date?, _ text: String, _ zone: TimeZone, within seconds: TimeInterval,
                  file: StaticString = #filePath, line: UInt = #line) {
    guard let date else {
        XCTFail("no time where \(text) was expected", file: file, line: line)
        return
    }
    let gap = abs(date.timeIntervalSince(at(text, zone)))
    XCTAssertTrue(gap <= seconds, "\(date) is \(Int(gap)) s from \(text)", file: file, line: line)
}

final class SkyCalcTests: XCTestCase {
    func testSunriseSunsetAndGoldenHoursMatchTheAlmanac() {
        let cases: [(Double, Double, String, ShootDay, String, String)] = [
            (37.87, -122.26, "America/Los_Angeles", ShootDay(year: 2026, month: 12, day: 24), "2026-12-24 07:22:29", "2026-12-24 16:55:03"),
            (39.74, -104.99, "America/Denver", ShootDay(year: 2027, month: 1, day: 8), "2027-01-08 07:21:03", "2027-01-08 16:52:31"),
            (-33.8688, 151.2093, "Australia/Sydney", ShootDay(year: 2026, month: 3, day: 15), "2026-03-15 06:54:04", "2026-03-15 19:13:41"),
            (51.5074, -0.1278, "Europe/London", ShootDay(year: 2026, month: 6, day: 21), "2026-06-21 04:43:05", "2026-06-21 21:21:33"),
        ]
        for (lat, lon, zoneID, day, rise, set) in cases {
            let zone = TimeZone(identifier: zoneID)!
            let light = SkyCalc.dayLight(day: day, latitude: lat, longitude: lon, timeZone: zone)
            near(light.sunrise?.time, rise, zone, within: 60)
            near(light.sunset?.time, set, zone, within: 60)
            XCTAssertNil(light.allDay)
        }

        let light = SkyCalc.dayLight(day: ShootDay(year: 2026, month: 12, day: 24), latitude: 37.87, longitude: -122.26,
                                     timeZone: losAngeles)
        near(light.morningBlue?.start, "2026-12-24 06:53:01", losAngeles, within: 60)
        near(light.morningGolden?.start, "2026-12-24 07:04:17", losAngeles, within: 60)
        near(light.morningGolden?.end, "2026-12-24 08:03:40", losAngeles, within: 60)
        near(light.eveningGolden?.start, "2026-12-24 16:13:53", losAngeles, within: 60)
        near(light.eveningGolden?.end, "2026-12-24 17:13:15", losAngeles, within: 60)
        near(light.eveningBlue?.end, "2026-12-24 17:24:31", losAngeles, within: 60)
        XCTAssertNil(light.lowSunGolden)
        // The winter sun rises in the east-southeast (azimuth 119.5°).
        XCTAssertTrue(abs((light.sunrise?.azimuth ?? 0) - 119.5) < 1)
        XCTAssertEqual(light.sunrise?.direction, "ESE")
    }

    func testTheNightSkyMatchesTheAlmanac() {
        // Christmas Eve: the moon nearly full and up through the whole night.
        let winter = SkyCalc.nightSky(day: ShootDay(year: 2026, month: 12, day: 24), latitude: 37.87, longitude: -122.26,
                                      timeZone: losAngeles)
        near(winter.fullDarkness?.start, "2026-12-24 18:29:32", losAngeles, within: 60)
        near(winter.fullDarkness?.end, "2026-12-25 05:48:26", losAngeles, within: 90)
        near(winter.moonrise, "2026-12-24 17:48:31", losAngeles, within: 180)
        near(winter.moonset, "2026-12-25 09:07:16", losAngeles, within: 180)
        XCTAssertTrue(abs(winter.phase.illuminated - 0.975) < 0.01, "\(winter.phase.illuminated)")
        XCTAssertTrue(winter.moonlessDark.isEmpty)
        XCTAssertNil(winter.moonAllNight)

        // Mid-July: a thin moon sets before dark and the core is up after dusk.
        let summer = SkyCalc.nightSky(day: ShootDay(year: 2026, month: 7, day: 15), latitude: 37.87, longitude: -122.26,
                                      timeZone: losAngeles)
        near(summer.fullDarkness?.start, "2026-07-15 22:20:46", losAngeles, within: 60)
        near(summer.fullDarkness?.end, "2026-07-16 04:09:44", losAngeles, within: 60)
        near(summer.moonset, "2026-07-15 21:49:56", losAngeles, within: 180)
        near(summer.moonrise, "2026-07-16 08:37:46", losAngeles, within: 180)
        XCTAssertTrue(abs(summer.phase.illuminated - 0.051) < 0.01, "\(summer.phase.illuminated)")
        XCTAssertEqual(summer.moonlessDark.count, 1)
        near(summer.moonlessDark.first?.start, "2026-07-15 22:20:46", losAngeles, within: 60)
        XCTAssertEqual(summer.coreInDarkness.count, 1)
        near(summer.coreInDarkness.first?.start, "2026-07-15 22:20:46", losAngeles, within: 60)
        near(summer.coreInDarkness.first?.end, "2026-07-16 02:27:10", losAngeles, within: 240)
        near(summer.coreHighest?.time, "2026-07-15 23:19:59", losAngeles, within: 600)
        XCTAssertTrue(abs((summer.coreHighestAltitude ?? 0) - 23.1) < 0.6, "\(summer.coreHighestAltitude ?? 0)")
        XCTAssertEqual(summer.coreHighest?.direction, "S")
    }

    func testPolarNightAndMidnightSun() {
        let oslo = TimeZone(identifier: "Europe/Oslo")!
        let winter = SkyCalc.dayLight(day: ShootDay(year: 2026, month: 12, day: 21), latitude: 69.65, longitude: 18.96, timeZone: oslo)
        XCTAssertEqual(winter.allDay, .sunDown)
        XCTAssertNil(winter.sunrise)
        XCTAssertNil(winter.sunset)
        // The sun climbs to about 3° below the horizon: golden light at midday.
        XCTAssertTrue(winter.lowSunGolden != nil)

        let summer = SkyCalc.dayLight(day: ShootDay(year: 2026, month: 6, day: 21), latitude: 69.65, longitude: 18.96, timeZone: oslo)
        XCTAssertEqual(summer.allDay, .sunUp)
        XCTAssertNil(summer.sunrise)
        let night = SkyCalc.nightSky(day: ShootDay(year: 2026, month: 6, day: 21), latitude: 69.65, longitude: 18.96, timeZone: oslo)
        XCTAssertNil(night.fullDarkness)
        XCTAssertTrue(night.coreInDarkness.isEmpty)

        let facts = ShootPlanFacts(place: ShootPlace(name: "Tromsø", latitude: 69.65, longitude: 18.96, timeZoneID: "Europe/Oslo"),
                                   day: ShootDay(year: 2026, month: 6, day: 21), plan: ShootingPlan(scene: .astro),
                                   format: .fullFrame, body: nil, light: summer, nextLight: summer, night: night)
        let clock = ShootClock(timeZone: oslo, locale: enUS)
        XCTAssertTrue(ShootPlanText.lightLines(facts, clock: clock).contains("The sun stays up all day and night."))
        XCTAssertTrue(ShootPlanText.nightLines(facts, clock: clock).first?.hasPrefix("It doesn't get fully dark") == true)
    }

    func testCompassDaysAndClock() {
        XCTAssertEqual(SkyCalc.compass(0), "N")
        XCTAssertEqual(SkyCalc.compass(359), "N")
        XCTAssertEqual(SkyCalc.compass(120), "ESE")
        XCTAssertEqual(SkyCalc.compass(270), "W")
        XCTAssertEqual(SkyCalc.compass(-90), "W")

        let eve = ShootDay(year: 2026, month: 12, day: 31)
        XCTAssertEqual(eve.adding(days: 1), ShootDay(year: 2027, month: 1, day: 1))
        XCTAssertEqual(eve.adding(days: 1).isoText, "2027-01-01")
        XCTAssertEqual(ShootDay(year: 2027, month: 1, day: 8).days(since: eve), 8)
        XCTAssertEqual(ShootDay(at("2026-12-24 23:30:00", losAngeles), in: losAngeles), ShootDay(year: 2026, month: 12, day: 24))
        // The day the clocks change still starts at midnight.
        XCTAssertEqual(ShootDay(year: 2026, month: 3, day: 8).start(in: losAngeles), at("2026-03-08 00:00:00", losAngeles))

        let clock = ShootClock(timeZone: losAngeles, locale: enUS)
        XCTAssertEqual(clock.time(at("2026-12-24 07:22:29", losAngeles)), "7:22 AM")
        XCTAssertEqual(clock.hour(at("2026-12-24 19:00:00", losAngeles)), "7 PM")
        XCTAssertEqual(clock.dayText(ShootDay(year: 2026, month: 12, day: 24)), "Thursday, December 24, 2026")
        XCTAssertEqual(ShootClock(timeZone: losAngeles, locale: Locale(identifier: "en_GB")).time(at("2026-12-24 19:05:00", losAngeles)), "19:05")
    }
}

/// Answers place searches from a list, or with an error.
private struct FakeSearcher: PlaceSearching {
    var results: [ShootPlace] = []
    var failure: PlaceProblem?
    var zone: TimeZone?

    func search(_ text: String) async throws -> [ShootPlace] {
        if let failure { throw failure }
        return results
    }

    func timeZone(latitude: Double, longitude: Double) async -> TimeZone? { zone }
}

final class ShootPlaceTests: XCTestCase {
    func testCoordinatesAreRead() {
        let a = PlaceInput.coordinates(in: "37.87, -122.26")
        XCTAssertEqual(a?.latitude, 37.87)
        XCTAssertEqual(a?.longitude, -122.26)
        XCTAssertEqual(PlaceInput.coordinates(in: " 37.87 -122.26 ")?.longitude, -122.26)
        let south = PlaceInput.coordinates(in: "33.86°S 151.21°E")
        XCTAssertEqual(south?.latitude, -33.86)
        XCTAssertEqual(south?.longitude, 151.21)
        XCTAssertEqual(PlaceInput.coordinates(in: "37.87 N, 122.26 W")?.longitude, -122.26)
        XCTAssertNil(PlaceInput.coordinates(in: "Point Reyes Lighthouse"))
        XCTAssertNil(PlaceInput.coordinates(in: "Route 66"))
        XCTAssertNil(PlaceInput.coordinates(in: "95, 10"), "latitude past 90")
        XCTAssertEqual(PlaceInput.guessedTimeZone(longitude: -122.26).secondsFromGMT(), -8 * 3600)
        XCTAssertEqual(PlaceInput.guessedTimeZone(longitude: 151.2).secondsFromGMT(), 10 * 3600)
    }

    func testRecentPlacesKeepTwentyNewestFirst() throws {
        var recent = RecentPlaces()
        for i in 0..<25 {
            recent.add(ShootPlace(name: "Place \(i)", latitude: Double(i), longitude: 0, timeZoneID: "UTC"))
        }
        XCTAssertEqual(recent.places.count, 20)
        XCTAssertEqual(recent.places.first?.name, "Place 24")
        XCTAssertEqual(recent.places.last?.name, "Place 5")
        // The same place again moves to the top instead of adding a copy.
        recent.add(ShootPlace(name: "place 10", latitude: 10, longitude: 0, timeZoneID: "UTC"))
        XCTAssertEqual(recent.places.count, 20)
        XCTAssertEqual(recent.places.first?.name, "place 10")
        XCTAssertEqual(recent.match("  PLACE 10 ")?.latitude, 10)
        XCTAssertNil(recent.match("Place 1"))
        recent.remove(recent.places[0])
        XCTAssertEqual(recent.places.count, 19)

        let defaults = try XCTUnwrap(UserDefaults(suiteName: "PentaxAITests.recentPlaces"))
        defaults.removePersistentDomain(forName: "PentaxAITests.recentPlaces")
        recent.save(to: defaults)
        XCTAssertEqual(RecentPlaces.load(from: defaults), recent)
        defaults.removePersistentDomain(forName: "PentaxAITests.recentPlaces")
        XCTAssertEqual(RecentPlaces.load(from: defaults).places.count, 0)
    }

    func testLookupOrder() async {
        let lighthouse = ShootPlace(name: "Point Reyes Lighthouse, Inverness, CA", latitude: 37.9955, longitude: -123.0231,
                                    timeZoneID: "America/Los_Angeles")
        let other = ShootPlace(name: "Point Reyes Station, CA", latitude: 38.0691, longitude: -122.8069,
                               timeZoneID: "America/Los_Angeles")
        var recent = RecentPlaces()
        recent.add(berkeley)
        let down = FakeSearcher(failure: .unreachable("offline"))

        if case .failure(let p) = await PlaceLookup.find("  ", recent: recent, searcher: down) {
            XCTAssertEqual(p, .empty)
        } else { XCTFail("an empty box should fail") }

        // A recent place needs no search, so it works offline.
        if case .success(let f) = await PlaceLookup.find("berkeley, ca", recent: recent, searcher: down) {
            XCTAssertTrue(f.fromRecent)
            XCTAssertEqual(f.place, berkeley)
        } else { XCTFail("a recent place should be found offline") }

        if case .success(let f) = await PlaceLookup.find("point reyes", recent: recent,
                                                          searcher: FakeSearcher(results: [lighthouse, other])) {
            XCTAssertEqual(f.place, lighthouse)
            XCTAssertEqual(f.others, [other])
            XCTAssertFalse(f.fromRecent)
        } else { XCTFail("the search's first match should be used") }

        if case .failure(let p) = await PlaceLookup.find("nowhere at all", recent: recent, searcher: FakeSearcher()) {
            XCTAssertEqual(p, .notFound("nowhere at all"))
        } else { XCTFail("no match should fail") }

        if case .failure(let p) = await PlaceLookup.find("somewhere new", recent: recent, searcher: down) {
            XCTAssertEqual(p, .unreachable("offline"))
            XCTAssertTrue(p.description.contains("coordinates"))
        } else { XCTFail("a new place offline should fail") }

        // Coordinates: the searcher's time zone when it answers, a guess when it doesn't.
        if case .success(let f) = await PlaceLookup.find("37.87, -122.26", recent: RecentPlaces(),
                                                          searcher: FakeSearcher(zone: losAngeles)) {
            XCTAssertEqual(f.place.timeZoneID, "America/Los_Angeles")
            XCTAssertFalse(f.place.timeZoneGuessed)
            XCTAssertEqual(f.place.name, "37.8700, -122.2600")
        } else { XCTFail("coordinates should always work") }
        if case .success(let f) = await PlaceLookup.find("37.87, -122.26", recent: RecentPlaces(), searcher: down) {
            XCTAssertTrue(f.place.timeZoneGuessed)
            XCTAssertEqual(f.place.timeZone.secondsFromGMT(), -8 * 3600)
        } else { XCTFail("coordinates should work offline") }
    }
}

/// Answers web requests with saved replies.
private struct FakeFetcher: WebFetching {
    var reply: Data?

    func get(_ url: URL, timeout: TimeInterval) async throws -> Data {
        guard let reply else { throw URLError(.notConnectedToInternet) }
        return reply
    }
}

private let savedForecast = Data("""
    {"latitude": 37.87, "longitude": -122.26, "utc_offset_seconds": -28800, "timezone": "America/Los_Angeles",
     "hourly": {"time": ["2026-12-24T18:00", "2026-12-24T19:00", "2026-12-24T20:00"],
                "temperature_2m": [10.0, 9.0, 8.4],
                "precipitation_probability": [5, null, 60],
                "cloud_cover": [10, 45, 90],
                "cloud_cover_low": [0, 30, 80],
                "cloud_cover_mid": [5, 10, 40],
                "cloud_cover_high": [10, 20, 0],
                "wind_speed_10m": [8.0, 16.1, 30.0]}}
    """.utf8)

final class ShootWeatherTests: XCTestCase {
    func testTheRequestAndTheSavedReply() async throws {
        let url = WeatherClient.url(place: berkeley, first: ShootDay(year: 2026, month: 12, day: 24),
                                    last: ShootDay(year: 2026, month: 12, day: 25)).absoluteString
        XCTAssertTrue(url.hasPrefix("https://api.open-meteo.com/v1/forecast?"))
        XCTAssertTrue(url.contains("latitude=37.8700"))
        XCTAssertTrue(url.contains("longitude=-122.2600"))
        XCTAssertTrue(url.contains("timezone=America/Los_Angeles"))
        XCTAssertTrue(url.contains("start_date=2026-12-24"))
        XCTAssertTrue(url.contains("end_date=2026-12-25"))
        XCTAssertTrue(url.contains("cloud_cover_low"))
        XCTAssertFalse(url.contains("Berkeley"), "the place name stays on the Mac")

        let hours = try WeatherClient.decode(savedForecast, timeZone: losAngeles)
        XCTAssertEqual(hours.count, 3)
        XCTAssertEqual(hours[0].time, at("2026-12-24 18:00:00", losAngeles))
        XCTAssertEqual(hours[0].cloud, 10)
        XCTAssertEqual(hours[1].rain, nil)
        XCTAssertEqual(hours[2].rain, 60)
        XCTAssertEqual(hours[2].cloudLow, 80)

        let fetched = try await WeatherClient.fetch(place: berkeley, day: ShootDay(year: 2026, month: 12, day: 24),
                                                    fetcher: FakeFetcher(reply: savedForecast))
        XCTAssertEqual(fetched, hours)
        do {
            _ = try await WeatherClient.fetch(place: berkeley, day: ShootDay(year: 2026, month: 12, day: 24), fetcher: FakeFetcher())
            XCTFail("offline should throw")
        } catch let problem as WeatherProblem {
            if case .unreachable = problem {} else { XCTFail("expected unreachable, got \(problem)") }
        }
        XCTAssertThrowsError(try WeatherClient.decode(Data("{}".utf8), timeZone: losAngeles))
    }

    func testRangeUnitsAndMarks() throws {
        let today = ShootDay(year: 2026, month: 12, day: 23)
        XCTAssertNil(WeatherClient.outOfRange(day: today, today: today))
        XCTAssertNil(WeatherClient.outOfRange(day: today.adding(days: 15), today: today))
        XCTAssertNotNil(WeatherClient.outOfRange(day: today.adding(days: 16), today: today))
        XCTAssertNotNil(WeatherClient.outOfRange(day: today.adding(days: -1), today: today))

        XCTAssertEqual(WeatherUnits.of(Locale(identifier: "en_US")), .us)
        XCTAssertEqual(WeatherUnits.of(Locale(identifier: "en_GB")), .uk)
        XCTAssertEqual(WeatherUnits.of(Locale(identifier: "de_DE")), .metric)
        XCTAssertEqual(WeatherUnits.us.temperature(10), "50°F")
        XCTAssertEqual(WeatherUnits.metric.temperature(8.4), "8°C")
        XCTAssertEqual(WeatherUnits.us.wind(16.1), "10 mph")
        XCTAssertEqual(WeatherUnits.metric.wind(16.1), "16 km/h")

        let hours = try WeatherClient.decode(savedForecast, timeZone: losAngeles)
        XCTAssertEqual(hours.map { WeatherRating.mark($0, scene: .astro) }, [.good, .fair, .poor])
        XCTAssertEqual(hours.map { WeatherRating.mark($0, scene: .macro) }, [.good, .fair, .poor])
        XCTAssertEqual(hours.map { WeatherRating.mark($0, scene: .landscape) }, [.good, .good, .poor])
        var windy = hours[0]
        windy.wind = 45
        XCTAssertEqual(WeatherRating.mark(windy, scene: .astro), .fair, "strong wind shakes a tripod")

        // Astro shows the night; other photos the daylight with an hour either side.
        let light = SkyCalc.dayLight(day: ShootDay(year: 2026, month: 12, day: 24), latitude: 37.87, longitude: -122.26, timeZone: losAngeles)
        let next = SkyCalc.dayLight(day: ShootDay(year: 2026, month: 12, day: 25), latitude: 37.87, longitude: -122.26, timeZone: losAngeles)
        XCTAssertEqual(WeatherClient.hoursToShow(hours, scene: .astro, day: ShootDay(year: 2026, month: 12, day: 24),
                                                 timeZone: losAngeles, light: light, nextLight: next).count, 3)
        XCTAssertEqual(WeatherClient.hoursToShow(hours, scene: .landscape, day: ShootDay(year: 2026, month: 12, day: 24),
                                                 timeZone: losAngeles, light: light, nextLight: next).count, 0)
    }
}

/// A small bag: a 15-30mm zoom, a 50mm prime, a DA 35mm and a 300mm with
/// a 1.4x teleconverter.
private func starBag() -> LensBag {
    var bag = LensBag()
    bag.addOwn(name: "Wide zoom 15-30mm F2.8", details: LensDetails(focalMin: 15, focalMax: 30, apertureWide: 2.8, format: .fullFrame))
    bag.addOwn(name: "Prime 50mm F1.4", details: LensDetails(focalMin: 50, apertureWide: 1.4, format: .fullFrame))
    bag.addOwn(name: "DA 35mm F2.4", details: LensDetails(focalMin: 35, apertureWide: 2.4, format: .apsc))
    let tele = bag.addOwn(name: "Tele 300mm F4", details: LensDetails(focalMin: 300, apertureWide: 4, format: .fullFrame))
    let tc = bag.addTeleconverter()
    bag.setFits(tc.id, lens: tele.id, true)
    return bag
}

final class StarLimitTests: XCTestCase {
    func testRulesAndBodies() {
        XCTAssertEqual(StarLimits.secondsText(StarLimits.npf(focal: 15, aperture: 2.8, pixelSize: 4.9)), "16 s")
        XCTAssertEqual(StarLimits.secondsText(StarLimits.fiveHundred(focal: 15, crop: 1)), "33 s")
        XCTAssertEqual(StarLimits.secondsText(StarLimits.fiveHundred(focal: 300, crop: 1.5)), "1.1 s")
        XCTAssertEqual(StarLimits.pixelSize(body: "K-1"), 4.9)
        XCTAssertEqual(StarLimits.pixelSize(body: "PENTAX K-1 Mark II"), 4.9)
        XCTAssertEqual(StarLimits.pixelSize(body: "K-3 Mark III"), 3.8)
        XCTAssertEqual(StarLimits.pixelSize(body: "KP"), 3.9)
        XCTAssertNil(StarLimits.pixelSize(body: "Q-S1"))
        XCTAssertNil(StarLimits.pixelSize(body: nil))

        XCTAssertTrue(StarLimits.astrotracerNote(body: "K-1").contains("built in"))
        XCTAssertTrue(StarLimits.astrotracerNote(body: "KP").contains("O-GPS1"))
        XCTAssertTrue(StarLimits.astrotracerNote(body: "K-3 Mark III").contains("Type 2"))
        XCTAssertTrue(StarLimits.astrotracerNote(body: nil).contains("O-GPS"))
    }

    func testEachLensInTheBag() throws {
        let options = LensOptions.make(bag: starBag(), format: .fullFrame)
        let k1 = StarLimits.limits(options: options, body: "K-1")
        XCTAssertEqual(k1.rule, .npf(pixelSize: 4.9))
        XCTAssertEqual(k1.ruleText, "NPF rule, 4.9 µm pixels")
        // One row per lens, no teleconverter rows, longest first.
        XCTAssertEqual(k1.limits.map(\.lensName), ["Wide zoom 15-30mm F2.8", "DA 35mm F2.4", "Prime 50mm F1.4", "Tele 300mm F4"])
        XCTAssertEqual(k1.limits.map(\.secondsText), ["16 s", "6 s", "3.9 s", "0.9 s"])
        XCTAssertEqual(k1.limits[0].setting, "15mm at F2.8")
        XCTAssertEqual(k1.limits[0].secondsText, "16 s")

        // No camera: the 500 rule, with the crop for an APS-C lens on full frame.
        let none = StarLimits.limits(options: options, body: nil)
        XCTAssertEqual(none.rule, .fiveHundred)
        let da = try XCTUnwrap(none.limits.first { $0.lensName == "DA 35mm F2.4" })
        XCTAssertEqual(da.secondsText, "9 s")
        let apsc = StarLimits.limits(options: LensOptions.make(bag: starBag(), format: .apsc), body: nil)
        XCTAssertEqual(apsc.limits.first?.secondsText, "22 s")
    }
}

final class ShootPlanWriterTests: XCTestCase {
    private func facts(scene: ShootingPlan.Scene = .astro, weather: WeatherOutcome = .off) -> ShootPlanFacts {
        let options = LensOptions.make(bag: starBag(), format: .fullFrame)
        var f = ShootPlanFacts.sky(place: berkeley, day: ShootDay(year: 2026, month: 7, day: 15),
                                   plan: ShootingPlan(scene: scene), format: .fullFrame, body: "K-1",
                                   options: options, units: .us)
        f.setWeather(weather)
        f.lens = LensRules.pick(plan: f.plan, options: options, format: .fullFrame, body: "K-1", why: "test")
        return f
    }

    private let clock = ShootClock(timeZone: losAngeles, locale: enUS)

    private func reply(_ sentences: [String]) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: ["sentences": sentences]), as: UTF8.self)
    }

    func testTheFactsHoldEveryCard() {
        let text = ShootPlanText.facts(facts(), clock: clock)
        XCTAssertTrue(text.contains("Place: Berkeley, CA\n"))
        XCTAssertTrue(text.contains("Date: Wednesday, July 15, 2026\n"))
        XCTAssertTrue(text.contains("Camera: K-1 (full frame)"))
        XCTAssertTrue(text.contains("- Sunset: "))
        XCTAssertTrue(text.contains("- Full darkness: 10:2"))
        XCTAssertTrue(text.contains("- Milky Way core above 10°: 10:2"))
        XCTAssertTrue(text.contains("toward the S"))
        XCTAssertTrue(text.contains("Lens pick: Prime 50mm F1.4 (50mm, F1.4), start at f/1.4"))
        XCTAssertTrue(text.contains("Wide zoom 15-30mm F2.8, 15mm at F2.8: 16 s before stars trail (NPF rule, 4.9 µm pixels)"))
        XCTAssertTrue(text.contains("- Not looked up."))
        XCTAssertFalse(text.contains("37.87"), "coordinates aren't needed in the prompt")

        let weather = facts(weather: .hours(try! WeatherClient.decode(savedForecast, timeZone: losAngeles)))
        XCTAssertTrue(ShootPlanText.facts(weather, clock: clock).contains("Weather:\n- No forecast hours for these times."),
                      "the saved hours are on Christmas Eve, not this July night")
        XCTAssertTrue(ShootPlanText.facts(facts(weather: .unavailable("Open-Meteo couldn't be reached (offline).")), clock: clock)
            .contains("- Not available: Open-Meteo couldn't be reached (offline)."))
    }

    func testNumbersAreCheckedAsWritten() {
        let allowed = ShootPlanWriter.allowed(in: "Sunset: 8:24 PM\nFull darkness: 10:20 PM to 4:09 AM\n16 s at F2.8, 23° up")
        XCTAssertTrue(ShootPlanWriter.unexpected(in: "Arrive by 8:24 and shoot at f/2.8 for 16 s.", allowed: allowed).isEmpty)
        XCTAssertTrue(ShootPlanWriter.unexpected(in: "Darkness starts at 22:20? No, at 10:20.", allowed: allowed) == ["22:20"])
        XCTAssertEqual(ShootPlanWriter.unexpected(in: "Get there 30 minutes early, by 7:54.", allowed: allowed), ["30", "7:54"])
        XCTAssertTrue(ShootPlanWriter.unexpected(in: "Start at 08:24.", allowed: allowed).isEmpty, "a leading zero is the same time")
        XCTAssertTrue(ShootPlanWriter.unexpected(in: "About 3 s at F3.", allowed: ShootPlanWriter.allowed(in: "2.8 and 3.4")).isEmpty,
                      "whole numbers rounded from the facts pass")
    }

    func testAGoodPlanIsUsed() async throws {
        let f = facts()
        let text = ShootPlanText.facts(f, clock: clock)
        let darkness = try XCTUnwrap(text.components(separatedBy: "\n").first { $0.hasPrefix("- Full darkness: ") })
        let start = String(darkness.dropFirst("- Full darkness: ".count).prefix { $0 != " " })
        let chat = ScriptedChat([.success(reply(["Full darkness starts at \(start) PM.", "Point south and keep exposures to 16 s."]))])
        let words = await ShootPlanWriter.write(facts: f, clock: clock, model: "quick", client: chat, timeout: 5)
        XCTAssertEqual(words.source, .ai(model: "quick"))
        XCTAssertEqual(words.sentences.count, 2)
        XCTAssertNil(words.leftOut)
        let sent = await chat.requests
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent.first?.jsonSchema?.name, "shoot_plan")
        XCTAssertTrue(sent.first?.messages.last?.text.contains("Milky Way core") == true)
    }

    func testOneMadeUpSentenceIsDroppedTwoGetAnotherTry() async {
        let f = facts()
        let one = ScriptedChat([.success(reply(["Point south.", "Arrive 45 minutes early.", "Keep exposures to 16 s."]))])
        let words = await ShootPlanWriter.write(facts: f, clock: clock, model: "quick", client: one, timeout: 5)
        XCTAssertEqual(words.sentences, ["Point south.", "Keep exposures to 16 s."])
        XCTAssertTrue(words.leftOut?.contains("45") == true)
        let oneSent = await one.requests
        XCTAssertEqual(oneSent.count, 1)

        let two = ScriptedChat([.success(reply(["Arrive 45 minutes early.", "Leave by 1:11.", "Point south."])),
                                .success(reply(["Point south.", "Keep exposures to 16 s."]))])
        let again = await ShootPlanWriter.write(facts: f, clock: clock, model: "quick", client: two, timeout: 5)
        XCTAssertEqual(again.sentences, ["Point south.", "Keep exposures to 16 s."])
        XCTAssertNil(again.leftOut)
        let twoSent = await two.requests
        XCTAssertEqual(twoSent.count, 2)
        XCTAssertTrue(twoSent.last?.messages.last?.text.contains("45") == true)

        let bad = ScriptedChat([.success(reply(["Arrive 45 minutes early.", "Leave by 1:11."])),
                                .success(reply(["Arrive 40 minutes early."]))])
        let template = await ShootPlanWriter.write(facts: f, clock: clock, model: "quick", client: bad, timeout: 5)
        if case .template(let why) = template.source {
            XCTAssertTrue(why.contains("didn't pass the checks"))
        } else { XCTFail("two bad replies should leave the template") }
        XCTAssertFalse(template.sentences.isEmpty)
    }

    func testWithoutAServerTheTemplateWrites() async {
        let f = facts()
        let none = await ShootPlanWriter.write(facts: f, clock: clock, model: "quick", client: nil, timeout: 5)
        if case .template(let why) = none.source { XCTAssertTrue(why.contains("No AI server")) } else { XCTFail() }
        let text = none.sentences.joined(separator: " ")
        XCTAssertTrue(text.contains("Full darkness runs from 10:2"))
        XCTAssertTrue(text.contains("Milky Way core is highest at"))
        XCTAssertTrue(text.contains("Bring the Prime 50mm F1.4 and start at f/1.4."))
        XCTAssertTrue(text.contains("With the Prime 50mm F1.4 at 50mm at F1.4, keep exposures to 3.9 s or less"), "the limit for the lens picked")
        // Every number the template writes is one the page shows.
        let allowed = ShootPlanWriter.allowed(in: ShootPlanText.facts(f, clock: clock))
        XCTAssertTrue(ShootPlanWriter.unexpected(in: text, allowed: allowed).isEmpty, text)

        let noModel = await ShootPlanWriter.write(facts: f, clock: clock, model: " ", client: ScriptedChat([]), timeout: 5)
        if case .template(let why) = noModel.source { XCTAssertTrue(why.contains("quick model")) } else { XCTFail() }
        let down = await ShootPlanWriter.write(facts: f, clock: clock, model: "quick",
                                               client: ScriptedChat([.failure(.unreachable("down"))]), timeout: 5)
        if case .template = down.source {} else { XCTFail("a server that's down should leave the template") }

        let landscape = ShootPlanTemplate.sentences(facts(scene: .landscape), clock: clock).joined(separator: " ")
        XCTAssertTrue(landscape.contains("the sun sets at 8:30 PM"))
        XCTAssertTrue(landscape.contains("toward the WNW"))
        XCTAssertTrue(landscape.contains("For the morning light"))
        XCTAssertNil(facts(scene: .landscape).starLimits, "star limits are for Astro")
    }

    func testAServerWithoutSchemaSupportIsAskedInWords() async {
        let chat = ScriptedChat([.failure(.http(status: 400, message: "response_format not supported")),
                                 .success(reply(["Point south.", "Keep exposures to 16 s."]))])
        let words = await ShootPlanWriter.write(facts: facts(), clock: clock, model: "quick", client: chat, timeout: 5)
        XCTAssertEqual(words.source, .ai(model: "quick"))
        let sent = await chat.requests
        XCTAssertEqual(sent.count, 2)
        XCTAssertNil(sent.last?.jsonSchema?.name)
        XCTAssertTrue(sent.last?.messages.last?.text.contains("\"sentences\"") == true)
    }
}
