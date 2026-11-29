import Foundation

/// v5 (mockup): "Places you've prayed" on the Circle tab — the shared spots of
/// the month and the circle's Explorer of the month.
///
/// PRIVACY: only "On the go" spots (📍) and masjids (🕌) are shared. Home and
/// Work never appear, whatever a post carries, because those labels say where
/// somebody lives and works. The rule is applied HERE, to the labels, so no
/// screen can forget it.
///
/// PURE: the caller hands in every (person, place label) of the month.
/// One pin on a places map: a place, how many prayers there, who prayed there.
struct PlacePin: Identifiable, Equatable {
    let id: String
    let emoji: String
    let label: String
    let latitude: Double
    let longitude: Double
    let count: Int
    /// For the circle map: who prayed there ("You", "Mina"). Empty on your own.
    var people: [String] = []
    /// 2026-11-28: a home AREA — drawn as its ~1 km grid square, never a pin,
    /// because a pin says "here" and an area only says "around here".
    var isArea: Bool = false
}

enum PlacesMap {

    struct Visit: Equatable {
        let memberName: String
        let isYou: Bool
        let label: String
        /// ~1 km; only masjid / on-the-go posts carry one (2026-11-27).
        var latitude: Double? = nil
        var longitude: Double? = nil
        /// 2026-11-28: an exact pin (saved masjid / named spot), else a square.
        var precise: Bool = false
    }

    struct Spot: Equatable, Identifiable {
        let label: String
        let visits: Int
        let people: [String]
        var id: String { label }
        /// A stable position on the drawn map, 0…1 on each axis, kept off the
        /// edges. Seeded from the label so a spot never jumps between renders.
        var position: (x: Double, y: Double) {
            var hash: UInt64 = 0xcbf29ce484222325
            for byte in label.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
            let x = Double(hash & 0xffff) / Double(0xffff)
            let y = Double((hash >> 16) & 0xffff) / Double(0xffff)
            return (0.12 + x * 0.76, 0.15 + y * 0.7)
        }
    }

    struct Explorer: Equatable {
        let name: String
        let isYou: Bool
        let spots: Int
    }

    /// The SPOTS a person explores — masjids, on-the-go and named saved
    /// spots. A home area is on the map but is not a spot: nobody "explores"
    /// their own house.
    static func isShareable(_ label: String) -> Bool {
        label.hasPrefix(PlaceTag.onTheGo.emoji) || label.hasPrefix(PlaceTag.masjid.emoji)
            || label.hasPrefix(PlaceTag.savedSpotEmoji)
    }

    static func isHomeArea(_ label: String) -> Bool { label.hasPrefix(PlaceTag.home.emoji) }

    /// Distinct shareable spots, most visited first.
    static func spots(from visits: [Visit]) -> [Spot] {
        var counts: [String: Int] = [:]
        var people: [String: [String]] = [:]
        for visit in visits where isShareable(visit.label) {
            counts[visit.label, default: 0] += 1
            if !(people[visit.label] ?? []).contains(visit.memberName) {
                people[visit.label, default: []].append(visit.memberName)
            }
        }
        return counts
            .map { Spot(label: $0.key, visits: $0.value, people: people[$0.key] ?? []) }
            .sorted { $0.visits != $1.visits ? $0.visits > $1.visits : $0.label < $1.label }
    }

    /// Distinct shareable spots per person.
    static func spotCounts(from visits: [Visit]) -> [String: Int] {
        var seen: [String: Set<String>] = [:]
        for visit in visits where isShareable(visit.label) {
            seen[visit.memberName, default: []].insert(visit.label)
        }
        return seen.mapValues(\.count)
    }

    /// Whoever prayed in the most distinct shared spots this month. Ties go
    /// alphabetically so the title doesn't flicker between renders. Nil when
    /// nobody has a shared spot yet.
    static func explorer(from visits: [Visit]) -> Explorer? {
        let counts = spotCounts(from: visits)
        guard let best = counts.max(by: { a, b in
            a.value != b.value ? a.value < b.value : a.key > b.key
        }) else { return nil }
        let isYou = visits.first { $0.memberName == best.key }?.isYou ?? false
        return Explorer(name: best.key, isYou: isYou, spots: best.value)
    }

    // MARK: - Map pins (2026-11-27)

    /// The circle map: one pin per shared spot that has a location, with who
    /// prayed there. Same privacy filter as everything else here — a Home or
    /// Work label never becomes a pin, whatever it carries.
    static func circlePins(from visits: [Visit]) -> [PlacePin] {
        struct Acc { var emoji: String; var label: String; var lat: Double; var lng: Double
                     var count: Int; var people: [String]; var isArea = true }
        var byKey: [String: Acc] = [:]
        // Home areas come through only as the rounded square the server
        // allows, and only for people who chose to share one.
        for v in visits where isShareable(v.label) || isHomeArea(v.label) {
            guard let lat = v.latitude, let lng = v.longitude else { continue }
            let key = "\(v.label)|\(lat)|\(lng)"
            var acc = byKey[key] ?? Acc(emoji: String(v.label.prefix(1)),
                                        label: String(v.label.dropFirst(2)),
                                        lat: lat, lng: lng, count: 0, people: [],
                                        isArea: !v.precise || isHomeArea(v.label))
            acc.count += 1
            if !acc.people.contains(v.memberName) { acc.people.append(v.memberName) }
            byKey[key] = acc
        }
        return byKey.map { key, a in
            PlacePin(id: key, emoji: a.emoji, label: a.label, latitude: a.lat,
                     longitude: a.lng, count: a.count, people: a.people, isArea: a.isArea)
        }
        .sorted { $0.count != $1.count ? $0.count > $1.count : $0.label < $1.label }
    }

    /// Your own map: every tagged prayer of yours, Home and Work included —
    /// this never leaves the device. A log without a stored location falls
    /// back to the saved place it names, or the only saved place of its kind;
    /// otherwise it has no pin (older posts, from before locations were kept).
    static func myPins(logs: [PrayerLog], saved: [SavedPlace]) -> [PlacePin] {
        struct Acc { var tag: PlaceTag; var label: String; var lat: Double; var lng: Double
                     var count: Int }
        var byKey: [String: Acc] = [:]
        for log in logs {
            guard let tag = log.placeTag else { continue }
            let named = log.placeName.flatMap { $0.isEmpty ? nil : $0 }
            let ofKind = saved.filter { $0.tag == tag }
            let savedMatch = named.flatMap { n in ofKind.first { $0.displayName == n } }
                ?? (ofKind.count == 1 ? ofKind.first : nil)
            let lat = log.latitude ?? savedMatch?.latitude
            let lng = log.longitude ?? savedMatch?.longitude
            guard let lat, let lng else { continue }
            let label = named ?? savedMatch?.displayName ?? tag.displayName
            // Same name, same pin. Unnamed spots group by ~100 m.
            let key = named.map { "\(tag.rawValue)|\($0)" }
                ?? "\(tag.rawValue)|\((lat * 1000).rounded())|\((lng * 1000).rounded())"
            var acc = byKey[key] ?? Acc(tag: tag, label: label, lat: lat, lng: lng, count: 0)
            acc.count += 1
            byKey[key] = acc
        }
        return byKey.map { key, a in
            PlacePin(id: key, emoji: a.tag.emoji, label: a.label, latitude: a.lat,
                     longitude: a.lng, count: a.count)
        }
        .sorted { $0.count != $1.count ? $0.count > $1.count : $0.label < $1.label }
    }
}
