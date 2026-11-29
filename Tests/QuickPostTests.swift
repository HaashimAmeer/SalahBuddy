import Foundation
import XCTest
@testable import SalahBuddy

/// 2026-11-28, "post now, details later": the tier is locked at the in-app
/// camera's shutter, jamaat can be answered after posting until the window
/// closes, and one reminder asks if it wasn't. Driven through a real
/// `AppState` (the `CaptionsForgotTests` rig).
@MainActor
final class QuickPostTests: XCTestCase {

    // MARK: - Rig

    private func prepareDisk() {
        for file in [Store.settingsFile, Store.profileFile, Store.logsFile,
                     Store.circleFile, Store.widgetFile] {
            let url: URL = Store.url(for: file)
            let original: Data? = try? Data(contentsOf: url)
            addTeardownBlock {
                try? FileManager.default.removeItem(at: url)
                if let original { try? original.write(to: url, options: .atomic) }
            }
            try? FileManager.default.removeItem(at: url)
        }
        addTeardownBlock {
            AppClock.isTimeTravelAllowed = true
            AppClock.offset = 0
        }
        AppClock.isTimeTravelAllowed = true
        AppClock.offset = 0
        #if DEBUG
        LocationProvider.shared.simulateDeviceFix(nil)
        #endif
        var profile: UserProfile = .fresh(now: Date().addingTimeInterval(-90 * 86_400))
        profile.startedSolo = false
        Store.save(profile, to: Store.profileFile)
        var settings = AppSettings()
        settings.circleMode = .demo
        settings.useDeviceLocation = false
        Store.save(settings, to: Store.settingsFile)
    }

    private func travel(to target: Date, _ state: AppState) {
        AppClock.offset = target.timeIntervalSince(Date())
        state.refresh()
    }

    private func dhuhr(_ state: AppState) throws -> PrayerWindow {
        try XCTUnwrap(state.todaySchedule?.window(for: .dhuhr))
    }

    private func at(_ window: PrayerWindow, _ fraction: Double) -> Date {
        window.start.addingTimeInterval(window.end.timeIntervalSince(window.start) * fraction)
    }

    // MARK: - The lock

    func testTheShutterTimeDecidesTheTierNotThePostTap() throws {
        prepareDisk()
        let state = AppState()
        let window = try dhuhr(state)

        travel(to: window.start.addingTimeInterval(60), state)
        let shutter = AppClock.now                       // on time
        travel(to: at(window, 0.55), state)              // the form took a while: last call now

        state.log(.dhuhr, capturedAt: shutter)

        let entry = try XCTUnwrap(state.logs.first { $0.prayer == .dhuhr && $0.dayKey == state.todayKey })
        XCTAssertEqual(entry.tier, .onTime, "judged at the shutter")
        XCTAssertEqual(entry.xp, 30)
        XCTAssertEqual(entry.loggedAt, shutter, "the post says when it was taken")
    }

    func testALibraryPhotoIsJudgedWhenPosted() throws {
        prepareDisk()
        let state = AppState()
        let window = try dhuhr(state)
        travel(to: at(window, 0.55), state)

        state.log(.dhuhr)                                // no capture time

        let entry = try XCTUnwrap(state.logs.first { $0.prayer == .dhuhr })
        XCTAssertEqual(entry.tier, .lastCall)
    }

