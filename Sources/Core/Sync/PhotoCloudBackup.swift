import CloudKit
import Foundation

/// Your own prayer photos, backed up to YOUR iCloud (2026-11-27).
///
/// CloudKit's private database: the person's own iCloud storage, readable
/// only by them, costing the app nothing. One `PrayerPhoto` record per photo,
/// named by the photo's filename (unique per day + prayer), so an upload is
/// idempotent and a restore fetches exactly the names the restored logs ask
/// for. Container `iCloud.org.amacvoters.salahbuddymock` (App ID capability +
/// `SalahBuddy.entitlements`).
///
/// Rides with the journey backup: on when signed in with the toggle on, quiet
/// when iCloud is unavailable (signed out of iCloud, restricted, full) — the
/// photos simply stay on the phone and Settings says so.
@MainActor
final class PhotoCloudBackup: ObservableObject {
    static let shared = PhotoCloudBackup()
    static let containerID = "iCloud.org.amacvoters.salahbuddymock"
    static let recordType = "PrayerPhoto"
    static let ledgerFile = "photo_cloud.json"

    enum Status: Equatable { case unknown, available, noAccount, unavailable }
    @Published private(set) var status: Status = .unknown

    /// Filenames already in iCloud, so each pass uploads only new photos.
    private var uploaded: Set<String>
    private var running = false

    /// Created on first use, never at launch: a build without the iCloud
    /// entitlement (tests, a stripped profile) must not touch CloudKit at all.
    private lazy var database: CKDatabase = CKContainer(identifier: Self.containerID).privateCloudDatabase

    init() {
        uploaded = Store.load(Self.ledgerFile, default: Set<String>())
    }

    func refreshStatus() async {
        do {
            let account = try await CKContainer(identifier: Self.containerID).accountStatus()
            status = account == .available ? .available : .noAccount
        } catch {
            status = .unavailable
        }
    }

    /// Upload every photo the logs reference that iCloud doesn't have yet.
    func backUp(filenames: [String]) async {
        guard !running else { return }
        running = true
        defer { running = false }
        if status == .unknown { await refreshStatus() }
        guard status == .available else { return }

        let pending = filenames.filter { !uploaded.contains($0) }
            .filter { FileManager.default.fileExists(atPath: PhotoStore.url(for: $0).path) }
        for chunk in stride(from: 0, to: pending.count, by: 20).map({ Array(pending[$0..<min($0 + 20, pending.count)]) }) {
            let records = chunk.map { name -> CKRecord in
                let record = CKRecord(recordType: Self.recordType,
                                      recordID: CKRecord.ID(recordName: name))
                record["photo"] = CKAsset(fileURL: PhotoStore.url(for: name))
                return record
            }
            do {
                let result = try await database.modifyRecords(saving: records, deleting: [],
                                                              savePolicy: .allKeys)
                for (id, outcome) in result.saveResults {
                    if case .success = outcome { uploaded.insert(id.recordName) }
                }
                Store.save(uploaded, to: Self.ledgerFile)
            } catch {
                return   // offline / quota: next pass retries what didn't land
            }
        }
    }

    /// Bring back photos the restored logs name but this phone doesn't have.
    /// Returns how many came back.
    @discardableResult
    func restoreMissing(filenames: [String]) async -> Int {
        if status == .unknown { await refreshStatus() }
        guard status == .available else { return 0 }
        let missing = filenames.filter { !FileManager.default.fileExists(atPath: PhotoStore.url(for: $0).path) }
        var restored = 0
        for chunk in stride(from: 0, to: missing.count, by: 50).map({ Array(missing[$0..<min($0 + 50, missing.count)]) }) {
            guard let results = try? await database.records(
                for: chunk.map { CKRecord.ID(recordName: $0) }, desiredKeys: ["photo"]) else { continue }
            for (id, outcome) in results {
                guard case .success(let record) = outcome,
                      let asset = record["photo"] as? CKAsset, let url = asset.fileURL,
                      let data = try? Data(contentsOf: url) else { continue }
                if (try? data.write(to: PhotoStore.url(for: id.recordName), options: .atomic)) != nil {
                    uploaded.insert(id.recordName)
                    restored += 1
                }
            }
        }
        Store.save(uploaded, to: Self.ledgerFile)
        return restored
    }

    /// Backup switched off: remove the photos from iCloud too.
    func deleteAll() async {
        guard status == .available || status == .unknown else { return }
        let ids = uploaded.map { CKRecord.ID(recordName: $0) }
        for chunk in stride(from: 0, to: ids.count, by: 200).map({ Array(ids[$0..<min($0 + 200, ids.count)]) }) {
            _ = try? await database.modifyRecords(saving: [], deleting: chunk)
        }
        uploaded = []
        Store.delete(Self.ledgerFile)
    }
}
