import Foundation
import ActivityKit
import UserNotifications

/// Schedules the next 48h of local prayer notifications:
/// - at each prayer's window start: "📸 {Prayer} just came in — be the first
///   in your circle to post!" (v3.9: solo, there's no circle to be first in,
///   so the body nudges the photo itself instead)
/// - 15 minutes before a window closes (2026-11-29: was 30 — it now lands
///   with the Live Activity turning apricot), if that prayer is still unlogged:
///   "Last call for {Prayer}!"
///
/// Reads settings/profile/logs straight from `Store` (the same files
/// `AppState` persists synchronously), so it never needs a reference to app
/// state. All "now" math goes through `AppClock.now`; triggers are
/// time-interval based relative to `AppClock.now`, so debug time-travel keeps
/// the schedule internally consistent.
@MainActor
final class NotificationManager {
    static let shared = NotificationManager()
    private init() {}

    private static let idPrefix = "salahbuddy."
    private static let horizonHours: TimeInterval = 48
    private static let lastCallLeadTime: TimeInterval = 15 * 60

    // MARK: - Public API (stable surface other code calls)

    /// Recompute and schedule the next 48h of prayer notifications.
    /// Safe to call repeatedly — always clears previous requests first.
    func reschedule() {
        Task { await rescheduleAsync() }
    }

    /// Remove all pending SalahBuddy notifications.
    func cancelAll() {
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { requests in
            let ours = requests.map(\.identifier).filter { $0.hasPrefix(Self.idPrefix) }
            center.removePendingNotificationRequests(withIdentifiers: ours)
        }
    }

    // MARK: - Break reminder (v3.2)

    private static let breakReminderID = idPrefix + "breakReminder"

    /// One gentle nudge a few days into a "can't pray" break — dhikr keeps
    /// you connected, and resuming is one tap away. v3.4: copy adapts to the
    /// reason (a period nudge is softer and assumes ~10 days is normal).
    func scheduleBreakReminder(daysFromNow days: Int, reason: String? = nil) {
        let content = UNMutableNotificationContent()
        if reason == "period" {
            content.title = "Still resting? 🌸"
            content.body = "No rush at all — tap Resume whenever you're ready, and log some dhikr for a little XP meanwhile."
        } else {
            content.title = "We miss you 💜"
            content.body = "No pressure — log some dhikr for a few XP, and tap Resume whenever you're ready."
        }
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(
            timeInterval: TimeInterval(days) * 24 * 3600, repeats: false)
        let request = UNNotificationRequest(identifier: Self.breakReminderID,
                                            content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(request)
    }

    func cancelBreakReminder() {
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: [Self.breakReminderID])
    }

