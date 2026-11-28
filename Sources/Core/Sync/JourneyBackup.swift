import CryptoKit
import Foundation
import Supabase

/// Journey backup (2026-11-27): a signed-in person's own logs, progress and
/// settings, copied to `journey_state` / `journey_logs` so a reinstall or a
/// new phone gets everything back. Backend: 20261127000300_journey_backup.sql.
///
/// Three rules this file exists to keep:
///
/// - **An empty phone never overwrites a full backup.** A fresh install has no
///   logs and a brand-new profile; uploading that before the restore ran
///   would wipe the very history the restore is for. So nothing is uploaded
///   for an account until this install has CHECKED that account (`ledger
///   .userID`): either it restored, or it found no backup to restore.
/// - **Only what this phone knew is deleted remotely.** A log missing locally
///   is deleted on the server only if the ledger says this install uploaded
///   it — a log that was never here is not this install's to remove.
/// - **Scoring stays on the phone.** The rows are the app's own JSON; on
///   restore, XP and streaks come back as stored and are re-reconciled by
///   `GameEngine` the same way they always are. Circles never read these
///   tables, so nothing written here reaches anybody else's scoreboard.
@MainActor
final class JourneyBackup: ObservableObject {
    static let shared = JourneyBackup()
    static let ledgerFile = "journey_sync.json"

    /// What this install has uploaded, so each sync sends only what changed.
    struct Ledger: Codable, Equatable {
        /// The account this ledger belongs to. Nil = not checked yet.
        var userID: UUID?
        /// log id → digest of the JSON last uploaded for it.
        var logDigests: [String: String] = [:]
        var stateDigest: String?
    }

    /// Everything a restore hands back.
    struct Restored {
        var profile: UserProfile
        var settings: AppSettings
        var logs: [PrayerLog]
    }

    @Published private(set) var lastSyncedAt: Date?
    /// Set when the account has a backup this install hasn't adopted yet —
    /// the welcome-back flow restores it; nothing is uploaded meanwhile.
    @Published private(set) var awaitingRestore = false

    private(set) var ledger: Ledger
    private var pending: Task<Void, Never>?
    private var syncing = false
    var currentUserID: () -> UUID? = { CircleService.sessionUserID() }

    init(ledger: Ledger? = nil) {
        self.ledger = ledger ?? Store.load(Self.ledgerFile, default: Ledger())
    }

    // MARK: Coding

