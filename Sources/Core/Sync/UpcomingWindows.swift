import Foundation
import Supabase

/// Live Activity push-to-start (2026-11-28): the phone tells the server its
/// next ~2 days of prayer windows, so a server job can put the card on the
/// Lock Screen the minute a window opens — app closed or not.
///
/// TIMES ONLY. The server never learns where you are: the rows are a prayer,
/// its schedule day and two instants. Sent when signed in, only when the
/// list changed (a new day, a new city, a new method), and never from a
/// time-travelled clock.
@MainActor
enum UpcomingWindows {

    struct Item: Codable, Equatable {
        let day_key: String
        let prayer: String
        let opens_at: Double   // seconds since 1970, like the Live Activity wire
        let ends_at: Double
        /// Travel mode: the prayer folded into this window ("asr" under dhuhr).
        var combined_with: String? = nil
    }

    private static let lastSentKey = "upcomingWindows.lastSent"

    /// PURE: every window still open or yet to open, from now to `horizon`.
    static func items(schedules: [DaySchedule], now: Date,
                      horizon: TimeInterval = 48 * 3600) -> [Item] {
        var seen = Set<String>()
        return schedules
            .flatMap { s in s.windows.map { (s.dayKey, $0) } }
            .filter { _, w in w.end > now && w.start < now.addingTimeInterval(horizon) }
            .sorted { $0.1.start < $1.1.start }
            .compactMap { key, w in
                guard seen.insert("\(key)|\(w.prayer.rawValue)").inserted else { return nil }
                // A lead whose follow prayer is missing from this day's list
                // was combined (`DaySchedule.combinedForTravel`).
                let partner = TravelPairs.partner(of: w.prayer)
                let combined = partner.flatMap { p in
                    TravelPairs.lead(of: w.prayer) == w.prayer
                        && !schedules.contains { $0.dayKey == key && $0.window(for: p) != nil } ? p : nil
                }
                return Item(day_key: key, prayer: w.prayer.rawValue,
                            opens_at: w.start.timeIntervalSince1970.rounded(),
                            ends_at: w.end.timeIntervalSince1970.rounded(),
                            combined_with: combined?.rawValue)
            }
            .prefix(15).map { $0 }
    }

    /// Upload, if signed in, on the real clock, and changed since last time.
    static func sync(_ items: [Item]) {
        // An EMPTY list is meaningful: the countdown was switched off, and the
        // server must drop what it has so it starts nothing.
        guard CircleService.sessionUserID() != nil, AppClock.offset == 0,
              RemoteConfig.shared.isEnabled(.liveActivities),
              let data = try? JSONEncoder().encode(items) else { return }
        let fingerprint = data.base64EncodedString()
        guard UserDefaults.standard.string(forKey: lastSentKey) != fingerprint else { return }
        Task {
            do {
                let _: PostgrestResponse<Void> = try await Supa.client
                    .rpc("set_upcoming_windows", params: ["p_windows": items])
                    .execute()
                UserDefaults.standard.set(fingerprint, forKey: lastSentKey)
            } catch {
                // Offline or not deployed yet: the next refresh tries again.
            }
        }
    }

    /// The phone put the card up itself — tell the server not to push one.
    static func markStarted(dayKey: String, prayer: String) {
        guard CircleService.sessionUserID() != nil else { return }
        Task {
            let _: PostgrestResponse<Void>? = try? await Supa.client
                .rpc("mark_window_started", params: ["p_day_key": dayKey, "p_prayer": prayer])
                .execute()
        }
    }

    /// Signed out: the next sign-in must upload afresh.
    static func forget() {
        UserDefaults.standard.removeObject(forKey: lastSentKey)
    }
}
