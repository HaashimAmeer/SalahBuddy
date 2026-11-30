import Foundation

/// v5 §6 — what the Live Activity should be doing, decided from the file the
/// home screen already reads.
///
/// PURE, in the `GameEngine` sense: no clock, no ActivityKit, no singletons,
/// every input passed in. `LiveActivityController` is the effect; this is the
/// decision, and keeping them apart is what makes the whole state machine —
/// start, move, replace, end — testable without a device that can show one.
///
/// **Its input is `WidgetSnapshot`, deliberately.** The Lock Screen and the
/// home screen are two renderings of the same window, and deriving them
/// separately is how they come to disagree: the widget would say "3 of 5" while
/// the Dynamic Island said 2, on the same phone, at the same second, and
/// neither would be wrong about its own source. One derivation
/// (`WidgetSnapshotBuilder`), one file, two surfaces. It also means §7 arrives
/// for free — a reported photo, a rest day and `breakReason` are already gone
/// by the time this sees anything.
enum LiveActivityPlanner {

    /// What one running activity is, as far as this file is concerned.
    struct Running: Equatable {
        var attributes: PrayerWindowAttributes
        var state: PrayerWindowAttributes.ContentState
    }

    enum Plan: Equatable {
        /// Leave things exactly as they are.
        case none
        case start(PrayerWindowAttributes, PrayerWindowAttributes.ContentState)
        case update(PrayerWindowAttributes.ContentState)
        /// The window this activity is about is over, or the file no longer has
        /// one.
        case end
        /// 2026-11-28: you posted. Show "Posted ✓" with this final state for a
        /// moment, then go — the Lock Screen has nothing left to ask of you.
        case finish(PrayerWindowAttributes.ContentState)
        /// The window moved under an activity too old to carry it — iOS ends
        /// an activity about eight hours after it starts, so one born at Fajr
        /// cannot be Dhuhr's. Retired at once and a fresh one started: still
        /// one card on the Lock Screen, never two. (A YOUNG activity follows
        /// the window with an `.update` — 2026-11-29, one card that moves.)
        case restart(PrayerWindowAttributes, PrayerWindowAttributes.ContentState)
    }

    /// The static half: which window this activity is about. nil when the file
    /// has no window at all (no schedule yet — a first launch before any
    /// location is known, or Adhan at an extreme latitude).
    static func attributes(for snapshot: WidgetSnapshot) -> PrayerWindowAttributes? {
        guard let window = snapshot.window else { return nil }
        var a = PrayerWindowAttributes(prayer: window.prayer,
                                       dayKey: window.dayKey,
                                       endsAt: window.endsAt,
                                       opensAt: window.opensAt)
        a.combinedWithRaw = window.combinedWith?.rawValue
        return a
    }

    /// The moving half.
    ///
    /// `faces` are `WidgetSnapshot`'s posts, already newest-first and already
    /// capped — the SAME four the medium widget draws, through the same hide
    /// (§7) and the same photo setting (§9-02). The tier travels as its
    /// rawValue; the photo does not travel at all, because a 4 KB push cannot
    /// carry one and §7 forbids a second store to put one in.
    static func contentState(for snapshot: WidgetSnapshot,
                             now: Date) -> PrayerWindowAttributes.ContentState {
        let state = PrayerWindowAttributes.ContentState(
            prayedCount: snapshot.circle.prayedCount,
            memberCount: snapshot.circle.memberCount,
            youLogged: snapshot.you.logged,
            faces: snapshot.circle.posts.prefix(PrayerWindowAttributes.faceCap).map {
                PrayerWindowAttributes.Face(name: $0.name, emoji: $0.emoji, tier: $0.tier)
            },
            updatedAt: now.timeIntervalSince1970)
        // The window rides in the state so the SAME activity can be moved into
        // the next one (`PrayerWindowAttributes.current`).
        return attributes(for: snapshot).map { state.about($0) } ?? state
    }

    /// How long one activity may be carried from window to window. iOS ends a
    /// Live Activity about eight hours after it starts; past seven, the next
    /// window gets a fresh one rather than a card that dies mid-prayer.
    static let maxCarry: TimeInterval = 7 * 3600

    /// Whether `running` can still be moved into another window at `now`. Its
    /// age is measured from the FIRST window's opening — an activity never
    /// starts before that, so this over-estimates and errs towards a restart.
    static func canCarry(_ running: PrayerWindowAttributes, now: Date) -> Bool {
        running.opensAt > 0 && now.timeIntervalSince1970 - running.opensAt < maxCarry
    }

    /// Whether an activity should be on screen at this instant.
    ///
    /// **Only while the window is OPEN.** The file deliberately names the NEXT
    /// window when nothing is open (`WidgetSnapshotBuilder.window` — the tile
    /// still has to say "Dhuhr, opens 1:00 PM"), and a Live Activity for a
    /// prayer whose time has not come in is a countdown to nothing on somebody's
    /// Lock Screen for six hours. `endsAt` closes it from the other side, which
    /// is §6's "ending itself when the window closes".
    ///
    /// 2026-11-28: and only while it still has something to ask. Once you've
    /// prayed it's done (the circle is on Today), and on a break it never
    /// shows — a countdown is the wrong thing to put in front of somebody
    /// who has said they can't pray. A missed window simply closes; the next
    /// one starts when it opens.
    static func shouldRun(snapshot: WidgetSnapshot?, now: Date) -> Bool {
        guard let snapshot, let window = snapshot.window else { return false }
        guard snapshot.you.resting != true, !snapshot.you.logged else { return false }
        return now >= window.opensAt && now < window.endsAt
    }

