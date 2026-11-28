import XCTest
@testable import SalahBuddy

/// 2026-11-26: a break can start up to a few days back, and the streak those
/// days cost is given back.
@MainActor
final class BackdatedBreakTests: XCTestCase {

    private func profile(streak: Int, freezes: Int) -> UserProfile {
        var p = UserProfile.fresh(now: Date(timeIntervalSince1970: 0))
        p.streak = streak
        p.longestStreak = streak
        p.streakFreezes = freezes
        return p
    }

    // MARK: - GameEngine

    func testReconcileRecordsAResetAndUndoRestoresIt() {
        let p = GameEngine.reconcile(profile: profile(streak: 9, freezes: 0),
                                     elapsedDays: [("2026-11-24", false)])
        XCTAssertEqual(p.streak, 0)
        XCTAssertEqual(p.streakBreaks["2026-11-24"], StreakBreak(usedFreeze: false, previousStreak: 9))

        var later = p
        later.streak = 2                      // two days rebuilt since
        let back = GameEngine.undoStreakBreaks(on: later, dayKeys: ["2026-11-24"])
        XCTAssertEqual(back.streak, 11, "the wiped-out 9 comes back on top of the 2 rebuilt")
        XCTAssertNil(back.streakBreaks["2026-11-24"])
        XCTAssertEqual(back.longestStreak, 11)
    }

    func testAFreezeSpentOnAMissComesBack() {
        let p = GameEngine.reconcile(profile: profile(streak: 5, freezes: 1),
                                     elapsedDays: [("2026-11-24", false)])
        XCTAssertEqual(p.streakFreezes, 0)
        XCTAssertEqual(p.streak, 5)
        let back = GameEngine.undoStreakBreaks(on: p, dayKeys: ["2026-11-24"])
        XCTAssertEqual(back.streakFreezes, 1)
        XCTAssertEqual(back.streak, 5)
    }

    func testCompleteAndExcusedDaysRecordNothing() {
        let p = GameEngine.reconcile(profile: profile(streak: 3, freezes: 0),
                                     elapsedDays: [("2026-11-23", true), ("2026-11-24", false)],
                                     excusedDayKeys: ["2026-11-24"])
        XCTAssertTrue(p.streakBreaks.isEmpty)
        XCTAssertEqual(p.streak, 3)
    }

    func testTwoResetsUndoInEitherOrder() {
        var p = profile(streak: 6, freezes: 0)
        p = GameEngine.reconcile(profile: p, elapsedDays: [("2026-11-23", false), ("2026-11-24", false)])
        XCTAssertEqual(p.streak, 0)
        let back = GameEngine.undoStreakBreaks(on: p, dayKeys: ["2026-11-24", "2026-11-23"])
        XCTAssertEqual(back.streak, 6)
    }

    func testOnlyRecentBreaksAreKept() {
        var p = profile(streak: 0, freezes: 0)
        let days = (1...20).map { (String(format: "2026-10-%02d", $0), false) }
        p = GameEngine.reconcile(profile: p, elapsedDays: days)
        XCTAssertEqual(p.streakBreaks.count, GameEngine.streakBreakMemory)
        XCTAssertNotNil(p.streakBreaks["2026-10-20"])
        XCTAssertNil(p.streakBreaks["2026-10-01"])
    }

    func testAnOlderSaveDecodesWithNoBreaks() throws {
        let data = try JSONEncoder().encode(UserProfile.fresh(now: Date()))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["streakBreaks"] = nil
        let back = try JSONDecoder().decode(UserProfile.self,
                                            from: JSONSerialization.data(withJSONObject: json))
        XCTAssertTrue(back.streakBreaks.isEmpty)
    }

    // MARK: - AppState

    private func makeState(_ edit: (inout UserProfile) -> Void) -> AppState {
        for file in [Store.settingsFile, Store.profileFile, Store.logsFile] {
            let url: URL = Store.url(for: file)
            let original: Data? = try? Data(contentsOf: url)
            addTeardownBlock {
                if let original { try? original.write(to: url, options: .atomic) }
                else { try? FileManager.default.removeItem(at: url) }
            }
        }
        var settings = AppSettings()
        settings.useDeviceLocation = false
        settings.fixedLatitude = 47.6062
        settings.fixedLongitude = -122.3321
        settings.hasOnboarded = true
        Store.save(settings, to: Store.settingsFile)
        var p = UserProfile.fresh(now: AppClock.now.addingTimeInterval(-30 * 86_400))
        edit(&p)
        Store.save(p, to: Store.profileFile)
        Store.save([PrayerLog](), to: Store.logsFile)
        return AppState()
    }

    func testABreakStartedYesterdayExcusesThroughTodayAndRestoresTheStreak() throws {
        let probe = makeState { _ in }
        let yesterday = try XCTUnwrap(probe.breakStartDays.dropFirst().first)
        let today = probe.todayKey

        let state = makeState { p in
            p.streak = 0
            p.longestStreak = 12
            p.lastReconciledDayKey = yesterday
            p.streakBreaks[yesterday] = StreakBreak(usedFreeze: false, previousStreak: 12)
        }
        state.startBreak(from: AppState.BreakStart(dayKey: yesterday, prayer: .asr))

        XCTAssertTrue(state.isOnBreak)
        XCTAssertTrue(state.profile.excusedDayKeys.isSuperset(of: [yesterday, today]))
        XCTAssertFalse(state.isExcused(prayer: .dhuhr, dayKey: yesterday),
                       "prayers before the start stay as they were")
        XCTAssertTrue(state.isExcused(prayer: .asr, dayKey: yesterday))
        XCTAssertEqual(state.profile.streak, 12)

        // Undo puts all of it back.
        state.takeUndo()
        XCTAssertFalse(state.isOnBreak)
        XCTAssertFalse(state.profile.excusedDayKeys.contains(yesterday))
        XCTAssertEqual(state.profile.streak, 0)
        XCTAssertNotNil(state.profile.streakBreaks[yesterday])
    }

    func testBrothersCannotStartABreak() {
        let state = makeState { _ in }
        state.settings.memberKind = "brother"
        XCTAssertFalse(state.canStartBreak)
        state.settings.memberKind = "sister"
        XCTAssertTrue(state.canStartBreak)
        state.settings.memberKind = nil
        XCTAssertTrue(state.canStartBreak, "prefer not to say keeps the break")
    }

    /// 2026-11-26: "Made it up later" on a past day earns nothing, the same
    /// as "Prayed on time, forgot to log".
    func testAPastDayMakeUpEarnsNoXP() throws {
        let state = makeState { _ in }
        let yesterday = try XCTUnwrap(state.breakStartDays.dropFirst().first)
        let before = state.profile.totalXP
        state.logPastMakeUp(.fajr, dayKey: yesterday)
        let log = try XCTUnwrap(state.logs.first { $0.dayKey == yesterday && $0.prayer == .fajr })
        XCTAssertEqual(log.tier, .qada)
        XCTAssertEqual(log.xp, 0)
        XCTAssertEqual(state.profile.totalXP, before)
        XCTAssertEqual(state.lateEditXP(forDayKey: yesterday, prayer: .fajr), 0)
        XCTAssertEqual(state.lateEditXP(forDayKey: yesterday, prayer: .isha), LogTier.qada.xp,
                       "last night's Isha is still its own night")
    }

    func testBreakStartDaysGoBackThreeDays() {
        let state = makeState { _ in }
        XCTAssertEqual(state.breakStartDays.count, GameEngine.breakBackdateDays + 1)
        XCTAssertEqual(state.breakStartDays.first, state.todayKey)
    }
}
