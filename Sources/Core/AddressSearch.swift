import Foundation
import MapKit

/// One searchable spot — an address or a named place ("Masjid Al-Noor").
struct AddressMatch: Identifiable, Equatable {
    var id: String { "\(title)|\(latitude)|\(longitude)" }
    var title: String
    var subtitle: String
    var latitude: Double
    var longitude: Double
}

/// Address / point-of-interest lookup for adding a saved place by hand.
/// `CitySearch` deliberately throws street addresses away; this is the
/// opposite question ("where is my work"), so it keeps them.
protocol AddressSearching {
    func search(_ query: String) async -> [AddressMatch]
}

struct MapKitAddressSearch: AddressSearching {
    func search(_ query: String) async -> [AddressMatch] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 3 else { return [] }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = q
        request.resultTypes = [.address, .pointOfInterest]
        guard let response = try? await MKLocalSearch(request: request).start() else { return [] }
        var seen = Set<String>()
        return response.mapItems.prefix(6).compactMap { item in
            let p = item.placemark
            let title = item.name ?? p.thoroughfare ?? p.locality ?? q
            let subtitle = [p.subThoroughfare.map { "\($0) \(p.thoroughfare ?? "")" } ?? p.thoroughfare,
                            p.locality, p.administrativeArea]
                .compactMap { $0?.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && $0 != title }
                .joined(separator: ", ")
            let match = AddressMatch(title: title, subtitle: subtitle,
                                     latitude: p.coordinate.latitude,
                                     longitude: p.coordinate.longitude)
            return seen.insert(match.id).inserted ? match : nil
        }
    }
}

/// Masjids near a point, from Apple Maps (2026-11-28) — what "Which masjid?"
/// offers when you tag Masjid somewhere you have never saved. Free and on the
/// device; nothing to maintain. Nearest first, within a few km.
enum NearbyMasjids {
    struct Match: Identifiable, Equatable {
        var id: String { "\(name)|\(latitude)|\(longitude)" }
        let name: String
        let latitude: Double
        let longitude: Double
        let meters: Double
    }

    static func search(near latitude: Double, _ longitude: Double) async -> [Match] {
        let here = CLLocation(latitude: latitude, longitude: longitude)
        var found: [Match] = []
        var seen = Set<String>()
        // Apple Maps lists masjids under several words; ask for each.
        for query in ["mosque", "masjid", "islamic center"] {
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = query
            request.resultTypes = .pointOfInterest
            request.region = MKCoordinateRegion(center: here.coordinate,
                                                latitudinalMeters: 8_000, longitudinalMeters: 8_000)
            guard let response = try? await MKLocalSearch(request: request).start() else { continue }
            for item in response.mapItems {
                guard let name = item.name, !name.isEmpty else { continue }
                let c = item.placemark.coordinate
                let key = "\(name.lowercased())|\((c.latitude * 1000).rounded())|\((c.longitude * 1000).rounded())"
                guard seen.insert(key).inserted else { continue }
                let meters = here.distance(from: CLLocation(latitude: c.latitude, longitude: c.longitude))
                guard meters < 6_000 else { continue }
                found.append(Match(name: name, latitude: c.latitude, longitude: c.longitude, meters: meters))
            }
        }
        return Array(merged(found).sorted { $0.meters < $1.meters }.prefix(5))
    }

    /// Apple Maps often lists one masjid twice ("MAPS" and "Muslim Association
    /// of Puget Sound", same building). Within ~100 m, keep the fuller name.
    static func merged(_ matches: [Match]) -> [Match] {
        var kept: [Match] = []
        for m in matches.sorted(by: { $0.name.count > $1.name.count }) {
            let here = CLLocation(latitude: m.latitude, longitude: m.longitude)
            let duplicate = kept.contains {
                here.distance(from: CLLocation(latitude: $0.latitude, longitude: $0.longitude)) < 100
            }
            if !duplicate { kept.append(m) }
        }
        return kept
    }

    /// "0.1 mi" / "1.4 mi" — the app's users are mostly in the US; Apple's
    /// formatter picks the right unit for the phone's region.
    static func distance(_ meters: Double) -> String {
        let f = MeasurementFormatter()
        f.unitOptions = .naturalScale
        f.numberFormatter.maximumFractionDigits = 1
        let m = Measurement(value: meters, unit: UnitLength.meters)
        return f.string(from: Locale.current.measurementSystem == .metric ? m : m.converted(to: .miles))
    }
}