    /// Ask the system for notification permission. Returns true if granted.
    func requestPermission() async -> Bool {
        let center = UNUserNotificationCenter.current()
        return (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    /// Current system authorization status (lets the Settings toggle reflect
    /// reality, including the denied state).
    func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    // MARK: - Scheduling

    private func rescheduleAsync() async {
        let center = UNUserNotificationCenter.current()

        // Always start from a clean slate (only our own requests; the break
        // reminder survives reschedules — it has its own lifecycle).
        let pending = await center.pendingNotificationRequests()
        let ours = pending.map(\.identifier)
            .filter { $0.hasPrefix(Self.idPrefix) && $0 != Self.breakReminderID }
        center.removePendingNotificationRequests(withIdentifiers: ours)

        let settings = Store.load(Store.settingsFile, default: AppSettings())
        guard settings.notificationsEnabled else { return }

        // v3.2: no prayer nags during a "can't pray" break.
        let breakProfile = Store.load(Store.profileFile, default: UserProfile.fresh(now: AppClock.now))
        guard breakProfile.excusedModeSince == nil else { return }

        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else { return }

        let now = AppClock.now
        // Read once: every window in the 48h horizon is judged against the zone
        // the device is standing in NOW, which is the same zone the schedules
        // below are computed in.
        let currentOffset = AppClock.utcOffsetSeconds
        let profile = Store.load(Store.profileFile, default: UserProfile.fresh(now: now))
        let logs = Store.load(Store.logsFile, default: [PrayerLog]())
        // v3.9: solo accounts have no circle yet — derive it the same way
        // AppState.isSoloMode does, so removing every buddy counts too.
        let hasCircle = !BuddySimulator.activeBuddies(removed: profile.removedBuddyNames,
                                                      invited: profile.invitedBuddyNames,
                                                      startedSolo: profile.startedSolo).isEmpty

        let horizon = now.addingTimeInterval(Self.horizonHours * 3600)
        // 2026-11-28: when the Live Activity will start itself (push-to-start
        // needs: the setting on, iOS allowing it, and an account the server
        // can push to), it IS the "prayer came in" moment — so the plain
        // notification steps aside. Anyone else keeps the notification.
        let liveActivityCoversStart = Self.liveActivityReplacesStart(
            settingOn: settings.liveActivity,
            systemAllows: ActivityAuthorizationInfo().areActivitiesEnabled,
            signedIn: CircleService.sessionUserID() != nil)
        let coords = activeCoordinates(settings: settings)
        let calendar = Calendar.current

        // Cover the 48h horizon: today, tomorrow, and the day after (a window
        // starting just inside the horizon can live on day +2).
        for dayOffset in 0...2 {
            guard let day = calendar.date(byAdding: .day, value: dayOffset, to: now),
                  let schedule = PrayerTimeService.schedule(for: day,
                                                            latitude: coords.latitude,
                                                            longitude: coords.longitude,
                                                            method: settings.calcMethod,
                                                            madhab: settings.madhab)
            else { continue }

            for window in schedule.windows {
                // v3.6: each kind is its own toggle (design session).
                // 2026-11-28: paused after a time-zone change, until a fresh
                // fix — these would be the old place's times.
                if TravelPause.isActive { continue }
                if settings.notifyPrayerStart && !liveActivityCoversStart {
                    scheduleStart(for: window, dayKey: schedule.dayKey,
                                  now: now, horizon: horizon, streak: profile.streak,
                                  hasCircle: hasCircle, center: center)
                }
                if settings.notifyLastCall {
                    scheduleLastCall(for: window, dayKey: schedule.dayKey,
                                     now: now, horizon: horizon, logs: logs,
                                     currentOffset: currentOffset, center: center)
                }
                if settings.notifyFriendActivity {
                    scheduleFriendActivity(for: window, dayKey: schedule.dayKey,
                                           now: now, horizon: horizon, profile: profile,
                                           center: center)
                }
                // 2026-11-28: one "Prayed in jamaat?" after a quick post.
                // Part of the rebuild (not a one-off add) so the clean slate
                // above can't wipe it, and answering drops it on its own.
                for log in logs where log.prayer == window.prayer && log.dayKey == schedule.dayKey {
                    guard let fire = Self.jamaatReminderDate(log: log, windowEnd: window.end,
                                                             now: now) else { continue }
                    let content = UNMutableNotificationContent()
                    content.title = "Prayed \(window.prayer.displayName) in jamaat? 🕌"
                    content.body = "Tap to answer on your post. It can lift your XP."
                    content.sound = .default
                    add(content: content, fireDate: fire,
                        identifier: "\(Self.idPrefix)jamaat.\(log.id.uuidString)",
                        now: now, center: center)
                }
            }
        }
    }

    /// v3.6: optional "someone in your circle just posted" ping — one per
    /// prayer window (the FIRST friend to post), so it never spams.
    private func scheduleFriendActivity(for window: PrayerWindow, dayKey: String,
                                        now: Date, horizon: Date, profile: UserProfile,
                                        center: UNUserNotificationCenter) {
        let buddies = BuddySimulator.activeBuddies(removed: profile.removedBuddyNames,
                                                   invited: profile.invitedBuddyNames,
                                                   startedSolo: profile.startedSolo)
        let firstPost: (buddy: BuddySimulator.Buddy, at: Date)? = buddies
            .compactMap { buddy in
                if case .inWindow(_, let loggedAt, _) = BuddySimulator.outcome(for: buddy, dayKey: dayKey,
                                                                               window: window) {
                    return (buddy, loggedAt)
                }
                return nil
            }
            .min { $0.at < $1.at }
        guard let firstPost, firstPost.at > now, firstPost.at <= horizon else { return }

        let content = UNMutableNotificationContent()
        content.title = "\(firstPost.buddy.emoji) \(firstPost.buddy.name) just posted \(window.prayer.displayName)"
        content.body = "Your circle is filling in — jump in!"
        content.sound = .default

        add(content: content,
            fireDate: firstPost.at,
            identifier: "\(Self.idPrefix)friend.\(dayKey).\(window.prayer.rawValue)",
            now: now, center: center)
    }

    private func scheduleStart(for window: PrayerWindow, dayKey: String,
                               now: Date, horizon: Date, streak: Int,
                               hasCircle: Bool,
                               center: UNUserNotificationCenter) {
        guard window.start > now, window.start <= horizon else { return }

        // v2 copy: "📸 {Prayer} just came in — be the first in your circle to post!"
        // v3.9: solo, there's no circle to be first in — nudge the photo itself.
        let content = UNMutableNotificationContent()
        content.title = "📸 \(window.prayer.displayName) just came in"
        content.body = hasCircle ? "Be the first in your circle to post!"
                                 : "Snap your photo and log it while it's early!"
        content.sound = .default

        add(content: content,
            fireDate: window.start,
            identifier: "\(Self.idPrefix)start.\(dayKey).\(window.prayer.rawValue)",
            now: now, center: center)
    }

    private func scheduleLastCall(for window: PrayerWindow, dayKey: String,
                                  now: Date, horizon: Date, logs: [PrayerLog],
                                  currentOffset: Int,
                                  center: UNUserNotificationCenter) {
        let fireDate = window.end.addingTimeInterval(-Self.lastCallLeadTime)
        guard fireDate > now, fireDate <= horizon else { return }
        guard NotificationManager.needsLastCall(prayer: window.prayer, dayKey: dayKey,
                                                currentOffset: currentOffset, logs: logs)
        else { return }

        let content = UNMutableNotificationContent()
        content.title = "Last call for \(window.prayer.displayName)!"
        content.body = "Its window closes in 15 minutes \(window.prayer.emoji)"
        content.sound = .default

        add(content: content,
            fireDate: fireDate,
            identifier: "\(Self.idPrefix)lastcall.\(dayKey).\(window.prayer.rawValue)",
            now: now, center: center)
    }

    /// Is there still a prayer here to remind somebody about?
    ///
    /// v4 — IDENTITY, not grouping, and the distinction is the whole reason
    /// this is a named function. `window` belongs to the zone the device is
    /// standing in; a log on the same `dayKey` from a zone half a world away is
    /// a DIFFERENT prayer. A traveller who prayed Asr on Mumbai time in the air
    /// and then landed in Seattle, where Asr's window is still hours off, is
    /// being shown the camera CTA for it by `AppState.status(of:)` — and the
    /// old `prayer + dayKey` test suppressed its reminder, silencing the one
    /// prayer of the day that most needed one. See
    /// `GameEngine.isSamePrayerInstance`; a pre-v4 log has no zone and still
    /// matches, so nobody standing still sees any change.
    nonisolated static func needsLastCall(prayer: Prayer, dayKey: String,
                                          currentOffset: Int,
                                          logs: [PrayerLog]) -> Bool {
        GameEngine.loggedInstance(prayer: prayer, dayKey: dayKey,
                                  currentOffset: currentOffset, in: logs) == nil
    }

    private func add(content: UNNotificationContent, fireDate: Date,
                     identifier: String, now: Date,
                     center: UNUserNotificationCenter) {
        // Interval relative to AppClock.now so debug time-travel stays
        // self-consistent (both sides carry the same offset).
        let interval = max(1, fireDate.timeIntervalSince(now))
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
        center.add(request)
    }

    // MARK: - Helpers

    nonisolated static func liveActivityReplacesStart(settingOn: Bool, systemAllows: Bool,
                                                      signedIn: Bool) -> Bool {
        settingOn && systemAllows && signedIn
    }

    /// When the one jamaat reminder for a quick post fires: 15 minutes after
    /// it, while the question is still open and the window still is — never
    /// after the answer, never once it can't be answered.
    nonisolated static let jamaatReminderDelay: TimeInterval = 15 * 60
    nonisolated static func jamaatReminderDate(log: PrayerLog, windowEnd: Date, now: Date) -> Date? {
        guard log.jamaatUnanswered == true, log.tier.isInWindow else { return nil }
        let fire = log.loggedAt.addingTimeInterval(jamaatReminderDelay)
        return fire > now && fire < windowEnd ? fire : nil
    }

    private func activeCoordinates(settings: AppSettings) -> (latitude: Double, longitude: Double) {
        let live = LocationProvider.shared.deviceCoordinate.map { ($0.latitude, $0.longitude) }
        return settings.scheduleCoordinates(liveFix: live)
    }
}
