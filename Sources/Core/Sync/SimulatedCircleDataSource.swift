import Foundation

/// v4: the demo circle behind the `CircleDataSource` seam.
///
/// This is `AppState`'s v3.9 circle code MOVED, not rewritten — the same
/// `BuddySimulator.outcome` derivation, the same "visible only once
/// `now >= loggedAt`" reveal, the same place tags. Demo mode must stay
/// byte-for-byte what it was, so `Tests/CircleSeamTests.swift` asserts every
/// answer here against `BuddySimulator` directly.
struct SimulatedCircleDataSource: CircleDataSource {

    /// The circle as the user shaped it (see `BuddySimulator.activeBuddies`).
    let buddies: [BuddySimulator.Buddy]
    /// Where the demo circle "lives" — your own schedule coordinates — so its
    /// masjid and on-the-go posts land on the map near you.
    var anchor: (latitude: Double, longitude: Double)? = nil

    var members: [CircleMember] {
        buddies.map { BuddySimulator.member(for: $0) }
    }

    var maxMembers: Int { BuddySimulator.maxFriends }

    /// Member ids are `BuddySimulator.member(for:)`'s "buddy.<name>" — resolve
    /// through it rather than rebuilding the string here.
    private func buddy(forMember id: String) -> BuddySimulator.Buddy? {
        buddies.first { BuddySimulator.member(for: $0).id == id }
    }

    // MARK: - Grid

    /// v5: the demo circle captions some posts too, from the same seed as the
    /// illustration and the place tag, so time travel reproduces it exactly.
    func caption(forMember id: String, prayer: Prayer, dayKey: String,
                 asOf now: Date) -> String? {
        guard let buddy = buddy(forMember: id) else { return nil }
        return BuddySimulator.caption(seed: BuddySimulator.seed(name: buddy.name,
                                                               dayKey: dayKey, prayer: prayer))
    }

    /// Demo spots: a handful of fixed points within ~4 km of `anchor`, one
    /// per (buddy, place kind), so the same masjid is the same pin every day.
    func spot(forMember id: String, prayer: Prayer, dayKey: String,
              window: PrayerWindow?, asOf now: Date) -> (latitude: Double, longitude: Double)? {
        guard let anchor, let buddy = buddy(forMember: id) else { return nil }
        // The SAME seed `entry` tags the post with — the pin must agree with
        // the label beside it.
        guard let window,
              case .inWindow(_, let loggedAt, let seed) =
                BuddySimulator.outcome(for: buddy, dayKey: dayKey, window: window),
              now >= loggedAt,
              let tag = BuddySimulator.placeTag(seed: seed), tag == .masjid || tag == .onTheGo
        else { return nil }
        // Pick one of three spots per buddy and kind.
        let which = Int(seed % 3)
        var hash: UInt64 = 0xcbf29ce484222325
        // A masjid is a shared public place: keyed by its name alone, so two
        // buddies at Masjid Al-Noor stand on the same pin.
        let key = tag == .masjid ? "masjid|\(which)" : "\(buddy.name)|\(tag.rawValue)|\(which)"
        for byte in key.utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x100000001b3
        }
        let dx = (Double(hash & 0xffff) / Double(0xffff) - 0.5) * 0.07
        let dy = (Double((hash >> 16) & 0xffff) / Double(0xffff) - 0.5) * 0.05
        return (((anchor.latitude + dy) * 100).rounded() / 100,
                ((anchor.longitude + dx) * 100).rounded() / 100)
    }

    /// Demo masjids behave like saved ones: an exact pin (2026-11-28).
    func spotIsPrecise(forMember id: String, prayer: Prayer, dayKey: String,
                       window: PrayerWindow?, asOf now: Date) -> Bool {
        guard let buddy = buddy(forMember: id),
              let window,
              case .inWindow(_, _, let seed) =
                BuddySimulator.outcome(for: buddy, dayKey: dayKey, window: window) else { return false }
        return BuddySimulator.placeTag(seed: seed) == .masjid
    }

    func entry(forMember id: String, prayer: Prayer, dayKey: String,
               window: PrayerWindow?, now: Date) -> (state: GridEntryState, placeLabel: String?) {
        guard let buddy = buddy(forMember: id), let window else { return (.waiting, nil) }

        switch BuddySimulator.outcome(for: buddy, dayKey: dayKey, window: window) {
        case .inWindow(let tier, let loggedAt, let seed):
            guard now >= loggedAt else { return (.waiting, nil) }
            let content: PostContent = .illustration(seed: seed)
            let tag: PlaceTag? = BuddySimulator.placeTag(seed: seed)
            let label: String? = tag.map {
                $0 == .masjid ? "\($0.emoji) \(BuddySimulator.demoMasjidName(seed: seed))"
                              : "\($0.emoji) \($0.displayName)"
            }
            return (.posted(content, tier: tier, at: loggedAt), label)
        case .qada(let at):
            if now >= at { return (.qada(at: at), nil) }
            return (.waiting, nil)
        case .missed:
            if now >= window.end { return (.missed, nil) }
            return (.waiting, nil)
        }
    }

    func cell(forMember id: String, prayer: Prayer, dayKey: String,
              window: PrayerWindow?, now: Date) -> GridCellState {
        guard let buddy = buddy(forMember: id) else { return .future }
        guard let window, now >= window.start else { return .future }

        switch BuddySimulator.outcome(for: buddy, dayKey: dayKey, window: window) {
        case .inWindow(let tier, let loggedAt, _):
            return now >= loggedAt ? .inWindow(tier) : .future
        case .qada(let at):
            return now >= at ? .qada : .future
        case .missed:
            return now >= window.end ? .missed : .future
        }
    }

    // MARK: - Week

    func weekLogs(forMember id: String, days: [(dayKey: String, schedule: DaySchedule)],
                  asOf now: Date) -> [PrayerLog] {
        guard let buddy = buddy(forMember: id) else { return [] }
        return BuddySimulator.visibleLogs(for: buddy, days: days, asOf: now)
    }

    func weeklyXP(forMember id: String, days: [(dayKey: String, schedule: DaySchedule)],
                  asOf now: Date) -> Int {
        guard let buddy = buddy(forMember: id) else { return 0 }
        return BuddySimulator.weeklyXP(for: buddy, days: days, asOf: now)
    }

    /// Simulated buddies never take a break — `BuddySimulator.outcome` has only
    /// three faces (in-window, qada, missed) and none of them is a rest day. So
    /// the empty set is the demo circle's ANSWER, not a caller shrugging: there
    /// is no excused day here for the race or the scoreboard to miss, which is
    /// the same fact `recoveryXP` reports as 0 just below.
    func excusedDayKeys(forMember id: String) -> Set<String> { [] }

    /// Simulated buddies never take a break, so they earn no dhikr/deeds XP —
    /// the demo scoreboard is prayer XP alone, exactly as in v3.9.
    func recoveryXP(forMember id: String, weekKeys: [String]) -> Int { 0 }
}
