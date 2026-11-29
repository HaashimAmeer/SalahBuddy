import XCTest
@testable import SalahBuddy

/// 2026-11-28: travel mode reaching the Lock Screen and the server, the pause
/// after a time-zone change, and noticing you're home.
final class TravelTests: XCTestCase {

    private func day() -> DaySchedule {
        let base = Date(timeIntervalSince1970: 1_000_000)
        let windows = Prayer.allCases.enumerated().map { i, p in
            PrayerWindow(prayer: p, start: base.addingTimeInterval(Double(i) * 3 * 3600),
                         end: base.addingTimeInterval(Double(i + 1) * 3 * 3600))
        }
        return DaySchedule(dayKey: "2026-11-28", dayStart: base, windows: windows)
    }

    func testTravelFoldsEachPairIntoItsLeadsWindow() {
        let plain = day()
        let combined = plain.combinedForTravel()
        XCTAssertEqual(combined.windows.map(\.prayer), [.fajr, .dhuhr, .maghrib])
        XCTAssertEqual(combined.window(for: .dhuhr)?.end, plain.window(for: .asr)?.end,
                       "Dhuhr + Asr runs until Asr's end")
        XCTAssertEqual(combined.window(for: .maghrib)?.end, plain.window(for: .isha)?.end)
        XCTAssertEqual(combined.window(for: .fajr)?.end, plain.window(for: .fajr)?.end, "Fajr is never combined")
    }

    @MainActor
    func testTheServerIsToldTheJoinedWindowNotAsrOnItsOwn() {
        let items = UpcomingWindows.items(schedules: [day().combinedForTravel()],
                                          now: Date(timeIntervalSince1970: 1_000_000))
        XCTAssertFalse(items.contains { $0.prayer == "asr" || $0.prayer == "isha" })
        XCTAssertEqual(items.first { $0.prayer == "dhuhr" }?.combined_with, "asr")
        XCTAssertNil(items.first { $0.prayer == "fajr" }?.combined_with)
    }

    func testTheCardReadsAsThePair() throws {
        var a = PrayerWindowAttributes(prayer: .dhuhr, dayKey: "2026-11-28", endsAt: Date())
        a.combinedWithRaw = "asr"
        let back = try JSONDecoder().decode(PrayerWindowAttributes.self, from: JSONEncoder().encode(a))
        XCTAssertEqual(back.combinedWithRaw, "asr")
        let older = try JSONDecoder().decode(PrayerWindowAttributes.self,
                                             from: Data(#"{"prayer":"dhuhr","dayKey":"x","endsAt":1}"#.utf8))
        XCTAssertNil(older.combinedWithRaw, "a server or build without the field still decodes")
    }

    func testBackHomeIsNoticedByPlaceOrByTimeZone() {
        XCTAssertTrue(TravelHome.looksHome(nearSavedHome: true, currentOffset: 0, homeOffset: nil))
        XCTAssertTrue(TravelHome.looksHome(nearSavedHome: false, currentOffset: -28_800, homeOffset: -28_800))
        XCTAssertFalse(TravelHome.looksHome(nearSavedHome: false, currentOffset: 10_800, homeOffset: -28_800))
        XCTAssertFalse(TravelHome.looksHome(nearSavedHome: false, currentOffset: 0, homeOffset: nil))
    }

    func testThePauseIsSetAndCleared() {
        TravelPause.end()
        XCTAssertFalse(TravelPause.isActive)
        TravelPause.begin()
        XCTAssertTrue(TravelPause.isActive)
        TravelPause.end()
        XCTAssertFalse(TravelPause.isActive)
    }
}
