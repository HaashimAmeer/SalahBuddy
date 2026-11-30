import Foundation

/// The last fifteen minutes of a prayer window, on the Live Activity
/// (2026-11-29): an apricot mm:ss countdown from 15:00, terracotta from 5:00.
///
/// Shared because three places must agree on the same two moments:
/// - the widget, which decides at render time which stage it is drawing,
/// - the app, which makes those moments the card's `staleDate` so iOS
///   re-renders it exactly then (`LiveActivityPlanner.staleDate`),
/// - the server (`_shared/liveactivity.ts`, `CLOSING_WARN_SECONDS` /
///   `CLOSING_URGENT_SECONDS`), which pushes a fresh state at each one so a
///   card nobody refreshed since the window opened still changes colour.
///
/// Pure: no clock of its own, every instant passed in.
enum ClosingStage: Equatable {
    case warning
    case urgent

    static let warnLead: TimeInterval = 15 * 60
    static let urgentLead: TimeInterval = 5 * 60

    /// The stage at `now`, or nil outside the last fifteen minutes (and once
    /// the window has closed).
    static func at(_ now: Date, endsAt: Date) -> ClosingStage? {
        let left = endsAt.timeIntervalSince(now)
        guard left > 0 else { return nil }
        if left <= urgentLead { return .urgent }
        if left <= warnLead { return .warning }
        return nil
    }

    /// The next moment after `now` at which the stage changes, if any.
    static func nextMark(after now: Date, endsAt: Date) -> Date? {
        [endsAt.addingTimeInterval(-warnLead), endsAt.addingTimeInterval(-urgentLead)]
            .first { $0 > now }
    }
}
