import XCTest
@testable import SalahBuddy

/// 2026-11-27: journey backup — what a sync sends, and how a restore merges.
@MainActor
final class JourneyBackupTests: XCTestCase {

    private func log(_ prayer: Prayer, _ day: String, at seconds: TimeInterval,
                     id: UUID = UUID()) -> PrayerLog {
        PrayerLog(id: id, prayer: prayer, dayKey: day,
                  loggedAt: Date(timeIntervalSince1970: seconds), tier: .onTime, xp: 30)
    }

    // MARK: - Plan

    func testOnlyChangedLogsAreUploaded() {
        let ledger = JourneyBackup.Ledger(userID: UUID(),
                                          logDigests: ["a": "1", "b": "2"], stateDigest: "s")
        let plan = JourneyBackup.plan(ledger: ledger,
                                      logDigests: ["a": "1", "b": "changed", "c": "3"],
                                      stateDigest: "s")
        XCTAssertEqual(plan.upsertLogIDs, ["b", "c"])
        XCTAssertTrue(plan.deleteLogIDs.isEmpty)
        XCTAssertFalse(plan.uploadState)
    }

    func testOnlyLogsThisPhoneUploadedAreDeleted() {
        // "a" was uploaded from here and undone: delete it. A log this phone
        // never knew is not in the ledger, so it can never be deleted.
        let ledger = JourneyBackup.Ledger(userID: UUID(), logDigests: ["a": "1"], stateDigest: "s")
        let plan = JourneyBackup.plan(ledger: ledger, logDigests: [:], stateDigest: "s")
        XCTAssertEqual(plan.deleteLogIDs, ["a"])
    }

    func testAFreshInstallDeletesNothing() {
        let plan = JourneyBackup.plan(ledger: JourneyBackup.Ledger(), logDigests: [:], stateDigest: "s")
        XCTAssertTrue(plan.deleteLogIDs.isEmpty, "an empty phone must never empty the backup")
        XCTAssertTrue(plan.uploadState)
    }

    func testNothingChangedSendsNothing() {
        let ledger = JourneyBackup.Ledger(userID: UUID(), logDigests: ["a": "1"], stateDigest: "s")
        XCTAssertTrue(JourneyBackup.plan(ledger: ledger, logDigests: ["a": "1"], stateDigest: "s").isEmpty)
    }

    func testDigestsAreStable() throws {
        let l = log(.fajr, "2026-11-27", at: 1000)
        let a = try JourneyBackup.encoder().encode(l)
        let b = try JourneyBackup.encoder().encode(l)
        XCTAssertEqual(JourneyBackup.digest(a), JourneyBackup.digest(b))
    }

    // MARK: - Merge

    private func restored(_ logs: [PrayerLog], xp: Int = 0,
                          edit: (inout AppSettings) -> Void = { _ in }) -> JourneyBackup.Restored {
        var p = UserProfile.fresh(now: Date(timeIntervalSince1970: 0))
        p.totalXP = xp
        var s = AppSettings()
        edit(&s)
        return JourneyBackup.Restored(profile: p, settings: s, logs: logs)
    }

    func testAFreshInstallTakesTheBackupWhole() {
        let remote = restored([log(.fajr, "2026-11-26", at: 10)], xp: 900) { $0.madhab = .hanafi }
        let local = restored([], xp: 0) { $0.lastFixName = "Here"; $0.hasOnboarded = false }
        let merged = JourneyBackup.merge(local: local, remote: remote)
        XCTAssertEqual(merged.logs.count, 1)
        XCTAssertEqual(merged.profile.totalXP, 900)
        XCTAssertEqual(merged.settings.madhab, .hanafi)
        XCTAssertEqual(merged.settings.lastFixName, "Here", "where this phone is stays this phone's")
        XCTAssertFalse(merged.settings.hasOnboarded, "onboarding decides when it's done")
    }

