import XCTest
@testable import SalahBuddy

/// 2026-11-28: what the phone tells the server for Live Activity push-to-start.
@MainActor
final class UpcomingWindowsTests: XCTestCase {

    private func day(_ key: String, start: TimeInterval) -> DaySchedule {
        let base = Date(timeIntervalSince1970: start)
        let windows = Prayer.allCases.enumerated().map { i, p in
            PrayerWindow(prayer: p, start: base.addingTimeInterval(Double(i) * 3 * 3600),
                         end: base.addingTimeInterval(Double(i + 1) * 3 * 3600))
        }
        return DaySchedule(dayKey: key, dayStart: base, windows: windows)
    }

    func testOnlyOpenOrUpcomingWindowsInsideTheHorizonGoUp() {
        let today = day("2026-11-28", start: 1_000_000)
        let tomorrow = day("2026-11-29", start: 1_000_000 + 86_400)
        let now = Date(timeIntervalSince1970: 1_000_000 + 4 * 3600)   // inside the 2nd window
        let items = UpcomingWindows.items(schedules: [today, tomorrow], now: now, horizon: 30 * 3600)
        XCTAssertEqual(items.first?.prayer, "dhuhr", "the open window is included")
        XCTAssertFalse(items.contains { $0.day_key == "2026-11-28" && $0.prayer == "fajr" },
                       "a window that has closed is not")
        XCTAssertTrue(items.allSatisfy { $0.opens_at < now.timeIntervalSince1970 + 30 * 3600 })
        XCTAssertLessThanOrEqual(items.count, 15, "the server refuses more than 15")
    }

    func testTheWireCarriesTimesOnly() throws {
        let items = UpcomingWindows.items(schedules: [day("2026-11-28", start: 1_000_000)],
                                          now: Date(timeIntervalSince1970: 1_000_000))
        let json = try XCTUnwrap(String(data: JSONEncoder().encode(items), encoding: .utf8))
        for key in ["latitude", "longitude", "lat", "lng", "city"] {
            XCTAssertFalse(json.contains(key), "no location may leave the phone: \(key)")
        }
        XCTAssertTrue(json.contains("\"opens_at\""))
    }
}

/// 2026-11-28: the Lock Screen countdown replaces the "prayer comes in"
/// notification only when it can actually start itself — never neither.
final class LiveActivitySettingTests: XCTestCase {
    func testTheNotificationStepsAsideOnlyWhenTheCountdownCanReachYou() {
        XCTAssertTrue(NotificationManager.liveActivityReplacesStart(settingOn: true, systemAllows: true, signedIn: true))
        XCTAssertFalse(NotificationManager.liveActivityReplacesStart(settingOn: false, systemAllows: true, signedIn: true),
                       "switched off: the notification comes back")
        XCTAssertFalse(NotificationManager.liveActivityReplacesStart(settingOn: true, systemAllows: false, signedIn: true),
                       "iOS blocks Live Activities: keep the notification")
        XCTAssertFalse(NotificationManager.liveActivityReplacesStart(settingOn: true, systemAllows: true, signedIn: false),
                       "signed out, the server can't start it: keep the notification")
    }

    func testTheCountdownIsOnByDefaultIncludingOlderSaves() throws {
        XCTAssertTrue(AppSettings().liveActivity)
        let data = try JSONEncoder().encode(AppSettings())
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["liveActivity"] = nil
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertTrue(back.liveActivity)
    }
}