    /// Which quarter of the window `instant` falls in (0…3) — the XP tier the
    /// Lock Screen names. A change of quarter is a reason to re-render even
    /// when nothing else moved, or the card would still promise +30 at +20.
    /// When the tier the card names stops being true — the next quarter, or
    /// the window's end. The content's `staleDate`, so a card nobody refreshed
    /// stops promising an XP figure that has already dropped.
    static func nextBoundary(after instant: Date, opensAt: Date, endsAt: Date) -> Date {
        let span = endsAt.timeIntervalSince(opensAt)
        guard span > 0 else { return endsAt }
        let q = quarter(of: instant, opensAt: opensAt, endsAt: endsAt)
        return min(endsAt, opensAt.addingTimeInterval(span * Double(q + 1) / 4))
    }

    /// The content's `staleDate` (2026-11-29): the earlier of the next XP
    /// boundary and the next closing mark (15:00 and 5:00 left). Going stale
    /// is the one re-render iOS gives a card nobody updates, so each moment
    /// the card must look different at has to be one.
    static func staleDate(after instant: Date, opensAt: Date, endsAt: Date) -> Date {
        let boundary = nextBoundary(after: instant, opensAt: opensAt, endsAt: endsAt)
        guard let mark = ClosingStage.nextMark(after: instant, endsAt: endsAt) else { return boundary }
        return min(boundary, mark)
    }

    static func quarter(of instant: Date, opensAt: Date, endsAt: Date) -> Int {
        let span = endsAt.timeIntervalSince(opensAt)
        guard span > 0 else { return 3 }
        return min(3, max(0, Int(instant.timeIntervalSince(opensAt) / span * 4)))
    }

    /// Whether two activities are about the same window. Attributes are an
    /// activity's IDENTITY — they cannot be updated — so this is what decides
    /// between `.update` and `.restart`.
    static func isSameWindow(_ left: PrayerWindowAttributes,
                             _ right: PrayerWindowAttributes) -> Bool {
        left.prayerRaw == right.prayerRaw && left.dayKey == right.dayKey
            // 2026-11-28: switching travel mode reshapes the window (Dhuhr
            // alone vs Dhuhr + Asr) — a different card, so it is restarted.
            && left.combinedWithRaw == right.combinedWithRaw
    }

    /// The whole state machine, in one pure function.
    ///
    /// - Parameters:
    ///   - snapshot: what the app just wrote (or would write) to
    ///     `widget.json`. nil is a phone with no file yet.
    ///   - running: the activity currently on screen, if any.
    ///   - now: `AppClock.now`. Time travel therefore moves the Lock Screen
    ///     exactly as it moves everything else — which is the point of the
    ///     house rule, and the reason this takes an instant rather than reading
    ///     one.
    static func plan(snapshot: WidgetSnapshot?,
                     running: Running?,
                     now: Date) -> Plan {
        // You prayed in the window this activity is about: finish it with
        // the final state rather than vanishing mid-glance.
        if let snapshot, let running, snapshot.you.logged,
           let wanted = attributes(for: snapshot),
           LiveActivityPlanner.isSameWindow(running.attributes.current(running.state), wanted) {
            return .finish(contentState(for: snapshot, now: now))
        }
        guard let snapshot, LiveActivityPlanner.shouldRun(snapshot: snapshot, now: now),
              let wanted: PrayerWindowAttributes = attributes(for: snapshot) else {
            // Nothing should be running. Ending an activity that is not there
            // is not free (it is an await into ActivityKit), so say so.
            return running == nil ? .none : .end
        }
        let state: PrayerWindowAttributes.ContentState = contentState(for: snapshot, now: now)
        guard let running else { return .start(wanted, state) }
        guard LiveActivityPlanner.isSameWindow(running.attributes.current(running.state), wanted) else {
            // One card that moves: Asr closing into Maghrib is an UPDATE of the
            // card already there, the way a scoreboard moves to the next
            // quarter. Only an activity iOS is about to retire is replaced.
            return canCarry(running.attributes, now: now)
                ? .update(state) : .restart(wanted, state)
        }
        // `updatedAt` moves on every publish and nothing renders it as a
        // difference, so it is excluded from the comparison — otherwise every
        // tasbih tap would be an ActivityKit update, and updates are the thing
        // iOS rations when it decides an app is being noisy.
        var comparable: PrayerWindowAttributes.ContentState = running.state
        comparable.updatedAt = state.updatedAt
        let opens = Date(timeIntervalSince1970: wanted.opensAt)
        let lastDrawn = Date(timeIntervalSince1970: running.state.updatedAt)
        let tierMoved = quarter(of: lastDrawn, opensAt: opens, endsAt: wanted.endsAtDate)
            != quarter(of: now, opensAt: opens, endsAt: wanted.endsAtDate)
        // 2026-11-29: crossing 15:00 or 5:00 left is a move too — a fresh
        // `updatedAt` is what carries the stale date on to the next mark.
        let stageMoved = ClosingStage.at(lastDrawn, endsAt: wanted.endsAtDate)
            != ClosingStage.at(now, endsAt: wanted.endsAtDate)
        return comparable == state && !tierMoved && !stageMoved ? .none : .update(state)
    }
}
