import XCTest
@testable import SalahBuddy

/// 2026-11-28: what of a post's place leaves the device — the one rule
/// (`RemotePost.sharedPlace`), mirrored by the posts table's CHECKs.
final class SharedPlaceTests: XCTestCase {

    private func log(_ tag: PlaceTag?, name: String? = nil, precise: Bool? = nil,
                     lat: Double? = 47.674_321, lng: Double? = -122.119_876) -> PrayerLog {
        PrayerLog(id: UUID(), prayer: .asr, dayKey: "2026-11-28", loggedAt: Date(),
                  tier: .onTime, xp: 30, placeTag: tag, placeName: name,
                  latitude: lat, longitude: lng, placePrecise: precise)
    }

    func testASavedMasjidIsSharedByNameAndExactly() {
        let p = RemotePost.sharedPlace(of: log(.masjid, name: "MAPS Redmond", precise: true))
        XCTAssertEqual(p.label, "🕌 MAPS Redmond")
        XCTAssertEqual(p.latitude, 47.674_321)
        XCTAssertTrue(p.precise)
    }

    func testAnUnsavedMasjidStaysFuzzyAndUnnamed() {
        let p = RemotePost.sharedPlace(of: log(.masjid, name: "Somewhere"))
        XCTAssertEqual(p.label, "🕌 Masjid")
        XCTAssertEqual(p.latitude, 47.67)
        XCTAssertFalse(p.precise)
    }

    func testANamedSavedSpotIsExactButOnTheGoIsNot() {
        let saved = RemotePost.sharedPlace(of: log(.onTheGo, name: "UW prayer room", precise: true))
        XCTAssertEqual(saved.label, "📌 UW prayer room")
        XCTAssertTrue(saved.precise)
        let here = RemotePost.sharedPlace(of: log(.onTheGo, name: "Capitol Hill"))
        XCTAssertEqual(here.label, "📍 Capitol Hill")
        XCTAssertEqual(here.longitude, -122.12)
        XCTAssertFalse(here.precise)
    }

    func testHomeIsPrivateUnlessTheAreaIsShared() {
        let plain = RemotePost.sharedPlace(of: log(.home))
        XCTAssertEqual(plain.label, "🏠 Home")
        XCTAssertNil(plain.latitude, "Home sends no location by default")

        let area = HomeArea(latitude: 47.684_9, longitude: -122.123_4, name: "Education Hill")
        let shared = RemotePost.sharedPlace(of: log(.home), homeArea: area)
        XCTAssertEqual(shared.label, "🏠 Home · Education Hill")
        XCTAssertEqual(shared.latitude, 47.68, "only the grid square, never the house")
        XCTAssertEqual(shared.longitude, -122.12)
        XCTAssertFalse(shared.precise)
    }

    func testAHomeLogMarkedPreciseIsStillOnlyAnArea() {
        let area = HomeArea(latitude: 47.684_9, longitude: -122.123_4, name: nil)
        let p = RemotePost.sharedPlace(of: log(.home, precise: true), homeArea: area)
        XCTAssertFalse(p.precise)
        XCTAssertEqual(p.latitude, 47.68)
    }

    func testWorkNeverCarriesALocation() {
        let area = HomeArea(latitude: 47.68, longitude: -122.12, name: "X")
        let p = RemotePost.sharedPlace(of: log(.work), homeArea: area)
        XCTAssertEqual(p.label, "💼 Work")
        XCTAssertNil(p.latitude)
    }

    func testTheSameHomeAlwaysLandsInTheSameSquare() {
        // Nothing to average: every post from home names the same square.
        let a = RemotePost.rounded(47.684_9, -122.123_4)
        let b = RemotePost.rounded(47.680_1, -122.115_2)
        XCTAssertEqual(a.0, b.0); XCTAssertEqual(a.1, b.1)
    }

    func testHomeAreasAreSquaresNotSpotsOnTheCircleMap() {
        let visits = [
            PlacesMap.Visit(memberName: "Mina", isYou: false, label: "🏠 Home · Education Hill",
                            latitude: 47.68, longitude: -122.12),
            PlacesMap.Visit(memberName: "Harun", isYou: false, label: "🕌 MAPS Redmond",
                            latitude: 47.673_91, longitude: -122.119_82, precise: true),
        ]
        let pins = PlacesMap.circlePins(from: visits)
        XCTAssertEqual(pins.first { $0.emoji == "🏠" }?.isArea, true)
        XCTAssertEqual(pins.first { $0.emoji == "🕌" }?.isArea, false)
        XCTAssertEqual(PlacesMap.spots(from: visits).map(\.label), ["🕌 MAPS Redmond"],
                       "a home is not a spot you explored")
    }

    func testOldSettingsDecodeWithTheQuestionUnasked() throws {
        let data = try JSONEncoder().encode(AppSettings())
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["shareHomeArea"] = nil
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(back.shareHomeArea, "nil = not asked yet, which shares nothing")
    }
}
