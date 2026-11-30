import ActivityKit
import SwiftUI
import WidgetKit

/// v5 §6 — the prayer window on the Lock Screen and in the Dynamic Island.
///
/// "Asr · 2h 14m left · 3 of 5 prayed", filling in as the circle posts, ending
/// itself when the window closes. It is the same window the home-screen tile
/// draws, from the same `WidgetSnapshot` (see `LiveActivityPlanner`), which is
/// what stops one phone showing two different counts for one prayer.
///
/// **This target renders and nothing else**, exactly as it does for the tile:
/// no `GameEngine`, no Adhan, no network, no `Store`, no `AppClock`. The app
/// decides the content state; the server moves it while the app is closed. And
/// the countdown is not a timer — `Text(timerInterval:)` is a SYSTEM-rendered
/// countdown, which is the only kind a Live Activity is allowed (§4: no
/// self-driven timers) and the only kind that stays right while the process is
/// asleep.
///
/// **No photos, deliberately.** §6 caps a pushed content state at 4 KB, which
/// cannot carry a picture, and §7 forbids a widget-only photo store to smuggle
/// one through. Emoji, names, counts and tier colours — which is exactly what
/// the accessory (lock screen) family already ships, and it sidesteps the
/// consent question about faces on a locked phone entirely.
struct PrayerWindowLiveActivity: Widget {

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PrayerWindowAttributes.self) { context in
            LockScreenActivityView(attributes: context.window,
                                   state: context.state,
                                   isStale: context.isStale)
                // One palette, so the system parts (progress views, default
                // text) resolve dark too — see `ActivityTheme`.
                .environment(\.colorScheme, .dark)
                .activityBackgroundTint(ActivityTheme.ground)
                .activitySystemActionForegroundColor(ActivityTheme.ink)
                .widgetURL(postURL(context.window))
        } dynamicIsland: { context in
            let tier = ActivityTier(attributes: context.window, state: context.state,
                                    isStale: context.isStale)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Text(context.window.prayer?.emoji ?? "🕌")
                        Text(ActivityCopy.title(context.window))
                            .font(Theme.sans(16, .bold))
                            .foregroundStyle(ActivityTheme.ink)
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if let current = tier.current, !context.state.youLogged {
                        Text("+\(current.xp) XP")
                            .font(Theme.sans(16, .heavy))
                            .foregroundStyle(ActivityTheme.tier(current))
                            .padding(.trailing, 4)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        TierTrack(attributes: context.window, tier: tier)
                        HStack {
                            Text(ActivityCopy.count(context.state))
                                .font(Theme.sans(13, .semibold))
                                .foregroundStyle(ActivityTheme.inkMuted)
                            Spacer()
                            if !context.state.youLogged { PostButton(attributes: context.window) }
                        }
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                Text(context.window.prayer?.emoji ?? "🕌")
            } compactTrailing: {
                // The one number that matters at a glance: what praying now is
                // worth. A tick once you have. In the last fifteen minutes,
                // the time left instead, in the closing colour.
                if !context.state.youLogged,
                   let stage = ClosingStage.at(Date(), endsAt: context.window.endsAtDate) {
                    Text(timerInterval: Date()...context.window.endsAtDate, countsDown: true)
                        .font(Theme.sans(13, .heavy))
                        .monospacedDigit()
                        .foregroundStyle(ActivityTheme.closing(stage))
                        .frame(maxWidth: 44)
                } else if context.state.youLogged {
                    Text("✓").font(Theme.sans(13, .heavy)).foregroundStyle(ActivityTheme.accent)
                } else if let current = tier.current {
                    Text("+\(current.xp)")
                        .font(Theme.sans(13, .heavy))
                        .foregroundStyle(ActivityTheme.tier(current))
                } else {
                    Text(ActivityCopy.compactCount(context.state))
                        .font(Theme.sans(13, .semibold))
                        .foregroundStyle(ActivityTheme.accent)
                }
            } minimal: {
                Text(context.window.prayer?.emoji ?? "🕌")
            }
            .keylineTint(ActivityTheme.accent)
            .widgetURL(postURL(context.window))
        }
    }

    private func postURL(_ a: PrayerWindowAttributes) -> URL? {
        URL(string: "salahbuddy://post?prayer=\(a.prayerRaw)")
    }
}