    func testBothHistoriesAreKeptOnePerPrayer() {
        let remote = restored([log(.fajr, "2026-11-26", at: 100), log(.dhuhr, "2026-11-26", at: 200)], xp: 500)
        let local = restored([log(.fajr, "2026-11-26", at: 50), log(.asr, "2026-11-26", at: 300)], xp: 80)
        let merged = JourneyBackup.merge(local: local, remote: remote)
        XCTAssertEqual(merged.logs.map(\.prayer), [.fajr, .dhuhr, .asr])
        XCTAssertEqual(merged.logs.first?.loggedAt, Date(timeIntervalSince1970: 50), "the earlier log wins")
        XCTAssertEqual(merged.profile.totalXP, 500, "the further-along profile is kept")
    }

    func testPortableSettingsLeaveTheDeviceBehind() {
        var s = AppSettings()
        s.lastFixLatitude = 1; s.lastFixName = "Here"; s.circleMode = .real
        let p = JourneyBackup.portable(s)
        XCTAssertNil(p.lastFixLatitude)
        XCTAssertNil(p.lastFixName)
        XCTAssertEqual(p.circleMode, .demo)
    }

    func testBackupIsOnByDefaultAndOldSavesDecodeOn() throws {
        XCTAssertTrue(AppSettings().journeyBackup)
        let data = try JSONEncoder().encode(AppSettings())
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["journeyBackup"] = nil
        let back = try JSONDecoder().decode(AppSettings.self,
                                            from: JSONSerialization.data(withJSONObject: json))
        XCTAssertTrue(back.journeyBackup)
    }

    // MARK: - Invite links

    func testInviteLinksCarryTheCode() throws {
        let url = try XCTUnwrap(URL(string: AppState.inviteLink(code: "ABC234")))
        XCTAssertEqual(AppState.joinCode(from: url), "ABC234")
        XCTAssertEqual(AppState.joinCode(from: URL(string: "salahbuddy://join?code=abc234")!), "ABC234")
        XCTAssertNil(AppState.joinCode(from: URL(string: "salahbuddy://join?code=AB")!))
        XCTAssertNil(AppState.joinCode(from: URL(string: "salahbuddy://nudge?code=ABC234")!))
    }
}

/// 2026-11-27: "Say salam".
@MainActor
final class SalamTests: XCTestCase {
    func testSalamBodyIsTheWireShapeNotifyExpects() throws {
        let id = UUID()
        let json = try XCTUnwrap(String(data: JSONEncoder().encode(NotifyBody.salam(recipientID: id)), encoding: .utf8))
        XCTAssertTrue(json.contains("\"kind\":\"salam\""), json)
        XCTAssertTrue(json.contains(id.uuidString), json)
        XCTAssertFalse(json.contains("dayKey"))
    }

    func testASalamPushIsRecognised() {
        XCTAssertEqual(PushKind(userInfo: ["kind": "salam"]), .salam)
        XCTAssertEqual(CircleSyncSignal.forPush(.salam), .changed)
    }

    func testNamesReadNaturally() {
        XCTAssertEqual(Salams.names(["Amira"]), "Amira")
        XCTAssertEqual(Salams.names(["Amira", "Harun"]), "Amira and Harun")
        XCTAssertEqual(Salams.names(["A", "B", "C", "D", "E"]), "A, B and 3 others")
    }

    func testADemoMemberSendsNothing() async {
        let demo = CircleMember(id: "Mina", name: "Mina", emoji: "🌸", isYou: false)
        let outcome = await PushRegistrar.shared.salam(member: demo)
        XCTAssertEqual(outcome, .skipped(reason: PushRegistrar.simulatedMemberReason))
    }
}

/// 2026-11-27: the avatar emoji syncs; an untouched profile sends none.
@MainActor
final class AvatarEmojiTests: XCTestCase {
    func testAnOlderProfileDecodesWithNoEmoji() throws {
        let data = try JSONEncoder().encode(UserProfile.fresh(now: Date()))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["avatarEmoji"] = nil
        let back = try JSONDecoder().decode(UserProfile.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(back.avatarEmoji)
    }

    func testThePickedEmojiChangesTheSyncFingerprint() {
        let id = UUID()
        let plain = LocalIdentity(name: "Haashim")
        let moon = LocalIdentity(name: "Haashim", avatarEmoji: "🌙")
        XCTAssertNotEqual(plain.syncFingerprint(userID: id), moon.syncFingerprint(userID: id),
                          "a new emoji must count as a change to send")
    }
}
