import XCTest
import CoreLocation
@testable import SalahBuddy

/// The 2026-11-26 audit fixes: where the schedule's coordinates come from, the
/// location request loop, the widget's Today link, and "Missed" on day one.
///
/// The `AppState` rig is `PostOutlookTests`'s: the disk is the seam, fixed
/// coordinates keep Adhan deterministic, and every file touched is restored.
@MainActor
final class LocationAndDayOneTests: XCTestCase {

    // MARK: - Which coordinates the day is computed from

    private let live = (latitude: 41.8781, longitude: -87.6298)      // Chicago

    func testLiveFixWinsWhenFollowingTheDevice() {
        var s = AppSettings()
        s.lastFixLatitude = 40.7128; s.lastFixLongitude = -74.0060
        let c = s.scheduleCoordinates(liveFix: live)
        XCTAssertEqual(c.latitude, live.latitude)
        XCTAssertEqual(c.longitude, live.longitude)
    }

    /// The bug: a cold launch has no live fix, and used to fall straight to the
    /// fixed (default Seattle) coordinates.
    func testRememberedFixIsUsedBeforeTheFixedCity() {
        var s = AppSettings()
        s.lastFixLatitude = 40.7128; s.lastFixLongitude = -74.0060
        let c = s.scheduleCoordinates(liveFix: nil)
        XCTAssertEqual(c.latitude, 40.7128)
        XCTAssertEqual(c.longitude, -74.0060)
        XCTAssertTrue(s.followsDevice(hasLiveFix: false))
    }

    func testNoFixAtAllFallsBackToTheFixedCity() {
        let s = AppSettings()
        let c = s.scheduleCoordinates(liveFix: nil)
        XCTAssertEqual(c.latitude, s.fixedLatitude)
        XCTAssertEqual(c.longitude, s.fixedLongitude)
        XCTAssertFalse(s.followsDevice(hasLiveFix: false))
    }

    /// A picked city must not be overridden by the device — live or remembered.
    func testAPickedCityIgnoresEveryDeviceFix() {
        var s = AppSettings()
        s.useDeviceLocation = false
        s.fixedLatitude = 31.5204; s.fixedLongitude = 74.3587     // Lahore
        s.lastFixLatitude = 40.7128; s.lastFixLongitude = -74.0060
        let c = s.scheduleCoordinates(liveFix: live)
        XCTAssertEqual(c.latitude, 31.5204)
        XCTAssertEqual(c.longitude, 74.3587)
        XCTAssertFalse(s.followsDevice(hasLiveFix: true))
    }

    func testARememberedFixMovingRecomputesTheDay() {
        let before = AppSettings()
        var after = before
        after.lastFixLatitude = 1
        XCTAssertTrue(after.affectsSchedule(comparedTo: before))
        var renamed = before
        renamed.lastFixName = "Somewhere"
        XCTAssertFalse(renamed.affectsSchedule(comparedTo: before),
                       "a name alone moves no window")
    }

    // MARK: - Persistence