// MARK: - Tier

/// Which XP tier the card names. Taken from the content's own `updatedAt`
/// (the moment it was drawn), never `Date()` — a Live Activity is not
/// re-rendered on a clock, so the honest instant is the one it was made at.
/// Its `staleDate` is the next boundary, and a stale card stops naming a tier.
struct ActivityTier {
    static let stages: [LogTier] = [.onTime, .prayed, .lastCall, .closeCall]
    let quarter: Int
    let boundary: Date?
    let isStale: Bool

    init(attributes: PrayerWindowAttributes, state: PrayerWindowAttributes.ContentState,
         isStale: Bool) {
        let opens = Date(timeIntervalSince1970: attributes.opensAt)
        let ends = attributes.endsAtDate
        let drawn = Date(timeIntervalSince1970: state.updatedAt)
        let span = ends.timeIntervalSince(opens)
        let q = span > 0 ? min(3, max(0, Int(drawn.timeIntervalSince(opens) / span * 4))) : 3
        quarter = q
        boundary = span > 0 ? opens.addingTimeInterval(span * Double(q + 1) / 4) : nil
        self.isStale = isStale
    }

    var current: LogTier? { isStale ? nil : Self.stages[quarter] }

    /// The tier at `instant` itself — for the closing view, which renders at a
    /// known moment (a stale date or a push) rather than whenever the content
    /// was drawn. Nil before the window opens or after it closes.
    static func live(attributes: PrayerWindowAttributes, at instant: Date) -> LogTier? {
        let opens = Date(timeIntervalSince1970: attributes.opensAt)
        let ends = attributes.endsAtDate
        let span = ends.timeIntervalSince(opens)
        guard attributes.opensAt > 0, span > 0, instant >= opens, instant < ends else { return nil }
        return stages[min(3, max(0, Int(instant.timeIntervalSince(opens) / span * 4)))]
    }
    var next: LogTier? { quarter < 3 ? Self.stages[quarter + 1] : nil }
}

// MARK: - Copy

/// The words, in one place, because three presentations say the same things at
/// three widths and a phrase that drifted between them would read as a bug.
enum ActivityCopy {

    static func title(_ attributes: PrayerWindowAttributes) -> String {
        let name = attributes.prayer?.displayName ?? "Prayer"
        // Travel mode: one card for the pair.
        guard let raw = attributes.combinedWithRaw, let partner = Prayer(rawValue: raw) else { return name }
        return "\(name) + \(partner.displayName)"
    }

    /// "1 of 3 prayed", or your own standing when there is nobody else.
    static func count(_ state: PrayerWindowAttributes.ContentState) -> String {
        if state.isSolo { return state.youLogged ? "Prayed" : "Just you" }
        return "\(state.prayedCount) of \(state.memberCount) prayed"
    }

    static func compactCount(_ state: PrayerWindowAttributes.ContentState) -> String {
        state.isSolo ? (state.youLogged ? "✓" : "–")
                     : "\(state.prayedCount)/\(state.memberCount)"
    }

    /// "Asr is ending", then "Asr is almost over" for the last five minutes.
    static func closingTitle(_ attributes: PrayerWindowAttributes, _ stage: ClosingStage) -> String {
        let name = title(attributes)
        return stage == .urgent ? "\(name) is almost over" : "\(name) is ending"
    }

    static func clock(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}

// MARK: - Lock Screen

/// The Lock Screen card (2026-11-28 redesign) — taller, and about the one
/// question it exists to answer: what is praying NOW worth, and until when.
///
///   🌙 Isha                                  closes 6:01 AM
///   +30 XP   On time · until 8:28 PM                 then +20
///   [████████|········|········|········]   (fills live)
///    +30      +20      +15      +12
///   😀 🧢 🌸   1 of 3 prayed                     [📷 Post]
///
/// The bar is `ProgressView(timerInterval:)`, drawn by the SYSTEM, so it keeps
/// filling with the app asleep — it is the part that is always true. The XP
/// line is true until its boundary, which is the content's `staleDate`; a
/// stale card swaps it for "Pray before 6:01 AM" rather than promise +30 at
/// +15. Once you've posted it says so and dismisses itself.
private struct LockScreenActivityView: View {
    let attributes: PrayerWindowAttributes
    let state: PrayerWindowAttributes.ContentState
    let isStale: Bool
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    private var tier: ActivityTier { ActivityTier(attributes: attributes, state: state, isStale: isStale) }

