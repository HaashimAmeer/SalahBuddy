import XCTest
@testable import SalahBuddy

/// 2026-11-27: real maps (your places exact and on-device; friends' rounded
/// to ~1 km, masjid and on-the-go only) and remote config.
@MainActor
final class PlacesAndRemoteConfigTests: XCTestCase {

    private func log(_ tag: PlaceTag?, name: String? = nil,
                     lat: Double? = 47.613456, lng: Double? = -122.331789) -> PrayerLog {
        PrayerLog(id: UUID(), prayer: .dhuhr, dayKey: "2026-11-27", loggedAt: Date(),
                  tier: .onTime, xp: 30, placeTag: tag, placeName: name,
                  latitude: lat, longitude: lng)
    }

    // MARK: - What leaves the device

    func testOnlyMasjidAndOnTheGoShareALocation() {
        XCTAssertNil(RemotePost.sharedCoordinate(of: log(.home)))
        XCTAssertNil(RemotePost.sharedCoordinate(of: log(.work)))
        XCTAssertNil(RemotePost.sharedCoordinate(of: log(nil)))
        XCTAssertNotNil(RemotePost.sharedCoordinate(of: log(.masjid)))
        XCTAssertNotNil(RemotePost.sharedCoordinate(of: log(.onTheGo, name: "Library")))
    }

    func testASharedLocationIsRoundedToAboutAKilometre() throws {
        let c = try XCTUnwrap(RemotePost.sharedCoordinate(of: log(.masjid)))
        XCTAssertEqual(c.lat, 47.61, accuracy: 1e-9)
        XCTAssertEqual(c.lng, -122.33, accuracy: 1e-9)
    }

    func testTheWirePostCarriesOnlyTheRoundedSpot() throws {
        let home = RemotePost.from(log: log(.home), userID: UUID(), circleID: UUID())
        XCTAssertNil(home.placeLat)
        XCTAssertNil(home.placeLng)

        let masjid = RemotePost.from(log: log(.masjid), userID: UUID(), circleID: UUID())
        let json = try XCTUnwrap(String(data: JSONEncoder().encode(masjid), encoding: .utf8))
        XCTAssertTrue(json.contains("\"place_lat\":47.61"), json)
        XCTAssertFalse(json.contains("47.6134"), "the exact spot must not reach the wire")

        let back = try JSONDecoder().decode(RemotePost.self, from: JSONEncoder().encode(masjid))
        XCTAssertEqual(back.asPrayerLog().latitude, 47.61)
    }

    func testAnOlderLogDecodesWithNoLocation() throws {
        let legacy = #"{"id":"\#(UUID().uuidString)","prayer":"fajr","dayKey":"2026-01-01","loggedAt":0,"tier":"onTime","xp":30}"#
        let decoded = try JSONDecoder().decode(PrayerLog.self, from: Data(legacy.utf8))
        XCTAssertNil(decoded.latitude)
        XCTAssertNil(decoded.longitude)
    }

    // MARK: - Pins

    func testTheCircleMapNeverPinsHomeOrWork() {
        // Home arrives with a location only as an opted-in area — and then it
        // is drawn as a square, never a pin (see the home-area test below).
        let visits = [
            PlacesMap.Visit(memberName: "Mina", isYou: false, label: "🏠 Home"),
            PlacesMap.Visit(memberName: "Mina", isYou: false, label: "💼 Work",
                            latitude: 47.62, longitude: -122.34),
            PlacesMap.Visit(memberName: "Mina", isYou: false, label: "🕌 Masjid",
                            latitude: 47.60, longitude: -122.32),
            PlacesMap.Visit(memberName: "You", isYou: true, label: "🕌 Masjid",
                            latitude: 47.60, longitude: -122.32),
            PlacesMap.Visit(memberName: "Amira", isYou: false, label: "📍 Library"),  // no location
        ]
        let pins = PlacesMap.circlePins(from: visits)
        XCTAssertEqual(pins.count, 1)
        XCTAssertEqual(pins.first?.label, "Masjid")
        XCTAssertEqual(pins.first?.isArea, true, "an unflagged masjid is ~1 km: a square")
        XCTAssertEqual(pins.first?.count, 2)
        XCTAssertEqual(pins.first?.people, ["Mina", "You"])
    }