    func testAnOlderSaveDecodesWithNoRememberedFix() throws {
        let legacy = #"{"useDeviceLocation":true,"fixedLatitude":47.6,"fixedLongitude":-122.3,"locationName":"Seattle"}"#
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(legacy.utf8))
        XCTAssertNil(s.lastFixLatitude)
        XCTAssertNil(s.lastFixLongitude)
        XCTAssertNil(s.lastFixName)
    }

    func testARememberedFixSurvivesARoundTrip() throws {
        var s = AppSettings()
        s.lastFixLatitude = 41.8781; s.lastFixLongitude = -87.6298; s.lastFixName = "Chicago"
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.lastFixLatitude, 41.8781)
        XCTAssertEqual(back.lastFixLongitude, -87.6298)
        XCTAssertEqual(back.lastFixName, "Chicago")
    }

    // MARK: - The request loop's brakes

    func testFirstFixIsAlwaysSignificant() {
        XCTAssertTrue(LocationProvider.isSignificantMove(
            from: nil, to: CLLocationCoordinate2D(latitude: 1, longitude: 1)))
    }

    /// The loop was fix → refresh → request → fix. A fix that has not moved
    /// must not count as news.
    func testAStationaryFixIsNotSignificant() {
        let here = CLLocationCoordinate2D(latitude: 41.8781, longitude: -87.6298)
        let nearby = CLLocationCoordinate2D(latitude: 41.8790, longitude: -87.6298)   // ~100 m
        XCTAssertFalse(LocationProvider.isSignificantMove(from: here, to: here))
        XCTAssertFalse(LocationProvider.isSignificantMove(from: here, to: nearby))
    }

    func testACityAwayIsSignificant() {
        let chicago = CLLocationCoordinate2D(latitude: 41.8781, longitude: -87.6298)
        let evanston = CLLocationCoordinate2D(latitude: 42.0451, longitude: -87.6877)
        XCTAssertTrue(LocationProvider.isSignificantMove(from: chicago, to: evanston))
    }

    func testFailedFixesRetryThreeTimesThenStop() {
        XCTAssertNil(LocationProvider.retryDelay(afterFailures: 0))
        XCTAssertEqual(LocationProvider.retryDelay(afterFailures: 1), 5)
        XCTAssertEqual(LocationProvider.retryDelay(afterFailures: 2), 20)
        XCTAssertEqual(LocationProvider.retryDelay(afterFailures: 3), 60)
        XCTAssertNil(LocationProvider.retryDelay(afterFailures: 4))
    }

    // MARK: - The widget's Today link

    func testTodayLinkRoundTrips() {
        XCTAssertTrue(SharedBackend.isTodayDeepLink(SharedBackend.todayDeepLink))
        XCTAssertNil(SharedBackend.nudgeDeepLinkTarget(SharedBackend.todayDeepLink),
                     "the Today link must not be read as a nudge")
        if let nudge = SharedBackend.nudgeDeepLink(memberID: "m", prayer: "asr", dayKey: "2026-11-26") {
            XCTAssertFalse(SharedBackend.isTodayDeepLink(nudge))
        } else {
            XCTFail("nudge link should build")
        }
    }

    func testTodayLinkLandsOnToday() {
        let state = makeState(joinedAt: AppClock.now)
        XCTAssertTrue(state.handleDeepLink(SharedBackend.todayDeepLink))
        XCTAssertEqual(state.pendingWidgetNudge,
                       AppState.WidgetNudgeTarget(memberID: nil, prayer: nil, dayKey: nil))
    }

    // MARK: - Day one is not "Missed"

    private func makeState(joinedAt: Date) -> AppState {
        for file in [Store.settingsFile, Store.profileFile, Store.logsFile] {
            let url: URL = Store.url(for: file)
            let original: Data? = try? Data(contentsOf: url)
            addTeardownBlock {
                if let original {
                    try? original.write(to: url, options: .atomic)
                } else {
                    try? FileManager.default.removeItem(at: url)
                }
            }
        }
        var settings = AppSettings()
        settings.useDeviceLocation = false
        settings.fixedLatitude = 47.6062
        settings.fixedLongitude = -122.3321
        settings.hasOnboarded = true
        Store.save(settings, to: Store.settingsFile)
        Store.save(UserProfile.fresh(now: joinedAt), to: Store.profileFile)
        Store.save([PrayerLog](), to: Store.logsFile)
        return AppState()
    }

    /// Install just after Asr closed: Fajr, Dhuhr and Asr are "earlier", not
    /// missed — and still offered as make-ups, because they may well have
    /// been prayed.
    func testWindowsThatClosedBeforeInstallAreNotMisses() throws {
        let probe = makeState(joinedAt: AppClock.now)
        let schedule = try XCTUnwrap(probe.todaySchedule)
        let asrEnd = try XCTUnwrap(schedule.window(for: .asr)).end
        let joined = asrEnd.addingTimeInterval(60)

        let state = makeState(joinedAt: joined)
        let now = joined.addingTimeInterval(60)
        for page in state.todayPages(now: now) where page.end <= joined && page.dayKey == schedule.dayKey {
            guard case .beforeJoining = state.pageStatus(page, now: now) else {
                return XCTFail("\(page.prayer) closed before install and must not read as missed")
            }
        }
    }

    func testWindowsThatClosedAfterInstallAreStillMisses() throws {
        let probe = makeState(joinedAt: AppClock.now)
        let schedule = try XCTUnwrap(probe.todaySchedule)
        let fajr = try XCTUnwrap(schedule.window(for: .fajr))

        // Installed long before today: a closed, unlogged window is a miss.
        let state = makeState(joinedAt: fajr.start.addingTimeInterval(-7 * 86_400))
        let now = try XCTUnwrap(schedule.window(for: .asr)).end.addingTimeInterval(60)
        let page = try XCTUnwrap(state.todayPages(now: now).first {
            $0.prayer == .dhuhr && $0.dayKey == schedule.dayKey
        })
        guard case .missed = state.pageStatus(page, now: now) else {
            return XCTFail("a window that closed after install, unlogged, is a miss")
        }
    }

    /// Your own row in the circle's week grid: no zeros for the days (or the
    /// prayers) before you installed.
    func testAFreshInstallsWeekRowHasNoMisses() {
        let state = makeState(joinedAt: AppClock.now)
        let mine = state.weekRows().first { $0.id == "you" }
        XCTAssertNotNil(mine)
        for day in mine?.days ?? [] {
            XCTAssertFalse(day.contains(.missed), "nothing before install is a miss")
        }
    }
}