    // 2026-11-28, second pass: three rows, one job each — which prayer (and
    // the one action), how urgent, who's already prayed. The tier ladder and
    // "Getting late" said the same thing as "+15 XP" three times.
    /// The last fifteen minutes, decided at RENDER time (2026-11-29). The card
    /// is re-rendered exactly at 15:00 and 5:00 left because those are its
    /// stale dates (`LiveActivityPlanner.staleDate`) and the server pushes a
    /// fresh state at each (`live-start`), so `Date()` here is that moment.
    private var closing: ClosingStage? {
        state.youLogged ? nil : ClosingStage.at(Date(), endsAt: attributes.endsAtDate)
    }

    var body: some View {
        if let closing {
            closingBody(closing)
        } else {
            normalBody
        }
    }

    /// "Asr is ending · 14:59 left": the deadline is the whole card now, and
    /// the one place a seconds timer earns its keep.
    private func closingBody(_ stage: ClosingStage) -> some View {
        let color = ActivityTheme.closing(stage)
        let ends = attributes.endsAtDate
        let now = Date()
        let xp = ActivityTier.live(attributes: attributes, at: now)?.xp
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(color)
                Text(ActivityCopy.closingTitle(attributes, stage))
                    .font(Theme.sans(19, .bold))
                    .foregroundStyle(ActivityTheme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 6)
                PostButton(attributes: attributes, label: "Post now", fill: color)
            }
            HStack(alignment: .center, spacing: 12) {
                countdown(until: ends, now: now, color: color)
                VStack(alignment: .leading, spacing: 1) {
                    Text("left")
                        .font(Theme.sans(16, .bold))
                        .foregroundStyle(ActivityTheme.ink)
                    if let xp {
                        Text("+\(xp) XP")
                            .font(Theme.sans(13, .semibold))
                            .foregroundStyle(ActivityTheme.inkMuted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                Spacer(minLength: 0)
            }
            ProgressView(timerInterval: ends.addingTimeInterval(-ClosingStage.warnLead)...ends,
                         countsDown: true, label: { EmptyView() }, currentValueLabel: { EmptyView() })
                .tint(color)
            footer
        }
        // Same frame as the normal card, so nothing jumps at 15:00. No
        // outline: a stroke here traces the content, not the system's card,
        // and sat inset with a dark band around it (2026-11-29).
        .padding(.horizontal, 20)
        .padding(.vertical, 18)
        .frame(maxHeight: 160, alignment: .top)
    }

    /// The closing countdown (2026-11-29).
    ///
    /// Awake: mm:ss, ticked by the system. Its width is FIXED to fit "14:59":
    /// a live timer reserves room for the widest string it might ever draw,
    /// not the one on screen, and left to size itself it shoved "left" across
    /// the card (or past what iOS will draw at all).
    ///
    /// Dimmed (Always-On): iOS deliberately draws a seconds timer as "4:--"
    /// and refreshes it once a minute. So say minutes instead — with a
    /// system-updating format (`.offset`, iOS 18), not a string worked out
    /// here, because nothing re-renders this view while the screen is dim and
    /// a plain "4 min" would still say 4 at 1.
    @ViewBuilder
    private func countdown(until ends: Date, now: Date, color: Color) -> some View {
        if isLuminanceReduced {
            Text(.currentDate, format: .offset(to: ends, allowedFields: [.minute], sign: .never))
                .font(Theme.sans(28, .heavy))
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                // Sized per stage like the timer below: "14 minutes" / "4 minutes".
                .frame(width: ends.timeIntervalSince(now) <= ClosingStage.urgentLead ? 136 : 156,
                       alignment: .leading)
        } else {
            Text(timerInterval: now...max(now, ends), countsDown: true)
                .font(Theme.sans(38, .heavy))
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                // Under 5:00 it can never be two-digit minutes, so it stops
                // reserving room for "14:59" (that room was a gap before "left").
                .frame(width: ends.timeIntervalSince(now) <= ClosingStage.urgentLead ? 84 : 112,
                       alignment: .leading)
        }
    }

    private var normalBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if state.youLogged {
                // Just the moment — the circle line would name you.
                posted
            } else {
                hero
                DrainBar(attributes: attributes, tier: tier)
                footer
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 18)
        .frame(maxHeight: 160, alignment: .top)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(attributes.prayer?.emoji ?? "🕌")
                .font(.system(size: 18))
            // What and until when, together; the action on the right.
            Text(ActivityCopy.title(attributes))
                .font(Theme.sans(19, .bold))
                .foregroundStyle(ActivityTheme.ink)
            // In the last stretch the hero already says "Closes in …".
            if !(tier.quarter == 3 && tier.current != nil) || state.youLogged {
                Text("· closes \(ActivityCopy.clock(attributes.endsAtDate))")
                    .font(Theme.sans(14, .semibold))
                    .foregroundStyle(ActivityTheme.inkMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 6)
            if !state.youLogged { PostButton(attributes: attributes) }
        }
    }