    func testTheLockRefusesTheFutureAndStaleCaptures() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(AppState.lockedTime(nil, now: now), now)
        XCTAssertEqual(AppState.lockedTime(now.addingTimeInterval(-600), now: now),
                       now.addingTimeInterval(-600))
        XCTAssertEqual(AppState.lockedTime(now.addingTimeInterval(60), now: now), now,
                       "a capture can't come from the future")
        XCTAssertEqual(AppState.lockedTime(now.addingTimeInterval(-AppState.maxCaptureAge - 1), now: now),
                       now, "a three-hour-old photo isn't a quick snap")
    }

    // MARK: - Jamaat after posting

    func testJamaatAnsweredLaterMovesXPAndLocksWhenTheWindowCloses() throws {
        prepareDisk()
        let state = AppState()
        let window = try dhuhr(state)
        travel(to: at(window, 0.8), state)               // close call: 12 XP

        state.log(.dhuhr, jamaatUnanswered: true)
        var entry = try XCTUnwrap(state.logs.first { $0.prayer == .dhuhr })
        XCTAssertEqual(entry.jamaatUnanswered, true)
        XCTAssertNotNil(state.openJamaatQuestion(prayer: .dhuhr, dayKey: state.todayKey))
        let before = state.profile.totalXP

        state.setJamaat(id: entry.id, true)
        entry = try XCTUnwrap(state.logs.first { $0.id == entry.id })
        XCTAssertTrue(entry.jamaat)
        XCTAssertEqual(entry.xp, 30, "jamaat is a floor")
        XCTAssertNil(entry.jamaatUnanswered, "answered — Today stops asking")
        XCTAssertEqual(state.profile.totalXP, before + 18)
        XCTAssertNil(state.openJamaatQuestion(prayer: .dhuhr, dayKey: state.todayKey))

        state.setJamaat(id: entry.id, false)
        XCTAssertEqual(state.profile.totalXP, before, "taking it back takes the XP back")

        travel(to: window.end.addingTimeInterval(60), state)
        XCTAssertFalse(state.jamaatEditable(entry))
        state.setJamaat(id: entry.id, true)
        XCTAssertFalse(try XCTUnwrap(state.logs.first { $0.id == entry.id }).jamaat,
                       "after the window, the answer is locked")
        XCTAssertEqual(state.profile.totalXP, before)
    }

    func testAYesOnThePostScreenLeavesNothingToAsk() throws {
        prepareDisk()
        let state = AppState()
        travel(to: at(try dhuhr(state), 0.3), state)
        state.log(.dhuhr, jamaat: true, jamaatUnanswered: true)
        XCTAssertNil(try XCTUnwrap(state.logs.first { $0.prayer == .dhuhr }).jamaatUnanswered)
    }

    // MARK: - The reminder

    func testOneReminderFifteenMinutesLaterWhileItCanStillBeAnswered() {
        let posted = Date(timeIntervalSince1970: 1_000_000)
        var log = PrayerLog(id: UUID(), prayer: .asr, dayKey: "2026-11-28", loggedAt: posted,
                            tier: .lastCall, xp: 15, jamaatUnanswered: true)
        let end = posted.addingTimeInterval(3600)
        XCTAssertEqual(NotificationManager.jamaatReminderDate(log: log, windowEnd: end, now: posted),
                       posted.addingTimeInterval(15 * 60))
        XCTAssertNil(NotificationManager.jamaatReminderDate(log: log, windowEnd: posted.addingTimeInterval(600),
                                                            now: posted), "never after the window")
        XCTAssertNil(NotificationManager.jamaatReminderDate(log: log, windowEnd: end,
                                                            now: posted.addingTimeInterval(16 * 60)),
                     "once, not again")
        log.jamaatUnanswered = nil
        XCTAssertNil(NotificationManager.jamaatReminderDate(log: log, windowEnd: end, now: posted),
                     "answered: nothing to ask")
    }

    // MARK: - Storage

    func testTheNewFieldIsInvisibleToOlderLogs() throws {
        let plain = PrayerLog(id: UUID(), prayer: .fajr, dayKey: "2026-11-28",
                              loggedAt: Date(timeIntervalSince1970: 0), tier: .onTime, xp: 30)
        let json = try XCTUnwrap(String(data: JSONEncoder().encode(plain), encoding: .utf8))
        XCTAssertFalse(json.contains("jamaatUnanswered"),
                       "an answered log encodes byte-for-byte as before, so backups don't re-upload")
        let back = try JSONDecoder().decode(PrayerLog.self, from: Data(json.utf8))
        XCTAssertNil(back.jamaatUnanswered)
    }
}