    static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]   // stable bytes → stable digests
        e.userInfo[.persistingMirror] = true
        return e
    }

    static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        d.userInfo[.persistingMirror] = true
        return d
    }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Plan (pure — the part the tests drive)

    /// What one sync would send, given the ledger and the current state.
    struct Plan: Equatable {
        var upsertLogIDs: [String] = []
        var deleteLogIDs: [String] = []
        var uploadState = false
        var isEmpty: Bool { upsertLogIDs.isEmpty && deleteLogIDs.isEmpty && !uploadState }
    }

    static func plan(ledger: Ledger, logDigests: [String: String], stateDigest: String) -> Plan {
        var plan = Plan()
        plan.upsertLogIDs = logDigests.filter { ledger.logDigests[$0.key] != $0.value }
            .map(\.key).sorted()
        // Only logs this install uploaded are this install's to delete.
        plan.deleteLogIDs = ledger.logDigests.keys.filter { logDigests[$0] == nil }.sorted()
        plan.uploadState = ledger.stateDigest != stateDigest
        return plan
    }

    // MARK: Sync

    /// Called after every local change; coalesces a burst into one upload.
    func schedule(profile: UserProfile, settings: AppSettings, logs: [PrayerLog]) {
        guard settings.journeyBackup, currentUserID() != nil else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await self?.sync(profile: profile, settings: settings, logs: logs)
        }
    }

    func sync(profile: UserProfile, settings: AppSettings, logs: [PrayerLog]) async {
        guard settings.journeyBackup, let uid = currentUserID(), !syncing else { return }
        syncing = true
        defer { syncing = false }

        // First contact with this account on this install: look before writing.
        if ledger.userID != uid {
            guard let hasBackup = try? await remoteHasBackup(uid) else { return }
            if hasBackup {
                awaitingRestore = true      // the restore adopts the account
                return
            }
            ledger = Ledger(userID: uid)
        }
        guard !awaitingRestore else { return }

        let enc = Self.encoder()
        var logData: [String: Data] = [:]
        for log in logs {
            if let d = try? enc.encode(log) { logData[log.id.uuidString] = d }
        }
        let logDigests = logData.mapValues(Self.digest)
        guard let profileData = try? enc.encode(profile),
              let settingsData = try? enc.encode(Self.portable(settings)) else { return }
        let stateDigest = Self.digest(profileData + settingsData)

        let plan = Self.plan(ledger: ledger, logDigests: logDigests, stateDigest: stateDigest)
        guard !plan.isEmpty else { return }

        do {
            let dec = JSONDecoder()
            for chunk in plan.upsertLogIDs.chunked(200) {
                let rows: [LogRow] = try chunk.compactMap { id in
                    guard let d = logData[id], let logID = UUID(uuidString: id) else { return nil }
                    return LogRow(user_id: uid, log_id: logID, data: try dec.decode(AnyJSON.self, from: d))
                }
                try await Supa.client.from("journey_logs")
                    .upsert(rows, onConflict: "user_id,log_id").execute()
                for id in chunk { ledger.logDigests[id] = logDigests[id] }
                saveLedger()
            }
            for chunk in plan.deleteLogIDs.chunked(200) {
                try await Supa.client.from("journey_logs").delete()
                    .eq("user_id", value: uid.uuidString)
                    .in("log_id", values: chunk).execute()
                for id in chunk { ledger.logDigests[id] = nil }
                saveLedger()
            }
            if plan.uploadState {
                let row = StateRow(user_id: uid,
                                   profile: try dec.decode(AnyJSON.self, from: profileData),
                                   settings: try dec.decode(AnyJSON.self, from: settingsData),
                                   schema_version: 1)
                try await Supa.client.from("journey_state")
                    .upsert(row, onConflict: "user_id").execute()
                ledger.stateDigest = stateDigest
                saveLedger()
            }
            lastSyncedAt = AppClock.now
        } catch {
            // Offline or refused: the ledger only advanced for what landed,
            // so the next sync retries exactly the rest.
        }
    }

    // MARK: Restore

    func remoteHasBackup(_ uid: UUID) async throws -> Bool {
        let rows: [UserRow] = try await Supa.client.from("journey_state")
            .select("user_id").eq("user_id", value: uid.uuidString).execute().value
        return !rows.isEmpty
    }

    /// Download the account's backup. Nil when there is none.
    func fetch() async throws -> Restored? {
        guard let uid = currentUserID() else { return nil }
        let states: [StateRowIn] = try await Supa.client.from("journey_state")
            .select("profile,settings").eq("user_id", value: uid.uuidString).execute().value
        guard let state = states.first else { return nil }

        var logs: [PrayerLog] = []
        var from = 0
        let page = 1000                       // PostgREST's default row cap
        let enc = JSONEncoder(), dec = Self.decoder()
        while true {
            let rows: [LogRowIn] = try await Supa.client.from("journey_logs")
                .select("data").eq("user_id", value: uid.uuidString)
                .order("log_id").range(from: from, to: from + page - 1).execute().value
            for row in rows {
                if let log = try? dec.decode(PrayerLog.self, from: enc.encode(row.data)) {
                    logs.append(log)
                }
            }
            if rows.count < page { break }
            from += page
        }
        guard let profile = try? dec.decode(UserProfile.self, from: enc.encode(state.profile)),
              let settings = try? dec.decode(AppSettings.self, from: enc.encode(state.settings))
        else { return nil }
        return Restored(profile: profile, settings: settings, logs: logs)
    }

    /// The restore landed (or the person chose to start fresh): this install
    /// now owns the account's backup, and the next sync uploads only changes.
    func adopt(_ restored: Restored?, profile: UserProfile, settings: AppSettings, logs: [PrayerLog]) {
        guard let uid = currentUserID() else { return }
        var next = Ledger(userID: uid)
        if restored != nil {
            // What came down is already up there — seed the ledger with it so
            // the first sync does not re-upload the whole history.
            let enc = Self.encoder()
            for log in logs {
                if let d = try? enc.encode(log) { next.logDigests[log.id.uuidString] = Self.digest(d) }
            }
        }
        ledger = next
        awaitingRestore = false
        saveLedger()
    }

    /// Backup switched off (or the account is going): remove the server copy.
    func deleteRemote() async {
        pending?.cancel()
        guard let uid = currentUserID() else { return }
        _ = try? await Supa.client.from("journey_logs").delete()
            .eq("user_id", value: uid.uuidString).execute()
        _ = try? await Supa.client.from("journey_state").delete()
            .eq("user_id", value: uid.uuidString).execute()
        ledger = Ledger()
        saveLedger()
    }

    /// Sign-out: forget which account this install had checked.
    func reset() {
        pending?.cancel()
        ledger = Ledger()
        awaitingRestore = false
        Store.delete(Self.ledgerFile)
    }

    // MARK: Merge (pure)

    /// Fold a downloaded backup into what this phone already has.
    ///
    /// The ordinary case is a fresh install — nothing local — and the backup
    /// simply wins. The rare one is somebody who used the app signed out for a
    /// while and then signs into an account that already has a backup: both
    /// histories are kept (one log per prayer per day, the earlier wins) and
    /// the further-along profile is kept. Device-only settings stay local.
    static func merge(local: Restored, remote: Restored) -> Restored {
        var settings = remote.settings
        settings.lastFixLatitude = local.settings.lastFixLatitude
        settings.lastFixLongitude = local.settings.lastFixLongitude
        settings.lastFixName = local.settings.lastFixName
        settings.circleMode = local.settings.circleMode
        // Onboarding decides when it is done (welcome back still has a step).
        settings.hasOnboarded = local.settings.hasOnboarded

        guard !local.logs.isEmpty else {
            return Restored(profile: remote.profile, settings: settings, logs: remote.logs)
        }
        var byPrayer: [String: PrayerLog] = [:]
        for log in remote.logs + local.logs {
            let key = "\(log.dayKey)|\(log.prayer.rawValue)"
            if let kept = byPrayer[key], kept.loggedAt <= log.loggedAt { continue }
            byPrayer[key] = log
        }
        let logs = byPrayer.values.sorted { $0.loggedAt < $1.loggedAt }
        let profile = remote.profile.totalXP >= local.profile.totalXP ? remote.profile : local.profile
        return Restored(profile: profile, settings: settings, logs: logs)
    }

    // MARK: Helpers

    /// Settings minus what belongs to THIS phone rather than the person:
    /// where the device last was, whether onboarding ran here, and the circle
    /// mode (which comes from the server's membership, not a backup).
    static func portable(_ s: AppSettings) -> AppSettings {
        var p = s
        p.lastFixLatitude = nil
        p.lastFixLongitude = nil
        p.lastFixName = nil
        p.circleMode = .demo
        return p
    }

    private func saveLedger() { Store.save(ledger, to: Self.ledgerFile) }

    private struct LogRow: Encodable { let user_id: UUID; let log_id: UUID; let data: AnyJSON }
    private struct LogRowIn: Decodable { let data: AnyJSON }
    private struct StateRow: Encodable {
        let user_id: UUID; let profile: AnyJSON; let settings: AnyJSON; let schema_version: Int
    }
    private struct StateRowIn: Decodable { let profile: AnyJSON; let settings: AnyJSON }
    private struct UserRow: Decodable { let user_id: UUID }
}

private extension Array {
    func chunked(_ size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}