    /// "+15 XP for 4 min" — the minutes count down on their own (a system
    /// timer). Past the boundary the content is stale and says the plain
    /// truth instead of a figure that has already dropped.
    @ViewBuilder
    private var hero: some View {
        if let current = tier.current, let boundary = tier.boundary, boundary > Date() {
            // Early on, the XP countdown is the reason to pray NOW. In the last
            // stretch the XP no longer drops — the next thing that happens is
            // the prayer closing — so the deadline leads (2026-11-28).
            if tier.quarter == 3 {
                // Last stretch: same shape as "+15 XP for 4 min", but what runs
                // out is the prayer itself. Countdown last — iOS reserves room
                // for a live timer to grow, so nothing may follow it.
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("+\(current.xp) XP")
                        .font(Theme.sans(26, .heavy))
                        .foregroundStyle(ActivityTheme.tier(current))
                    Text("closes in")
                        .font(Theme.sans(15, .semibold))
                        .foregroundStyle(ActivityTheme.inkMuted)
                    Text(boundary, style: .relative)
                        .font(Theme.sans(15, .bold))
                        .foregroundStyle(ActivityTheme.ink)
                        .monospacedDigit()
                    Spacer(minLength: 0)
                }
                .lineLimit(1)
            } else {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("+\(current.xp) XP")
                    .font(Theme.sans(26, .heavy))
                    .foregroundStyle(ActivityTheme.tier(current))
                Text("for")
                    .font(Theme.sans(15, .semibold))
                    .foregroundStyle(ActivityTheme.inkMuted)
                Text(boundary, style: .relative)
                    .font(Theme.sans(15, .bold))
                    .foregroundStyle(ActivityTheme.ink)
                    .monospacedDigit()
                Spacer(minLength: 0)
            }
            .lineLimit(1)
            }
        } else {
            Text("Pray before \(ActivityCopy.clock(attributes.endsAtDate))")
                .font(Theme.sans(22, .heavy))
                .foregroundStyle(ActivityTheme.ink)
        }
    }

    private var posted: some View {
        HStack(spacing: 10) {
            Text("✓")
                .font(Theme.sans(20, .heavy))
                .foregroundStyle(ActivityTheme.ground)
                .frame(width: 34, height: 34)
                .background(Circle().fill(ActivityTheme.accent))
            Text("Posted, alhamdulillah")
                .font(Theme.sans(20, .heavy))
                .foregroundStyle(ActivityTheme.ink)
        }
    }

    /// Who's already prayed, then when the window closes.
    private var footer: some View {
        HStack(spacing: 8) {
            if !state.faces.isEmpty {
                HStack(spacing: -5) {
                    ForEach(Array(state.faces.prefix(3).enumerated()), id: \.offset) { _, face in
                        Text(face.emoji)
                            .font(.system(size: 13))
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(ActivityTheme.accentSoft))
                            .overlay(Circle().strokeBorder(ActivityTheme.ground, lineWidth: 1.5))
                    }
                }
            }
            Text(footerLine)
                .font(Theme.sans(13, .semibold))
                .foregroundStyle(ActivityTheme.inkMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
    }

    /// Only the circle down here — the close time lives with the title.
    private var footerLine: String {
        guard let first = state.faces.first else {
            return state.isSolo ? "Just you this time" : "No one's prayed yet"
        }
        // Names while they fit in a glance; past two, the count says more
        // ("7 of 10") than whoever happened to post first.
        let friendsPrayed = state.prayedCount - (state.youLogged ? 1 : 0)
        switch friendsPrayed {
        case ...1: return "\(first.name) prayed"
        case 2 where state.faces.count >= 2: return "\(first.name) and \(state.faces[1].name) prayed"
        default: return "\(friendsPrayed) of \(max(1, state.memberCount - 1)) prayed"
        }
    }
}

