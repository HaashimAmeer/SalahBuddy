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
