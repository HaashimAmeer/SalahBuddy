import Foundation
import Supabase

/// Remote config (2026-11-27): the `app_config` table, read at launch and on
/// every return to the foreground, so content and feature switches can change
/// without shipping a build.
///
/// - Readable with no session (a solo user still gets a corrected adhkar text),
///   so the table holds nothing private — see the migration.
/// - Cached as `remote_config.json`, so the last values work offline and on a
///   cold launch before the network answers.
/// - Every accessor falls back to what is compiled into the app when a key is
///   missing, malformed, or meant for a newer build. A bad row can hide a piece
///   of content; it can never break a screen.
/// - NOT for scoring: every phone scores every friend's posts itself, and a
///   value that reached phones at different moments would split the
///   scoreboard. Scoring changes ship as builds.
///
/// Keys in use (values are JSON):
///   features      {"liveActivities": false, "placesMap": false}   default true
///   announcement  {"title": "Ramadan Mubarak", "text": "🌙 Set your suhoor alarm",
///                  "until": "2027-03-20"}   title optional
///   adhkar.morning / adhkar.evening
///                 [{"id","arabic","translit","meaning","count"}]
///   good_deeds    [{"id","emoji","title","arabic"}]
@MainActor
final class RemoteConfig: ObservableObject {
    static let shared = RemoteConfig()

    /// key → the value's JSON bytes, already filtered by `min_build`.
    @Published private(set) var values: [String: Data]

    static let cacheFile = "remote_config.json"

    private var fetching = false

    init(values: [String: Data]? = nil) {
        self.values = values ?? Store.load(Self.cacheFile, default: [String: Data]())
    }

    // MARK: Fetch

    private struct Row: Decodable {
        let key: String
        let value: AnyJSON
        let min_build: Int?
    }

    /// Pull the table. Silent on failure: the cache (or the built-in values)
    /// stays in charge until the next try.
    func refresh() async {
        guard !fetching else { return }
        fetching = true
        defer { fetching = false }
        do {
            let rows: [Row] = try await Supa.client.from("app_config")
                .select("key,value,min_build")
                .execute()
                .value
            apply(rows.map { ($0.key, $0.value, $0.min_build) })
        } catch {
            // Offline, or the table isn't there yet: keep what we have.
        }
    }

    /// Separated from the network so tests can feed rows straight in.
    func apply(_ rows: [(key: String, value: AnyJSON, minBuild: Int?)]) {
        let build = Self.currentBuild
        var next: [String: Data] = [:]
        let encoder = JSONEncoder()
        for row in rows {
            if let min = row.minBuild, build < min { continue }
            if let data = try? encoder.encode(row.value) { next[row.key] = data }
        }
        guard next != values else { return }
        values = next
        Store.save(next, to: Self.cacheFile)
    }

    static var currentBuild: Int {
        Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
    }

    private func decode<T: Decodable>(_ key: String, as: T.Type) -> T? {
        guard let data = values[key] else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    // MARK: Feature switches

    enum Feature: String {
        case liveActivities
        case placesMap
    }

    /// On unless the config says otherwise — a missing row never turns
    /// anything off.
    func isEnabled(_ feature: Feature) -> Bool {
        decode("features", as: [String: Bool].self)?[feature.rawValue] ?? true
    }

    // MARK: Announcement

    struct Announcement: Decodable, Equatable {
        /// Optional bold first line ("Ramadan Mubarak").
        var title: String? = nil
        let text: String
        /// Last day to show it, "yyyy-MM-dd". Nil = until removed.
        let until: String?
    }

    func announcement(todayKey: String) -> Announcement? {
        guard let a = decode("announcement", as: Announcement.self),
              !a.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        if let until = a.until, todayKey > until { return nil }
        return a
    }

    // MARK: Beta notes

    /// `beta_notes` — one or two lines of "what's new in this build" for the
    /// TestFlight Beta card: {"text": "…", "min_build": …} or a bare string.
    func betaNotes() -> String? {
        if let s = decode("beta_notes", as: String.self) { return s.nonEmpty }
        struct Notes: Decodable { let text: String }
        return decode("beta_notes", as: Notes.self)?.text.nonEmpty
    }

    // MARK: Content

    private struct DhikrRow: Decodable {
        let id: String
        let arabic: String?
        let translit: String
        let meaning: String
        let count: Int
    }

    /// The set's items from config, or the built-in ones. An empty or
    /// malformed list falls back too — an adhkar card with nothing in it is
    /// never what was meant.
    func adhkar(_ set: AdhkarSet) -> [Dhikr] {
        let key = set == .morning ? "adhkar.morning" : "adhkar.evening"
        guard let rows = decode(key, as: [DhikrRow].self),
              !rows.isEmpty, rows.allSatisfy({ $0.count > 0 && !$0.id.isEmpty }) else {
            return set.items
        }
        return rows.map { Dhikr(id: $0.id, arabic: $0.arabic, translit: $0.translit,
                                meaning: $0.meaning, count: $0.count) }
    }

    private struct DeedRow: Decodable {
        let id: String
        let emoji: String
        let title: String
        let arabic: String?
    }

    func goodDeeds() -> [GoodDeed] {
        guard let rows = decode("good_deeds", as: [DeedRow].self),
              !rows.isEmpty, rows.allSatisfy({ !$0.id.isEmpty }) else {
            return Recharge.goodDeeds
        }
        return rows.map { GoodDeed(id: $0.id, emoji: $0.emoji, title: $0.title, arabic: $0.arabic) }
    }
}

private extension String {
    var nonEmpty: String? {
        let t = trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}