/// One bar, one meaning (2026-11-28): how much time is left at the XP named
/// right above it — "+15 XP for 4 min" drains this from full to empty. No
/// ticks: four unlabelled blocks read as nothing at a glance. A stale card
/// (the stretch ended, nothing refreshed it) drains over the whole window
/// instead, under "Pray before …". System-driven either way, so it keeps
/// moving with the app asleep.
private struct DrainBar: View {
    let attributes: PrayerWindowAttributes
    let tier: ActivityTier

    private var interval: ClosedRange<Date>? {
        if tier.current != nil, let end = tier.boundary {
            let opens = Date(timeIntervalSince1970: attributes.opensAt)
            let span = attributes.endsAtDate.timeIntervalSince(opens)
            let start = opens.addingTimeInterval(span * Double(tier.quarter) / 4)
            if start < end { return start...end }
        }
        return attributes.span
    }

    var body: some View {
        if let interval {
            ProgressView(timerInterval: interval, countsDown: true) {
                EmptyView()
            } currentValueLabel: {
                EmptyView()
            }
            .progressViewStyle(.linear)
            .tint(tier.current.map { ActivityTheme.tier($0) } ?? ActivityTheme.accent)
            .frame(height: 6)
        }
    }
}

/// The four XP stages as one track that FILLS LIVE across the window, with
/// the stage values under it and the current one emphasised.
private struct TierTrack: View {
    let attributes: PrayerWindowAttributes
    let tier: ActivityTier

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                if let span = attributes.span {
                    ProgressView(timerInterval: span, countsDown: false) {
                        EmptyView()
                    } currentValueLabel: {
                        EmptyView()
                    }
                    .progressViewStyle(.linear)
                    .tint(ActivityTheme.accent)
                }
                // Quarter ticks over the bar.
                GeometryReader { geo in
                    ForEach(1..<4, id: \.self) { i in
                        Rectangle()
                            .fill(ActivityTheme.ground)
                            .frame(width: 2, height: 10)
                            .position(x: geo.size.width * CGFloat(i) / 4, y: geo.size.height / 2)
                    }
                }
            }
            .frame(height: 8)
            HStack(spacing: 0) {
                ForEach(Array(ActivityTier.stages.enumerated()), id: \.offset) { i, stage in
                    Text("+\(stage.xp)")
                        .font(Theme.sans(11, i == tier.quarter && !tier.isStale ? .heavy : .semibold))
                        .foregroundStyle(i == tier.quarter && !tier.isStale
                                         ? ActivityTheme.tier(stage) : ActivityTheme.inkMuted)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }
}

/// Opens the app straight to the camera for this prayer.
private struct PostButton: View {
    let attributes: PrayerWindowAttributes
    var label: String = "Post"
    var fill: Color = ActivityTheme.accent
    var body: some View {
        if let url = URL(string: "salahbuddy://post?prayer=\(attributes.prayerRaw)") {
            Link(destination: url) {
                Label(label, systemImage: "camera.fill")
                    .font(Theme.sans(13, .bold))
                    .foregroundStyle(ActivityTheme.ground)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(fill))
            }
        }
    }
}

// MARK: - Pieces