    func testYourMapGroupsByPlaceAndFallsBackToSavedPlaces() {
        let saved = [SavedPlace(tag: .masjid, name: "Al-Noor", latitude: 47.7, longitude: -122.2)]
        let logs = [
            log(.home), log(.home),
            log(.masjid, name: "Al-Noor", lat: nil, lng: nil),   // older post: saved place supplies it
            log(.work, lat: nil, lng: nil),                       // nothing to place it with
        ]
        let pins = PlacesMap.myPins(logs: logs, saved: saved)
        XCTAssertEqual(pins.count, 2)
        XCTAssertEqual(pins.first { $0.label == "Home" }?.count, 2)
        let masjid = pins.first { $0.label == "Al-Noor" }
        XCTAssertEqual(masjid?.latitude, 47.7)
    }

    // MARK: - One place per name

    func testSameKindAndNameIsOnePlaceKeepingTheNewest() {
        let old = SavedPlace(tag: .onTheGo, name: "Chicago", latitude: 41.8, longitude: -87.6,
                             savedAt: Date(timeIntervalSince1970: 100))
        let new = SavedPlace(tag: .onTheGo, name: " chicago ", latitude: 41.9, longitude: -87.7,
                             savedAt: Date(timeIntervalSince1970: 200))
        let otherKind = SavedPlace(tag: .work, name: "Chicago", latitude: 41.8, longitude: -87.6)
        let kept = SavedPlace.deduplicated([old, new, otherKind])
        XCTAssertEqual(kept.map(\.id), [new.id, otherKind.id])
    }

    func testUnnamedAnchorsAreNeverMerged() {
        let a = SavedPlace(tag: .masjid, latitude: 41.8, longitude: -87.6)
        let b = SavedPlace(tag: .masjid, latitude: 41.9, longitude: -87.7)
        XCTAssertEqual(SavedPlace.deduplicated([a, b]).count, 2, "two masjids is intended")
    }

    func testASavedListWithTwinsHealsOnLoad() throws {
        var settings = AppSettings()
        settings.savedPlaces = [
            SavedPlace(tag: .onTheGo, name: "Chicago", latitude: 41.8, longitude: -87.6),
            SavedPlace(tag: .onTheGo, name: "Chicago", latitude: 41.9, longitude: -87.7),
        ]
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(back.savedPlaces.count, 1)
    }

    // MARK: - Remote config

    private func config(_ values: [String: String]) -> RemoteConfig {
        RemoteConfig(values: values.mapValues { Data($0.utf8) })
    }

    func testMissingOrBadConfigFallsBackToWhatIsBuiltIn() {
        let empty = config([:])
        XCTAssertTrue(empty.isEnabled(.liveActivities), "a missing row never turns anything off")
        XCTAssertEqual(empty.adhkar(.morning), AdhkarSet.morning.items)
        XCTAssertEqual(empty.goodDeeds(), Recharge.goodDeeds)
        XCTAssertNil(empty.announcement(todayKey: "2026-11-27"))

        let broken = config(["adhkar.morning": "[]", "good_deeds": "{\"not\":\"a list\"}",
                             "features": "nonsense"])
        XCTAssertEqual(broken.adhkar(.morning), AdhkarSet.morning.items)
        XCTAssertEqual(broken.goodDeeds(), Recharge.goodDeeds)
        XCTAssertTrue(broken.isEnabled(.placesMap))
    }

    func testConfigReplacesContentAndFlipsSwitches() {
        let c = config([
            "features": #"{"liveActivities": false}"#,
            "adhkar.evening": #"[{"id":"x","arabic":"ب","translit":"b","meaning":"m","count":3}]"#,
            "good_deeds": #"[{"id":"walk","emoji":"🚶","title":"Walk to the masjid"}]"#,
            "announcement": #"{"text":"Ramadan Mubarak","until":"2026-12-01"}"#,
        ])
        XCTAssertFalse(c.isEnabled(.liveActivities))
        XCTAssertTrue(c.isEnabled(.placesMap))
        XCTAssertEqual(c.adhkar(.evening).map(\.id), ["x"])
        XCTAssertEqual(c.adhkar(.morning), AdhkarSet.morning.items, "the other set is untouched")
        XCTAssertEqual(c.goodDeeds().map(\.title), ["Walk to the masjid"])
        XCTAssertEqual(c.announcement(todayKey: "2026-11-27")?.text, "Ramadan Mubarak")
        XCTAssertNil(c.announcement(todayKey: "2026-12-02"), "past its last day")
    }
}
