import Coach
import CoreLocation
import Foundation
import MapKit

/// Shoot Plan's place lookup on Apple's map search: a typed name to
/// coordinates and the place's time zone (MKLocalSearch), and the time zone
/// for typed coordinates (CLGeocoder). Only the typed text, or the typed
/// coordinates, go to Apple, and only when Plan the Shoot is pressed.
struct MapPlaceSearch: PlaceSearching {
    /// One match, read on the main actor where MapKit runs.
    private struct Match: Sendable {
        var name: String
        var latitude: Double
        var longitude: Double
        var timeZoneID: String?
    }

    func search(_ text: String) async throws -> [ShootPlace] {
        let matches: [Match]
        do {
            matches = try await Task { @MainActor () async throws -> [Match] in
                let request = MKLocalSearch.Request()
                request.naturalLanguageQuery = text
                request.resultTypes = [.address, .pointOfInterest]
                let response = try await MKLocalSearch(request: request).start()
                return response.mapItems.prefix(6).compactMap { item -> Match? in
                    let coordinate = item.placemark.coordinate
                    guard CLLocationCoordinate2DIsValid(coordinate) else { return nil }
                    return Match(name: Self.name(item, typed: text), latitude: coordinate.latitude,
                                 longitude: coordinate.longitude, timeZoneID: item.timeZone?.identifier)
                }
            }.value
        } catch let error as MKError where error.code == .placemarkNotFound {
            return []
        } catch {
            throw PlaceProblem.unreachable(error.localizedDescription)
        }
        var out: [ShootPlace] = []
        for match in matches {
            var zone = match.timeZoneID
            if zone == nil { zone = await timeZone(latitude: match.latitude, longitude: match.longitude)?.identifier }
            out.append(ShootPlace(name: match.name, latitude: match.latitude, longitude: match.longitude,
                                  timeZoneID: zone ?? PlaceInput.guessedTimeZone(longitude: match.longitude).identifier,
                                  timeZoneGuessed: zone == nil))
        }
        return out
    }

    func timeZone(latitude: Double, longitude: Double) async -> TimeZone? {
        let location = CLLocation(latitude: latitude, longitude: longitude)
        return try? await CLGeocoder().reverseGeocodeLocation(location).first?.timeZone
    }

    /// "Point Reyes Lighthouse, Inverness, CA": the place's name with its
    /// town and state when they add something.
    @MainActor
    static func name(_ item: MKMapItem, typed: String) -> String {
        let placemark = item.placemark
        var parts: [String] = []
        if let name = item.name, !name.isEmpty { parts.append(name) }
        for extra in [placemark.locality, placemark.administrativeArea, placemark.country] {
            guard let extra, !extra.isEmpty, !parts.contains(where: { $0.localizedCaseInsensitiveContains(extra) }) else { continue }
            parts.append(extra)
            if parts.count == 3 { break }
        }
        return parts.isEmpty ? typed : parts.joined(separator: ", ")
    }
}