/// The countdown, rendered by the SYSTEM, to the MINUTE.
///
/// A system-rendered format is what keeps it moving on a Lock Screen the app
/// is not running behind — a `Date`-formatted string would freeze at the last
/// content update. But it used to be `Text(timerInterval:)`, a seconds timer,
/// and iOS dashes the seconds out on the Lock Screen whenever it is updating
/// at low frequency: the card read "29:--", which looks broken (seen on the
/// Simulator, 2026-11-26). Minute precision says the same thing a person
/// needs ("29 minutes"), is never dashed, and re-renders once a minute rather
/// than every second — which is also why a scale factor is safe here again.
///
/// The interval is clamped: a window that has already closed (a late push, a
/// clock that moved) would otherwise be an interval running backwards.
private struct CountdownText: View {
    let endsAt: Date

    var body: some View {
        let now = Date()
        if endsAt > now {
            Text(.currentDate, format: .timer(countingDownIn: now..<endsAt,
                                              showsHours: true,
                                              maxFieldCount: 2,
                                              maxPrecision: .seconds(60)))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        } else {
            Text("window closed")
        }
    }
}

/// How much of the circle has prayed. A track, not a ring, and never red at
/// zero — an empty window is a window that has not happened yet (the same rule
/// the tile draws by).
private struct CountTrack: View {
    let progress: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(ActivityTheme.divider)
                Capsule()
                    .fill(ActivityTheme.accent)
                    .frame(width: max(progress > 0 ? 6 : 0, geo.size.width * progress))
            }
        }
        .frame(height: 6)
    }
}

/// The circle as a column of faces on the Lock Screen: emoji on a tier-coloured
/// pill, the name under it, newest first. Capped by
/// `PrayerWindowAttributes.faceCap`, which the content state has already applied
/// — this only lays out what arrived.
///
/// **The name is drawn HERE and only here, and that is the point.** `Face.name`
/// crosses the wire and is counted against §6's 4 KB budget, so
/// `buildLiveActivityPush` trims whole faces oldest-first to fit — emoji chips
/// taken off somebody's Lock Screen to make room. A field that costs a face and
/// then goes undrawn is a field that should not be sent, so either it appears on
/// a surface or it leaves the content state. The Lock Screen is the surface with
/// the room: the Dynamic Island's expanded bottom region is already a count, a
/// track and this row inside a fixed height, and a second line of text per face
/// is what makes it clip.
private struct FaceStack: View {
    let faces: [PrayerWindowAttributes.Face]
    let youLogged: Bool

    var body: some View {
        if faces.isEmpty {
            Text(youLogged ? "🤲" : "")
                .font(.system(size: 22))
        } else {
            HStack(spacing: 4) {
                ForEach(Array(faces.enumerated()), id: \.offset) { _, face in
                    FaceBadge(face: face, showsName: true)
                }
            }
        }
    }
}

/// The same row, laid out for the Dynamic Island's bottom region — see
/// `FaceStack` on why the name does not come with it.
private struct FaceStrip: View {
    let faces: [PrayerWindowAttributes.Face]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(faces.enumerated()), id: \.offset) { _, face in
                FaceBadge(face: face, showsName: false)
            }
            Spacer(minLength: 0)
        }
    }
}

private struct FaceBadge: View {
    let face: PrayerWindowAttributes.Face
    let showsName: Bool

    var body: some View {
        VStack(spacing: 2) {
            Text(face.emoji)
                .font(.system(size: 17))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Capsule()
                // A tier this build has never heard of is a face with no
                // colour, not a face that is missing — `Face.logTier` answers
                // nil rather than throwing, which is the whole reason `tier`
                // crosses as a string.
                .fill(face.logTier.map { ActivityTheme.tier($0) } ?? ActivityTheme.divider)
                .frame(width: 16, height: 3)
            if showsName {
                // Scales rather than wraps, for the reason every other label on
                // these two surfaces does: the badge is 26pt wide and a name is
                // whatever somebody typed. A long one shrinks; it never widens
                // the row or pushes a fourth friend off the card.
                Text(face.name)
                    .font(Theme.sans(9, .semibold))
                    .foregroundStyle(ActivityTheme.inkMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
        }
        .frame(width: 26)
    }
}

extension ActivityViewContext where Attributes == PrayerWindowAttributes {
    /// The window the card is about NOW — one card is moved from window to
    /// window (2026-11-29), so the attributes only say where it started.
    var window: PrayerWindowAttributes { attributes.current(state) }
}
