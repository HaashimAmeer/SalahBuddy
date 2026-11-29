import Foundation

/// After a time-zone change (2026-11-28), the prayer times on file may be the
/// place you LEFT — the phone only re-reads its location when the app runs in
/// front. Rather than push a Live Activity or ring a reminder at the old
/// city's times, both pause until a fresh location fix arrives (usually the
/// first time the app is opened after landing). A missing card is better
/// than one at the wrong time.
///
/// A flag in UserDefaults, so `NotificationManager` (which reads the stores
/// directly, off the main actor) sees the same answer as `AppState`.
/// And the other end of a trip: remembering the time zone you left, so the
/// app can notice you're back and offer to switch travel mode off.
enum TravelHome {
    private static let fromKey = "travelHome.lastChangeFrom"
    private static let atKey = "travelHome.lastChangeAt"
    private static let homeKey = "travelHome.offset"

    /// Called on every time-zone change.
    static func noteChange(from previous: Int, at now: Date) {
        UserDefaults.standard.set(previous, forKey: fromKey)
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: atKey)
    }

    /// Travel mode switched on: the zone you were in before a RECENT change
    /// (3 days) is home. A road trip with no zone change records nothing.
    static func travelStarted(now: Date) {
        let at = UserDefaults.standard.double(forKey: atKey)
        guard at > 0, now.timeIntervalSince1970 - at < 3 * 86_400,
              UserDefaults.standard.object(forKey: fromKey) != nil else {
            UserDefaults.standard.removeObject(forKey: homeKey); return
        }
        UserDefaults.standard.set(UserDefaults.standard.integer(forKey: fromKey), forKey: homeKey)
    }

    static func travelEnded() { UserDefaults.standard.removeObject(forKey: homeKey) }

    static var homeOffset: Int? {
        UserDefaults.standard.object(forKey: homeKey) == nil
            ? nil : UserDefaults.standard.integer(forKey: homeKey)
    }

    /// PURE: are you back? Near a saved Home, or in the zone you left.
    static func looksHome(nearSavedHome: Bool, currentOffset: Int, homeOffset: Int?) -> Bool {
        nearSavedHome || homeOffset == currentOffset
    }
}

enum TravelPause {
    private static let key = "travelPause.awaitingFix"

    static var isActive: Bool { UserDefaults.standard.bool(forKey: key) }
    static func begin() { UserDefaults.standard.set(true, forKey: key) }
    static func end() { UserDefaults.standard.removeObject(forKey: key) }
}
