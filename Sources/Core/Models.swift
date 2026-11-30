import Foundation

// MARK: - Prayer

enum Prayer: String, CaseIterable, Codable, Identifiable {
    case fajr, dhuhr, asr, maghrib, isha

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .fajr: return "Fajr"
        case .dhuhr: return "Dhuhr"
        case .asr: return "Asr"
        case .maghrib: return "Maghrib"
        case .isha: return "Isha"
        }
    }

    var symbolName: String {
        switch self {
        case .fajr: return "sunrise.fill"
        case .dhuhr: return "sun.max.fill"
        case .asr: return "sun.min.fill"
        case .maghrib: return "sunset.fill"
        case .isha: return "moon.stars.fill"
        }
    }

    var emoji: String {
        switch self {
        case .fajr: return "🌅"
        case .dhuhr: return "☀️"
        case .asr: return "🌤"
        case .maghrib: return "🌇"
        case .isha: return "🌙"
        }
    }
}

// MARK: - Log tier

/// v3.2: window split into QUARTERS (was thirds) — a steeper early-bird curve
/// so there's always a real pull to pray sooner. Old logs keep their stored
/// xp and old tier rawValues still decode.
enum LogTier: String, Codable {
    case onTime, prayed, lastCall, closeCall, qada
    /// v5: "I prayed it in its time and forgot to log it." Not a make-up (that
    /// is `.qada`): it earns nothing, carries no photo or caption, and counts
    /// as done. The server enforces the bareness (`posts_forgot_is_bare`).
    case forgot

    var xp: Int {
        switch self {
        case .onTime: return 30    // 1st quarter
        case .prayed: return 20    // 2nd quarter
        case .lastCall: return 15  // 3rd quarter
        case .closeCall: return 12 // 4th quarter — still beats making up later
        case .qada: return 5       // v3.7 (design session): dropped from 10 so a
                                   // make-up clearly trails any in-window log.
                                   // Old logs keep their stored xp.
        case .forgot: return 0     // v5: record-keeping only — the incentive
                                   // stays on logging as you pray.
        }
    }

    var label: String {
        switch self {
        case .onTime: return "On time! ⚡"
        case .prayed: return "Prayed"
        case .lastCall: return "Getting late"
        case .closeCall: return "Just made it"
        case .qada: return "Made up (Qada)"
        case .forgot: return "Prayed · logged later"
        }
    }

    /// Logged within the window — i.e. while it was open, with a photo. A
    /// forgotten log was PRAYED in time but LOGGED after, so it is not.
    var isInWindow: Bool { self != .qada && self != .forgot }

    /// v5: tolerant on purpose. Until this, an unknown rawValue threw — and
    /// one post with a tier this build has never heard of failed the WHOLE
    /// `[RemotePost]` decode, so a single newer phone in a circle stopped every
    /// older phone's pull. An unknown tier is read as `.forgot`: it counts as
    /// done and is worth nothing, which never invents XP for anybody.
    init(from decoder: Decoder) throws {
        let raw: String = try decoder.singleValueContainer().decode(String.self)
        self = LogTier(rawValue: raw) ?? .forgot
    }
}

// MARK: - Schedule

struct PrayerWindow {
    let prayer: Prayer
    let start: Date
    let end: Date
}

struct DaySchedule {
    let dayKey: String
    let dayStart: Date
    let windows: [PrayerWindow]

    func window(for prayer: Prayer) -> PrayerWindow? {
        windows.first { $0.prayer == prayer }
    }

    /// 2026-11-28 — the day as a TRAVELLER prays it (jam'): Dhuhr's window
    /// runs to Asr's end and Asr is folded into it; the same for Maghrib and
    /// Isha. What the Live Activity, the widget and the server's push-to-start
    /// see in travel mode, so none of them announce Asr on its own.
    func combinedForTravel() -> DaySchedule {
        var out: [PrayerWindow] = []
        for w in windows {
            if let follow = TravelPairs.partner(of: w.prayer), TravelPairs.lead(of: w.prayer) == w.prayer,
               let fw = window(for: follow) {
                out.append(PrayerWindow(prayer: w.prayer, start: w.start, end: max(w.end, fw.end)))
            } else if TravelPairs.lead(of: w.prayer) != w.prayer, window(for: TravelPairs.lead(of: w.prayer)) != nil {
                continue   // the follow prayer lives inside its lead's window
            } else {
                out.append(w)
            }
        }
        return DaySchedule(dayKey: dayKey, dayStart: dayStart, windows: out)
    }
}

// MARK: - Logs

/// Where a prayer happened — one optional tap at post time, never required.
enum PlaceTag: String, Codable, CaseIterable, Identifiable {
    case home, masjid, work, onTheGo

    var id: String { rawValue }
    var emoji: String {
        switch self {
        case .home: return "🏠"
        case .masjid: return "🕌"
        case .work: return "💼"
        case .onTheGo: return "📍"
        }
    }
    /// A SAVED "other" spot is a pin you put down (📌); the plain On the go
    /// tag is wherever you happen to be (📍). Same tag on the wire — this is
    /// only how the chips tell the two apart (2026-11-27).
    static let savedSpotEmoji = "📌"

    var displayName: String {
        switch self {
        case .home: return "Home"
        case .masjid: return "Masjid"
        case .work: return "Work"
        case .onTheGo: return "On the go"
        }
    }
}

struct PrayerLog: Codable, Identifiable, Equatable {
    var id: UUID
    var prayer: Prayer
    var dayKey: String          // "yyyy-MM-dd" local — the SCHEDULE day the window belongs to
    var loggedAt: Date
    var tier: LogTier
    var xp: Int
    var photoFilename: String?  // v2: in-window photo proof (nil for qada / v1 logs)
    var jamaat: Bool            // v2: prayed in congregation (+5 XP, tracked for challenges)
    var placeTag: PlaceTag?     // v3: optional "where I prayed" tag
    var placeName: String?      // v3: reverse-geocoded name when tagged .onTheGo
    /// v5: one short line under the photo. Stored as typed; `normalizedCaption`
    /// is applied where it goes on the wire, so the server's shape check
    /// (posts_caption_shape) can never wedge the outbox.
    var caption: String?
    /// v4: the device's UTC offset in SECONDS when this was logged.
    ///
    /// `dayKey` is a local-time string, so "2026-08-22" means one thing in
    /// Seattle and another in Mumbai and nothing on the log says which. This
    /// is the missing half, and it is what makes a prayer's IDENTITY
    /// `(prayer, dayKey, zone)` rather than `(prayer, dayKey)` — see
    /// `GameEngine.isSamePrayerInstance`. Scoring is untouched: `dayKey` alone
    /// still groups a day, so a six-prayer travel day is one complete day.
    ///
    /// nil for every log written before v4, and honestly so — a log written
    /// without it can never be told which zone it belonged to, so identity
    /// reads nil as "matches anything" and old data can never gain a
    /// duplicate.
    var utcOffset: Int?
    /// 2026-11-27: where it was prayed — the tagged saved place's coordinates,
    /// else the device's at post time. EXACT, and on this device only: the
    /// wire gets a copy rounded to ~1 km, and only for a masjid or an on-the-go
    /// spot (`RemotePost.from(log:)`, enforced again by the posts table). A
    /// friend's post decoded from the wire carries that rounded copy.
    var latitude: Double?
    var longitude: Double?
    /// 2026-11-28 ("post now, details later"): true when the post went out
    /// without the jamaat question answered, so Today asks it once afterwards.
    /// nil means answered (or a log from before this existed) — and nil is
    /// never encoded, so older logs' bytes (and backup digests) don't move.
    /// Local only: the wire carries `jamaat`, never whether it was asked.
    var jamaatUnanswered: Bool?
    /// 2026-11-28: `latitude`/`longitude` are a SAVED public place's own pin —
    /// a masjid, or a spot you saved and named — so friends may see it
    /// exactly. nil/false: a phone fix or an unnamed tag, shared ~1 km at
    /// most. Never encoded when nil, like `jamaatUnanswered`.
    var placePrecise: Bool?

    init(id: UUID, prayer: Prayer, dayKey: String, loggedAt: Date, tier: LogTier, xp: Int,
         photoFilename: String? = nil, jamaat: Bool = false,
         placeTag: PlaceTag? = nil, placeName: String? = nil,
         utcOffset: Int? = nil, caption: String? = nil,
         latitude: Double? = nil, longitude: Double? = nil,
         jamaatUnanswered: Bool? = nil, placePrecise: Bool? = nil) {
        self.id = id
        self.prayer = prayer
        self.dayKey = dayKey
        self.loggedAt = loggedAt
        self.tier = tier
        self.xp = xp
        self.photoFilename = photoFilename
        self.jamaat = jamaat
        self.placeTag = placeTag
        self.placeName = placeName
        self.utcOffset = utcOffset
        self.caption = caption
        self.latitude = latitude
        self.longitude = longitude
        self.jamaatUnanswered = jamaatUnanswered
        self.placePrecise = placePrecise
    }

    /// The server's caption limit, in Unicode SCALARS — Postgres' `char_length`
    /// counts code points, and one family emoji is one `Character` but seven.
    static let captionMaxScalars: Int = 140

    /// A caption the server will accept, or nil. Control characters (newlines
    /// included) become spaces, runs of whitespace collapse, the ends are
    /// trimmed, and an over-long caption is cut at a Character boundary that
    /// fits — never mid-emoji.
    static func normalizedCaption(_ raw: String?) -> String? {
        guard let raw else { return nil }
        // `.control` (Cc) only — what Postgres' [[:cntrl:]] means. Foundation's
        // `controlCharacters` also holds Cf, which includes the zero-width
        // joiner, and would shatter 👨‍👩‍👧‍👦 into four emoji.
        let spaced: String = String(String.UnicodeScalarView(raw.unicodeScalars.map {
            $0.properties.generalCategory == .control ? " " : $0
        }))
        let words: [Substring] = spaced.split(whereSeparator: { $0.isWhitespace })
        var out: String = words.joined(separator: " ")
        while out.unicodeScalars.count > captionMaxScalars { out.removeLast() }
        out = out.trimmingCharacters(in: .whitespaces)
        return out.isEmpty ? nil : out
    }

    // Migration-safe decoding: v1/v2 logs (missing newer fields) must keep decoding.
    private enum CodingKeys: String, CodingKey {
        case id, prayer, dayKey, loggedAt, tier, xp, photoFilename, jamaat, placeTag, placeName
        case utcOffset, caption
        case latitude, longitude
        case jamaatUnanswered, placePrecise
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        prayer = try c.decode(Prayer.self, forKey: .prayer)
        dayKey = try c.decode(String.self, forKey: .dayKey)
        loggedAt = try c.decode(Date.self, forKey: .loggedAt)
        tier = try c.decode(LogTier.self, forKey: .tier)
        xp = try c.decode(Int.self, forKey: .xp)
        photoFilename = try c.decodeIfPresent(String.self, forKey: .photoFilename)
        jamaat = try c.decodeIfPresent(Bool.self, forKey: .jamaat) ?? false
        placeTag = try c.decodeIfPresent(PlaceTag.self, forKey: .placeTag)
        placeName = try c.decodeIfPresent(String.self, forKey: .placeName)
        utcOffset = try c.decodeIfPresent(Int.self, forKey: .utcOffset)
        caption = (try? c.decodeIfPresent(String.self, forKey: .caption)) ?? nil
        latitude = (try? c.decodeIfPresent(Double.self, forKey: .latitude)) ?? nil
        longitude = (try? c.decodeIfPresent(Double.self, forKey: .longitude)) ?? nil
        jamaatUnanswered = (try? c.decodeIfPresent(Bool.self, forKey: .jamaatUnanswered)) ?? nil
        placePrecise = (try? c.decodeIfPresent(Bool.self, forKey: .placePrecise)) ?? nil
    }
}

/// v4: "you appear to have travelled" — raised once per crossing by
/// `AppState.noteTimeZoneIfChanged`, rendered by the Today banner.
struct TravelNotice: Equatable, Identifiable {
    /// The device's new UTC offset in seconds. Carried so the banner can say
    /// something concrete rather than gesturing at "somewhere else".
    let offsetSeconds: Int
    var id: Int { offsetSeconds }
}

// MARK: - Profile

struct UserProfile: Codable {
    var name: String
    var totalXP: Int
    var streak: Int
    var longestStreak: Int
    var streakFreezes: Int
    var lastStreakDayKey: String?
    var lastReconciledDayKey: String?
    var earnedBadges: [String: Date]
    var perfectDayCount: Int
    var joinedAt: Date
    var excusedDayKeys: Set<String>            // v2: days marked "Can't pray today"
    var challengeCompletions: [String: Date]   // v2: challenge id (or "id|weekKey") → completion date
    var excusedModeSince: String?              // v3.2: dayKey the "can't pray" break started (nil = not on a break)
    var dhikrByDay: [String: Int]              // v3.2: dayKey → dhikr count (taps), unlimited
    var customChallenges: [CustomChallenge]    // v3.2: group challenges the circle created
    var breakReason: String?                   // v3.4: "period" / "illness" / "other" — tailors break copy
    var recoveryXPByDay: [String: Int]         // v3.5: XP earned from dhikr+deeds per day (enforces soft cap)
    var deedsByDay: [String: [String]]         // v3.5: completed good-deed ids per day
    // v3.6 (design session Jun 11):
    var avatarFilename: String?                // profile photo (PhotoStore)
    var removedBuddyNames: [String]            // circle members removed by the user
    var invitedBuddyNames: [String]            // demo invites that "accepted" (from the invitable pool)
    var pendingNewMemberName: String?          // shows the "X just joined!" celebration once
    var partialExcuseStart: [String: Prayer]   // dayKey → first EXCUSED prayer that day (break started mid-day)
    var partialExcuseEnd: [String: Prayer]     // dayKey → first prayer that COUNTS again (resumed mid-day)
    /// v3.9 (solo-first): this account onboarded as an INDIVIDUAL — the circle
    /// starts empty and is built one invite at a time. False for every profile
    /// saved before v3.9, so existing users keep the 8-buddy demo circle.
    var startedSolo: Bool
    /// v3.9: weekKey whose group awards a mid-week removal voided. Shrinking the
    /// circle makes every group target easier, and for solo accounts the removal
    /// is free to undo — so a removal costs this week's group challenges.
    var groupAwardsFrozenWeek: String?
    /// v4: the UTC offset (seconds) this device last saw, so a change can be
    /// noticed. nil until the first observation.
    var lastSeenUTCOffset: Int?
    /// v4: days during which the device crossed a significant number of
    /// timezones. The streak walk skips them exactly as it skips excused days.
    ///
    /// Flying Seattle → Mumbai makes a local day roughly twelve hours shorter;
    /// the prayers you logged before boarding carry the departure zone's
    /// dayKey, and that day can never reach five. Breaking a streak for it
    /// punishes someone for being on a plane. This is not an excuse in the §3
    /// sense — nothing is disclosed and nothing syncs — it is the reconcile
    /// walk declining to judge a day that was not a whole day.
    var travelDayKeys: Set<String>
    /// v4.1: the dayKey whose streak increment ACTUALLY banked a freeze — the
    /// receipt undo needs and cannot reconstruct.
    ///
    /// Freezes cap at 2, so "every 7th day earns one" is not the same statement
    /// as "this 7th day earned one": a day-21 increment for somebody already
    /// holding two banks nothing. Afterwards the two profiles are identical
    /// (streak 21, two freezes), so no pure function of the profile can tell
    /// them apart, and undo used to guess — spending a freeze earned two weeks
    /// earlier. Paired with `lastStreakDayKey`; nil means the last increment
    /// banked nothing (and, for a pre-v4.1 save, that undo declines to guess).
    var lastStreakFreezeDayKey: String?
    /// v5 (mockup): your own photos starred in Memories, by `PhotoStore`
    /// filename, newest star first. Device-only — it never syncs.
    var starredPhotos: [String]
    /// 2026-11-26: why a prayer was made up, keyed by the log's id. PRIVATE —
    /// like `breakReason` it never leaves the device: `RemotePost.from(log:)`
    /// builds the wire row from named fields only, and this lives on the
    /// profile, not the log, so there is no path for it to travel.
    var missReasons: [String: MissReason] = [:]
    /// The person's own words when they picked "Something else". Same rules:
    /// on this device only, keyed by log id.
    var missNotes: [String: String] = [:]
    /// 2026-11-26: morning/evening adhkar progress — dayKey → item id → count.
    var adhkarByDay: [String: [String: Int]] = [:]
    /// 2026-11-26: what each recently reconciled MISSED day did to the streak
    /// (spent a freeze, or reset it from N). Kept for the last couple of
    /// weeks so a break started retroactively can give back exactly that —
    /// see `GameEngine.undoStreakBreaks`.
    var streakBreaks: [String: StreakBreak] = [:]
    /// 2026-11-27: the emoji your circle sees beside your name (synced to
    /// `profiles.avatar_emoji`). Nil = the default 😄.
    var avatarEmoji: String? = nil

    init(name: String, totalXP: Int, streak: Int, longestStreak: Int, streakFreezes: Int,
         lastStreakDayKey: String?, lastReconciledDayKey: String?, earnedBadges: [String: Date],
         perfectDayCount: Int, joinedAt: Date,
         excusedDayKeys: Set<String> = [], challengeCompletions: [String: Date] = [:],
         excusedModeSince: String? = nil, dhikrByDay: [String: Int] = [:],
         customChallenges: [CustomChallenge] = [], breakReason: String? = nil,
         recoveryXPByDay: [String: Int] = [:], deedsByDay: [String: [String]] = [:],
         avatarFilename: String? = nil, removedBuddyNames: [String] = [],
         invitedBuddyNames: [String] = [], pendingNewMemberName: String? = nil,
         partialExcuseStart: [String: Prayer] = [:], partialExcuseEnd: [String: Prayer] = [:],
         startedSolo: Bool = false, groupAwardsFrozenWeek: String? = nil,
         lastSeenUTCOffset: Int? = nil, travelDayKeys: Set<String> = [],
         lastStreakFreezeDayKey: String? = nil, starredPhotos: [String] = []) {
        self.name = name
        self.totalXP = totalXP
        self.streak = streak
        self.longestStreak = longestStreak
        self.streakFreezes = streakFreezes
        self.lastStreakDayKey = lastStreakDayKey
        self.lastReconciledDayKey = lastReconciledDayKey
        self.earnedBadges = earnedBadges
        self.perfectDayCount = perfectDayCount
        self.joinedAt = joinedAt
        self.excusedDayKeys = excusedDayKeys
        self.challengeCompletions = challengeCompletions
        self.excusedModeSince = excusedModeSince
        self.dhikrByDay = dhikrByDay
        self.customChallenges = customChallenges
        self.breakReason = breakReason
        self.recoveryXPByDay = recoveryXPByDay
        self.deedsByDay = deedsByDay
        self.avatarFilename = avatarFilename
        self.removedBuddyNames = removedBuddyNames
        self.invitedBuddyNames = invitedBuddyNames
        self.pendingNewMemberName = pendingNewMemberName
        self.partialExcuseStart = partialExcuseStart
        self.partialExcuseEnd = partialExcuseEnd
        self.startedSolo = startedSolo
        self.groupAwardsFrozenWeek = groupAwardsFrozenWeek
        self.lastSeenUTCOffset = lastSeenUTCOffset
        self.travelDayKeys = travelDayKeys
        self.lastStreakFreezeDayKey = lastStreakFreezeDayKey
        self.starredPhotos = starredPhotos
    }

    // Migration-safe decoding: v1 profiles lack the v2 fields.
    private enum CodingKeys: String, CodingKey {
        case name, totalXP, streak, longestStreak, streakFreezes
        case lastStreakDayKey, lastReconciledDayKey, earnedBadges, perfectDayCount, joinedAt
        case excusedDayKeys, challengeCompletions
        case excusedModeSince, dhikrByDay, customChallenges, breakReason
        case recoveryXPByDay, deedsByDay
        case avatarFilename, removedBuddyNames, invitedBuddyNames, pendingNewMemberName
        case partialExcuseStart, partialExcuseEnd
        case startedSolo, groupAwardsFrozenWeek
        case lastSeenUTCOffset, travelDayKeys
        case lastStreakFreezeDayKey
        case starredPhotos
        case missReasons, missNotes, adhkarByDay
        case streakBreaks
        case avatarEmoji
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        totalXP = try c.decode(Int.self, forKey: .totalXP)
        streak = try c.decode(Int.self, forKey: .streak)
        longestStreak = try c.decode(Int.self, forKey: .longestStreak)
        streakFreezes = try c.decode(Int.self, forKey: .streakFreezes)
        lastStreakDayKey = try c.decodeIfPresent(String.self, forKey: .lastStreakDayKey)
        lastReconciledDayKey = try c.decodeIfPresent(String.self, forKey: .lastReconciledDayKey)
        earnedBadges = try c.decode([String: Date].self, forKey: .earnedBadges)
        perfectDayCount = try c.decode(Int.self, forKey: .perfectDayCount)
        joinedAt = try c.decode(Date.self, forKey: .joinedAt)
        excusedDayKeys = (try? c.decodeIfPresent(Set<String>.self, forKey: .excusedDayKeys)) ?? []
        challengeCompletions = (try? c.decodeIfPresent([String: Date].self, forKey: .challengeCompletions)) ?? [:]
        excusedModeSince = (try? c.decodeIfPresent(String.self, forKey: .excusedModeSince)) ?? nil
        dhikrByDay = (try? c.decodeIfPresent([String: Int].self, forKey: .dhikrByDay)) ?? [:]
        customChallenges = (try? c.decodeIfPresent([CustomChallenge].self, forKey: .customChallenges)) ?? []
        breakReason = (try? c.decodeIfPresent(String.self, forKey: .breakReason)) ?? nil
        recoveryXPByDay = (try? c.decodeIfPresent([String: Int].self, forKey: .recoveryXPByDay)) ?? [:]
        deedsByDay = (try? c.decodeIfPresent([String: [String]].self, forKey: .deedsByDay)) ?? [:]
        avatarFilename = (try? c.decodeIfPresent(String.self, forKey: .avatarFilename)) ?? nil
        removedBuddyNames = (try? c.decodeIfPresent([String].self, forKey: .removedBuddyNames)) ?? []
        invitedBuddyNames = (try? c.decodeIfPresent([String].self, forKey: .invitedBuddyNames)) ?? []
        pendingNewMemberName = (try? c.decodeIfPresent(String.self, forKey: .pendingNewMemberName)) ?? nil
        partialExcuseStart = (try? c.decodeIfPresent([String: Prayer].self, forKey: .partialExcuseStart)) ?? [:]
        partialExcuseEnd = (try? c.decodeIfPresent([String: Prayer].self, forKey: .partialExcuseEnd)) ?? [:]
        // v3.9: absent → false, so a pre-v3.9 save keeps its 8-buddy circle.
        startedSolo = (try? c.decodeIfPresent(Bool.self, forKey: .startedSolo)) ?? false
        groupAwardsFrozenWeek = (try? c.decodeIfPresent(String.self, forKey: .groupAwardsFrozenWeek)) ?? nil
        lastSeenUTCOffset = (try? c.decodeIfPresent(Int.self, forKey: .lastSeenUTCOffset)) ?? nil
        travelDayKeys = (try? c.decodeIfPresent(Set<String>.self, forKey: .travelDayKeys)) ?? []
        // v4.1: absent → nil, i.e. "the last increment banked nothing". A save
        // written before this field existed loses the receipt for one pending
        // undo, and the default errs the safe way round: undo may decline to
        // take back a freeze it granted, but can never take one it did not.
        lastStreakFreezeDayKey = (try? c.decodeIfPresent(String.self, forKey: .lastStreakFreezeDayKey)) ?? nil
        // v5: absent → nothing starred.
        starredPhotos = (try? c.decodeIfPresent([String].self, forKey: .starredPhotos)) ?? []
        // Absent → none recorded.
        missReasons = (try? c.decodeIfPresent([String: MissReason].self, forKey: .missReasons)) ?? [:]
        missNotes = (try? c.decodeIfPresent([String: String].self, forKey: .missNotes)) ?? [:]
        adhkarByDay = (try? c.decodeIfPresent([String: [String: Int]].self, forKey: .adhkarByDay)) ?? [:]
        streakBreaks = (try? c.decodeIfPresent([String: StreakBreak].self, forKey: .streakBreaks)) ?? [:]
        avatarEmoji = (try? c.decodeIfPresent(String.self, forKey: .avatarEmoji)) ?? nil
    }

    /// A brand-new account. v3.9: everyone starts solo — onboarding also sets
    /// the flag explicitly, so a new profile is safe either way.
    static func fresh(now: Date) -> UserProfile {
        UserProfile(name: "", totalXP: 0, streak: 0, longestStreak: 0,
                    streakFreezes: 0, lastStreakDayKey: nil, lastReconciledDayKey: nil,
                    earnedBadges: [:], perfectDayCount: 0, joinedAt: now,
                    startedSolo: true)
    }
}

// MARK: - Settings

enum CalcMethod: String, Codable, CaseIterable {
    case northAmerica, muslimWorldLeague, egyptian, ummAlQura, karachi

    var displayName: String {
        switch self {
        case .northAmerica: return "North America (ISNA)"
        case .muslimWorldLeague: return "Muslim World League"
        case .egyptian: return "Egyptian"
        case .ummAlQura: return "Umm Al-Qura"
        case .karachi: return "Karachi"
        }
    }
}

enum AsrMadhab: String, Codable, CaseIterable {
    case shafi, hanafi
}

/// v4: which circle the app is showing. The locally simulated demo circle and
/// a real synced one are mutually exclusive (SPEC-V4 §2) — `.real` is entered
/// only by creating or joining a circle, and leaving returns to `.demo`.
enum CircleMode: String, Codable {
    case demo, real
}

/// v5 §7/§9-02 — how much of a friend's photo the HOME SCREEN may show.
///
/// A friend's face inside the app is one thing; the same face on a home screen
/// is a bigger step, because a widget is visible to whoever is standing next to
/// you and it is visible without anybody unlocking anything. §9-02 settles both
/// halves of that: the default is **photos**, and the choice ships in the same
/// phase the photos do (P3) rather than being owed.
///
/// It lives in `Models.swift`, beside `CircleMode`, because it is BOTH an
/// `AppSettings` field and a `WidgetSnapshot` field — and this is the file both
/// processes compile. The two halves are enforced in different places, and they
/// have to be:
///
/// - `.namesAndTier` is the WRITER's: `WidgetSnapshotBuilder` refuses to put a
///   photo's cache key in the file, so the extension never learns the name of a
///   picture it may not draw. Nothing a stale timeline or a cached render can
///   get wrong, which is the same reasoning §7 applies to a reported photo.
/// - `.blurred` is the RENDERER's: the name is written and the picture is drawn
///   soft. It cannot be the writer's, because a blurred thumbnail would be a
///   second photo store on disk and §7 forbids one.
enum WidgetPhotoStyle: String, Codable, CaseIterable {
    /// §9-02's default: the ~300px thumbnails, as taken.
    case photos
    /// The same thumbnails, drawn soft — shape and colour, no face.
    case blurred
    /// No pictures at all: emoji, name, and the tier bar under it.
    case namesAndTier

    /// Whether a photo's cache key may reach `widget.json` at all. False only
    /// for `.namesAndTier`, and it is what keeps that mode from depending on
    /// the extension remembering anything.
    var writesPhotoNames: Bool { self != .namesAndTier }

    /// What the Settings row calls each option.
    var label: String {
        switch self {
        case .photos: return "Photos"
        case .blurred: return "Blurred"
        case .namesAndTier: return "Names only"
        }
    }
}

/// The pre-v4.1 shape: one coordinate per tag, in a dictionary keyed by the
/// tag's rawValue. Kept ONLY so `AppSettings`'s decoder can migrate an existing
/// save — nothing else may refer to it.
private struct LegacySavedPlace: Codable {
    var latitude: Double
    var longitude: Double
}

/// A remembered spot you pray at.
///
/// v4.1: a LIST, not one-per-tag. The old shape allowed exactly one Masjid,
/// which is the unusual case — people pray at more than one, and the second
/// could never be suggested or even recorded. It also anchored on the FIRST
/// time you tagged something and never updated, so a Home saved at a friend's
/// house stayed your Home forever with no way to see or fix it.
///
/// `radiusMeters` is per-place because 250 m is a house, not a campus or a
/// hospital.
struct SavedPlace: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var tag: PlaceTag
    /// What YOU call it — "Masjid Al-Noor", "Dad's place". nil falls back to
    /// the tag's generic name.
    var name: String?
    var latitude: Double
    var longitude: Double
    var radiusMeters: Double = SavedPlace.defaultRadiusMeters
    /// When it was first anchored. Journey shows "praying here since ...".
    var savedAt: Date?

    static let defaultRadiusMeters: Double = 250

    /// The label to show for this place: its own name if it has one, else the
    /// tag's ("Masjid").
    var displayName: String {
        if let name, !name.trimmingCharacters(in: .whitespaces).isEmpty { return name }
        return tag.displayName
    }

    init(id: UUID = UUID(), tag: PlaceTag, name: String? = nil,
         latitude: Double, longitude: Double,
         radiusMeters: Double = SavedPlace.defaultRadiusMeters, savedAt: Date? = nil) {
        self.id = id
        self.tag = tag
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.radiusMeters = radiusMeters
        self.savedAt = savedAt
    }

    // Tolerant, like every other persisted type here.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        tag = try c.decode(PlaceTag.self, forKey: .tag)
        name = try? c.decodeIfPresent(String.self, forKey: .name)
        latitude = try c.decode(Double.self, forKey: .latitude)
        longitude = try c.decode(Double.self, forKey: .longitude)
        radiusMeters = (try? c.decode(Double.self, forKey: .radiusMeters))
            ?? SavedPlace.defaultRadiusMeters
        savedAt = try? c.decodeIfPresent(Date.self, forKey: .savedAt)
    }

    /// Great-circle distance in meters (haversine) — pure, testable.
    func distanceMeters(latitude lat: Double, longitude lon: Double) -> Double {
        let r = 6_371_000.0
        let dLat = (lat - latitude) * .pi / 180
        let dLon = (lon - longitude) * .pi / 180
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(latitude * .pi / 180) * cos(lat * .pi / 180) * sin(dLon / 2) * sin(dLon / 2)
        return r * 2 * atan2(sqrt(a), sqrt(1 - a))
    }

    /// The nearest saved place you are standing inside, or nil.
    ///
    /// Each place is judged against its OWN radius rather than one global
    /// number, so a campus can be generous without making every house sloppy.
    /// Pure — the coordinate is an argument, never a location read.
    static func nearest(to lat: Double, _ lon: Double,
                        in places: [SavedPlace]) -> SavedPlace? {
        places
            .compactMap { place -> (SavedPlace, Double)? in
                let d = place.distanceMeters(latitude: lat, longitude: lon)
                return d <= place.radiusMeters ? (place, d) : nil
            }
            .min { $0.1 < $1.1 }?
            .0
    }

    /// Every saved place of one tag.
    static func all(_ tag: PlaceTag, in places: [SavedPlace]) -> [SavedPlace] {
        places.filter { $0.tag == tag }
    }

    /// 2026-11-27: a place is identified by its kind and NAME — that pair is
    /// all a post records, so two saved places sharing it were two chips
    /// that lit up together and could never be told apart. Same kind, same
    /// name (ignoring case and spaces) is the same place.
    func isSamePlace(tag other: PlaceTag, name otherName: String?) -> Bool {
        tag == other && Self.key(name) == Self.key(otherName)
    }

    private static func key(_ name: String?) -> String {
        (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Collapse duplicates, keeping the most recently saved of each — run on
    /// load, so lists saved before the rule above heal themselves. Named
    /// places only: the unnamed per-tag anchors are matched by distance and
    /// several of them is intended (two masjids).
    static func deduplicated(_ places: [SavedPlace]) -> [SavedPlace] {
        var seen = Set<String>()
        let keepIDs = Set(places.sorted { ($0.savedAt ?? .distantPast) > ($1.savedAt ?? .distantPast) }.compactMap { p -> UUID? in
            guard !key(p.name).isEmpty else { return p.id }
            return seen.insert("\(p.tag.rawValue)|\(key(p.name))").inserted ? p.id : nil
        })
        return places.filter { keepIDs.contains($0.id) }
    }
}

struct AppSettings: Codable {
    var calcMethod: CalcMethod = .northAmerica
    var madhab: AsrMadhab = .shafi
    var useDeviceLocation: Bool = true
    var fixedLatitude: Double = 47.6062
    var fixedLongitude: Double = -122.3321
    var locationName: String = "Seattle"
    var notificationsEnabled: Bool = false
    var dailyGoal: Int = 100
    var hasOnboarded: Bool = false
    var hardestPrayer: Prayer? = nil   // v2: onboarding goal-setting → seeds goal3 challenge
    /// v4.1: a LIST. Was `[String: SavedPlace]` keyed by tag rawValue, which
    /// permitted exactly one place per tag; the decoder below migrates that
    /// shape rather than dropping it.
    var savedPlaces: [SavedPlace] = []
    var memberKind: String? = nil      // v3.2: "brother" / "sister" (onboarding, optional) — tailors copy
    var isTraveling: Bool = false      // v3.3: travel mode — combine Dhuhr+Asr and Maghrib+Isha
    // v3.6: per-kind notification options (design session). Prayer nudges
    // default ON — turning them off kind of defeats the purpose.
    var notifyPrayerStart: Bool = true     // "X just came in" the moment a window opens
    var notifyLastCall: Bool = true        // 15 min before a window closes (was 30 until 2026-11-29)
    var notifyFriendActivity: Bool = false // "Mina just posted Dhuhr" (opt-in)
    var hasSeenTutorial: Bool = false      // v3.7: guided first-run tour completed/skipped
    /// v4: demo circle vs. a real synced one. Absent in a save means `.demo`,
    /// which is byte-for-byte v3.9 behaviour (a solo account's empty circle
    /// included), so every existing install keeps exactly what it had.
    var circleMode: CircleMode = .demo
    /// v4: the Circle screen's "turn notifications on" hint, once dismissed.
    /// Someone who declined at onboarding is never re-prompted by iOS, so the
    /// hint is the only thing telling them why nudges do nothing — but it is
    /// a suggestion, and a suggestion you cannot silence is an advert.
    var circlePushHintDismissed: Bool = false
    /// v5 §7/§9-02: how much of a friend's photo the home screen may show.
    /// Absent in a save means `.photos` — §9-02's settled default — so a P2
    /// install picks up pictures on update without being asked, and the row in
    /// Settings is how somebody says otherwise.
    var widgetPhotoStyle: WidgetPhotoStyle = .photos
    /// The last place the DEVICE put us, kept across launches.
    ///
    /// `LocationProvider.deviceCoordinate` lives in memory only, so before this
    /// every cold launch computed the day — and scheduled notifications, and
    /// wrote the widget — from `fixedLatitude`, which for most people is the
    /// untouched Seattle default, until a fresh fix arrived. A fix that never
    /// arrived (indoors, a failed one-shot request) meant Seattle all day.
    var lastFixLatitude: Double? = nil
    var lastFixLongitude: Double? = nil
    var lastFixName: String? = nil
    /// 2026-11-27: back up the journey (logs, progress, settings) to the
    /// account, and your own photos to your iCloud. On by default once signed
    /// in; does nothing for a solo user with no account.
    var journeyBackup: Bool = true
    /// 2026-11-28: show the circle your home AREA — the ~1 km grid square and
    /// its neighbourhood name, never the house. nil = not asked yet (asked
    /// once, on the first Home post); off until somebody says yes.
    var shareHomeArea: Bool? = nil
    /// The neighbourhood name of that square's centre ("Education Hill"),
    /// looked up once when Home is saved or moves.
    var homeAreaName: String? = nil
    /// 2026-11-28: the Lock Screen countdown (Live Activity). On by default.
    /// While it can actually reach you (iOS allows it, you're signed in), it
    /// REPLACES the "prayer time" notification — never both.
    var liveActivity: Bool = true

    init() {}

    /// The coordinates the schedule is computed from: a live fix, else the
    /// last fix this install recorded, else the fixed location. The ONE rule —
    /// `AppState` and `NotificationManager` both call it, so the Today screen
    /// and the reminders cannot be computed for two different cities.
    func scheduleCoordinates(liveFix: (latitude: Double, longitude: Double)?)
        -> (latitude: Double, longitude: Double) {
        if useDeviceLocation {
            if let liveFix { return liveFix }
            if let lat = lastFixLatitude, let lon = lastFixLongitude { return (lat, lon) }
        }
        return (fixedLatitude, fixedLongitude)
    }

    /// True when the schedule follows the device (live or remembered fix).
    func followsDevice(hasLiveFix: Bool) -> Bool {
        useDeviceLocation && (hasLiveFix || (lastFixLatitude != nil && lastFixLongitude != nil))
    }

    /// Does moving from `previous` to self change what the prayer SCHEDULE is?
    ///
    /// Exists so `AppState.settings.didSet` can stop recomputing the day for
    /// settings that have nothing to do with it. `refresh()` runs Adhan over
    /// the whole day, clears the schedule cache and reconciles streaks, and it
    /// was running synchronously on the main thread for every write — flipping
    /// a notification sub-toggle, dismissing a hint, recording a travel day.
    /// Inside whatever animation the control that made the change had started,
    /// which is what a stutter looks like.
    ///
    /// Deliberately a WHITELIST of the fields that really move the windows. A
    /// blacklist would silently stop refreshing the day the next field lands.
    func affectsSchedule(comparedTo previous: AppSettings) -> Bool {
        calcMethod != previous.calcMethod
            || madhab != previous.madhab
            || useDeviceLocation != previous.useDeviceLocation
            || fixedLatitude != previous.fixedLatitude
            || fixedLongitude != previous.fixedLongitude
            || lastFixLatitude != previous.lastFixLatitude
            || lastFixLongitude != previous.lastFixLongitude
            || isTraveling != previous.isTraveling
            || circleMode != previous.circleMode
            || hasOnboarded != previous.hasOnboarded
    }

    // Tolerant decoding: missing keys fall back to defaults (forward-compatible).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        calcMethod = (try? c.decode(CalcMethod.self, forKey: .calcMethod)) ?? .northAmerica
        madhab = (try? c.decode(AsrMadhab.self, forKey: .madhab)) ?? .shafi
        useDeviceLocation = (try? c.decode(Bool.self, forKey: .useDeviceLocation)) ?? true
        fixedLatitude = (try? c.decode(Double.self, forKey: .fixedLatitude)) ?? 47.6062
        fixedLongitude = (try? c.decode(Double.self, forKey: .fixedLongitude)) ?? -122.3321
        locationName = (try? c.decode(String.self, forKey: .locationName)) ?? "Seattle"
        notificationsEnabled = (try? c.decode(Bool.self, forKey: .notificationsEnabled)) ?? false
        dailyGoal = (try? c.decode(Int.self, forKey: .dailyGoal)) ?? 100
        hasOnboarded = (try? c.decode(Bool.self, forKey: .hasOnboarded)) ?? false
        hardestPrayer = (try? c.decodeIfPresent(Prayer.self, forKey: .hardestPrayer)) ?? nil
        // The list shape first, then the pre-v4.1 dictionary. A dictionary
        // cannot decode as an array or vice versa, so the order is safe and the
        // fall-through is what carries an existing install's places across
        // instead of silently resetting somebody's Home to nothing.
        if let list = try? c.decode([SavedPlace].self, forKey: .savedPlaces) {
            savedPlaces = list
        } else if let legacy = try? c.decode([String: LegacySavedPlace].self,
                                             forKey: .savedPlaces) {
            // The tag lived in the KEY, so it has to be recovered from there.
            // An unrecognised key is dropped: it cannot be turned into a place
            // without a tag, and inventing one would be worse than losing it.
            savedPlaces = legacy.compactMap { key, place in
                guard let tag = PlaceTag(rawValue: key) else { return nil }
                return SavedPlace(tag: tag, latitude: place.latitude,
                                  longitude: place.longitude)
            }
            .sorted { $0.tag.rawValue < $1.tag.rawValue }   // dictionaries are unordered
        } else {
            savedPlaces = []
        }
        savedPlaces = SavedPlace.deduplicated(savedPlaces)
        memberKind = (try? c.decodeIfPresent(String.self, forKey: .memberKind)) ?? nil
        isTraveling = (try? c.decode(Bool.self, forKey: .isTraveling)) ?? false
        notifyPrayerStart = (try? c.decode(Bool.self, forKey: .notifyPrayerStart)) ?? true
        notifyLastCall = (try? c.decode(Bool.self, forKey: .notifyLastCall)) ?? true
        notifyFriendActivity = (try? c.decode(Bool.self, forKey: .notifyFriendActivity)) ?? false
        hasSeenTutorial = (try? c.decode(Bool.self, forKey: .hasSeenTutorial)) ?? false
        // v4: absent → .demo, so a pre-v4 save keeps the simulated circle.
        circleMode = (try? c.decode(CircleMode.self, forKey: .circleMode)) ?? .demo
        circlePushHintDismissed =
            (try? c.decode(Bool.self, forKey: .circlePushHintDismissed)) ?? false
        // v5 §9-02: absent → `.photos`. A value this build has never heard of
        // lands there too, which is the tolerant-decoder rule and NOT the
        // cautious-sounding alternative: falling back to `.namesAndTier` would
        // silently strip a future "faces only" mode's photos from a home screen
        // whose owner had asked for them, on a downgrade nobody announced.
        widgetPhotoStyle =
            (try? c.decode(WidgetPhotoStyle.self, forKey: .widgetPhotoStyle)) ?? .photos
        lastFixLatitude = (try? c.decodeIfPresent(Double.self, forKey: .lastFixLatitude)) ?? nil
        lastFixLongitude = (try? c.decodeIfPresent(Double.self, forKey: .lastFixLongitude)) ?? nil
        lastFixName = (try? c.decodeIfPresent(String.self, forKey: .lastFixName)) ?? nil
        journeyBackup = (try? c.decode(Bool.self, forKey: .journeyBackup)) ?? true
        shareHomeArea = (try? c.decodeIfPresent(Bool.self, forKey: .shareHomeArea)) ?? nil
        homeAreaName = (try? c.decodeIfPresent(String.self, forKey: .homeAreaName)) ?? nil
        liveActivity = (try? c.decode(Bool.self, forKey: .liveActivity)) ?? true
    }
}

// MARK: - Recharge (v3.5: good deeds during a break)

/// One phrase of the tasbih (dhikr after prayer): Arabic, transliteration,
/// meaning, and how many times it's repeated in a round (33 / 33 / 34 = 100).
struct TasbihPhrase: Equatable {
    let arabic: String
    let translit: String
    let meaning: String
    let count: Int
}

/// A good-deed prompt offered during a break — all universally encouraged
/// during menstruation (no Qur'an *reciting*, to sidestep the mushaf debate).
struct GoodDeed: Identifiable, Equatable {
    let id: String
    let emoji: String
    let title: String
    let arabic: String?
}

enum Recharge {
    static let roundTotal = 100

    static let tasbih: [TasbihPhrase] = [
        TasbihPhrase(arabic: "سُبْحَانَ اللّٰه", translit: "SubhanAllah",
                     meaning: "Glory be to Allah", count: 33),
        TasbihPhrase(arabic: "الْحَمْدُ لِلّٰه", translit: "Alhamdulillah",
                     meaning: "All praise is for Allah", count: 33),
        TasbihPhrase(arabic: "اللّٰهُ أَكْبَر", translit: "Allahu Akbar",
                     meaning: "Allah is the Greatest", count: 34),
    ]

    /// Phrase + how many of it are done so far, for a running total. `inSet`
    /// is 0-based within the current phrase; `phraseIndex` is 0/1/2.
    static func position(forTotal total: Int) -> (phrase: TasbihPhrase, inSet: Int, phraseIndex: Int) {
        let pos = ((total % roundTotal) + roundTotal) % roundTotal   // 0..99, safe for 0
        if pos < 33 { return (tasbih[0], pos, 0) }
        if pos < 66 { return (tasbih[1], pos - 33, 1) }
        return (tasbih[2], pos - 66, 2)
    }

    static let goodDeeds: [GoodDeed] = [
        GoodDeed(id: "salawat", emoji: "🤲", title: "Send 10 salawat ﷺ",
                 arabic: "اللّٰهُمَّ صَلِّ عَلَى مُحَمَّد"),
        GoodDeed(id: "istighfar", emoji: "💫", title: "Istighfar ×100",
                 arabic: "أَسْتَغْفِرُ اللّٰه"),
        GoodDeed(id: "dua", emoji: "💜", title: "Make du'a for someone you love", arabic: nil),
        GoodDeed(id: "sadaqah", emoji: "🌿", title: "Give a little sadaqah", arabic: nil),
        GoodDeed(id: "quran", emoji: "🎧", title: "Listen to a page of Qur'an", arabic: nil),
        GoodDeed(id: "gratitude", emoji: "🌸", title: "Note 3 things you're grateful for", arabic: nil),
    ]
}

// MARK: - Travel combining (v3.3)

/// While traveling (safar) you may combine (jam') Dhuhr+Asr and Maghrib+Isha.
/// Fajr is never combined. This helper defines the pairs and which prayer
/// leads (the earlier one). Qasr — shortening rak'ahs — isn't trackable here.
enum TravelPairs {
    /// The combinable pairs, lead (earlier) first.
    static let pairs: [(lead: Prayer, follow: Prayer)] = [(.dhuhr, .asr), (.maghrib, .isha)]

    /// The prayer combined with `prayer`, or nil for Fajr (never combined).
    static func partner(of prayer: Prayer) -> Prayer? {
        switch prayer {
        case .dhuhr: return .asr
        case .asr: return .dhuhr
        case .maghrib: return .isha
        case .isha: return .maghrib
        case .fajr: return nil
        }
    }

    /// The earlier prayer of `prayer`'s pair (itself if it's already the lead
    /// or Fajr).
    static func lead(of prayer: Prayer) -> Prayer {
        switch prayer {
        case .asr: return .dhuhr
        case .isha: return .maghrib
        default: return prayer
        }
    }

    static func isCombinable(_ prayer: Prayer) -> Bool { prayer != .fajr }
}

// MARK: - Badges

struct Badge: Identifiable {
    let id: String
    let name: String
    let symbolName: String
    let detail: String
}

// MARK: - UI-facing value types

enum PrayerStatus: Equatable {
    case upcoming(opensAt: Date)
    case open(closesAt: Date)
    case logged(LogTier)
    case missedWindow            // window passed today, qada still possible
    /// v4: the window closed BEFORE this account existed. Not a miss — the
    /// person simply was not here yet, and telling someone they failed at
    /// four prayers within a minute of installing is the wrong first
    /// impression for an app about building a gentle habit. Distinct from
    /// `missedWindow` so nothing has to infer it from a date comparison.
    case beforeJoining
}

struct LogResult: Equatable {
    var prayer: Prayer
    var tier: LogTier
    var xpEarned: Int
    var bonusXP: Int
    var newBadgeIDs: [String]
    var leveledUp: Bool
    var perfectDay: Bool
    var streakExtended: Bool
}

struct DayRecap {
    var dayKey: String
    var date: Date
    var loggedCount: Int
    var inWindowCount: Int
    var xp: Int
    var isPerfect: Bool
}

// MARK: - v2 Circle / grid contracts (§3)

struct CircleMember: Identifiable, Equatable {
    let id: String
    let name: String
    let emoji: String
    let isYou: Bool
    /// v3.8: the user's profile photo (PhotoStore filename) — shown instead of
    /// the emoji wherever "you" appears. nil for simulated buddies.
    var avatarFilename: String? = nil
}

enum PostContent: Equatable {
    case photo(filename: String)
    case illustration(seed: UInt64)
}

enum GridEntryState: Equatable {
    case waiting
    case posted(PostContent, tier: LogTier, at: Date)
    case qada(at: Date)
    case missed
    case excused
}

struct GridEntry: Identifiable {
    let id: String
    let member: CircleMember
    let state: GridEntryState
    /// v3: short place pill for posted squares, e.g. "🏠 Home" or "📍 Capitol Hill".
    var placeLabel: String? = nil
    /// v5: the poster's caption, for posted squares only.
    var caption: String? = nil
    /// 2026-11-27: roughly where (~1 km) — masjid and on-the-go posts only.
    var latitude: Double? = nil
    var longitude: Double? = nil
    /// 2026-11-28: the pin is exact (a masjid / named saved spot); otherwise
    /// a ~1 km square — what the place map draws when the pill is tapped.
    var placePrecise: Bool = false
}

enum GridCellState: Equatable {
    case inWindow(LogTier)
    case qada
    case missed
    case excused
    case future

    /// The cell a logged prayer draws. v5: a forgotten log is `.inWindow(.forgot)`
    /// — it reads as PRAYED, not "made up" — even though `isInWindow` is false
    /// for scoring. Every surface that turns a tier into a cell goes through
    /// here, so the two meanings cannot drift apart screen by screen.
    static func logged(_ tier: LogTier) -> GridCellState {
        tier == .forgot || tier.isInWindow ? .inWindow(tier) : .qada
    }
}

struct MemberWeekRow: Identifiable {
    let id: String
    let member: CircleMember
    let days: [[GridCellState]]   // 7 days × 5 prayers, Mon-first
}

/// v3.2: a group challenge the circle defined themselves — "everyone logs
/// <prayer> for <days> days in a row". Reward scales with length.
struct CustomChallenge: Codable, Identifiable, Equatable {
    var id: String          // "custom-<uuid>"
    var prayer: Prayer
    var days: Int
    var createdAt: Date

    var rewardXP: Int { days * 15 }
    var title: String { "Everyone: \(prayer.displayName) ×\(days)" }
    var detail: String { "The whole circle logs \(prayer.displayName) \(days) days in a row" }
}

struct ChallengeProgress: Identifiable {
    let id: String
    let title: String
    let detail: String
    let emoji: String
    let isGroup: Bool
    let target: Int
    let current: Int
    let completedAt: Date?
    let rewardXP: Int
}

struct DayPhotoSummary: Identifiable {
    let id: String
    let date: Date
    let photoFilenames: [String]
    let recap: DayRecap
}

// MARK: - Weekly recap (v3.9)

/// Journey's "Your week" card for the most recent COMPLETED Mon–Sun week.
/// Personal only — no buddy data, so it reads the same solo or in a circle.
/// Built by `GameEngine.weeklyRecap` (pure) from `AppState.lastCompletedWeekRecap()`.
struct WeeklyRecap: Equatable {
    /// Monday of the recapped week, "yyyy-MM-dd".
    let weekStartDayKey: String
    /// Sunday of the recapped week, "yyyy-MM-dd".
    let weekEndDayKey: String
    let totalXP: Int
    /// Prayers logged that week, any tier (qada included).
    let prayersLogged: Int
    /// Days all 5 were logged (any tier) — the same rule the streak uses.
    let daysWithAllFive: Int
    /// Highest-XP day of the week; nil when the week earned nothing.
    let bestDay: BestDay?
    /// Photo highlights, chronological, spread across the week and capped at
    /// `GameEngine.weeklyRecapPhotoCap`. May be empty (a photo-less week).
    let photoFilenames: [String]

    struct BestDay: Equatable {
        let dayKey: String
        let xp: Int
    }
}


/// What got in the way of praying on time — an optional, private note made
/// when a prayer is made up. Unknown values (a future build's reason, read by
/// this one) decode as `.other` rather than failing the profile.
enum MissReason: String, Codable, CaseIterable, Identifiable {
    case overslept, workOrSchool, forgot, travelling, other

    var id: String { rawValue }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = MissReason(rawValue: raw) ?? .other
    }

    var emoji: String {
        switch self {
        case .overslept: return "😴"
        case .workOrSchool: return "💼"
        case .forgot: return "🤔"
        case .travelling: return "🧳"
        case .other: return "💭"
        }
    }

    var label: String {
        switch self {
        case .overslept: return "Overslept"
        case .workOrSchool: return "Work or school"
        case .forgot: return "Forgot"
        case .travelling: return "Travelling"
        case .other: return "Something else"
        }
    }

    /// A gentle next step, never a scolding. nil when there is nothing useful
    /// to suggest.
    var tip: String? {
        switch self {
        case .overslept: return "An earlier reminder for this prayer might help. You can set reminders in Settings."
        case .workOrSchool: return "Praying early in the window, before the day fills up, tends to stick."
        case .forgot: return "Prayer reminders catch the moment a window opens. Turn them on in Settings."
        case .travelling: return "Travel mode combines Dhuhr with Asr and Maghrib with Isha, so there are fewer windows to catch."
        case .other: return nil
        }
    }
}


// MARK: - Morning & evening adhkar (2026-11-26)

/// One remembrance in a morning or evening set. `surahs` items name a recitation
/// rather than carrying its full text.
struct Dhikr: Identifiable, Equatable {
    let id: String
    let arabic: String?
    let translit: String
    let meaning: String
    let count: Int
}

/// What one missed day did to the streak when it was reconciled.
struct StreakBreak: Codable, Equatable {
    /// A freeze absorbed the miss.
    var usedFreeze: Bool
    /// The streak just before a reset (0 when a freeze was used instead).
    var previousStreak: Int
}

enum AdhkarSet: String, CaseIterable, Identifiable {
    case morning, evening
    var id: String { rawValue }
    var title: String { self == .morning ? "Morning adhkar" : "Evening adhkar" }
    var emoji: String { self == .morning ? "🌅" : "🌙" }

    var items: [Dhikr] {
        let opening = self == .morning
            ? Dhikr(id: "m-asbahna", arabic: "أَصْبَحْنَا وَأَصْبَحَ الْمُلْكُ لِلَّهِ، وَالْحَمْدُ لِلَّهِ",
                    translit: "Asbahna wa asbahal-mulku lillah, walhamdu lillah",
                    meaning: "We have entered the morning, and all dominion belongs to Allah. Praise be to Allah.", count: 1)
            : Dhikr(id: "e-amsayna", arabic: "أَمْسَيْنَا وَأَمْسَى الْمُلْكُ لِلَّهِ، وَالْحَمْدُ لِلَّهِ",
                    translit: "Amsayna wa amsal-mulku lillah, walhamdu lillah",
                    meaning: "We have entered the evening, and all dominion belongs to Allah. Praise be to Allah.", count: 1)
        let p = self == .morning ? "m" : "e"
        var list: [Dhikr] = [
            opening,
            Dhikr(id: "\(p)-quls", arabic: nil,
                  translit: "Surah Al-Ikhlas, Al-Falaq and An-Nas",
                  meaning: "Recite the three, three times each.", count: 3),
            Dhikr(id: "\(p)-bismillah",
                  arabic: "بِسْمِ اللَّهِ الَّذِي لَا يَضُرُّ مَعَ اسْمِهِ شَيْءٌ فِي الْأَرْضِ وَلَا فِي السَّمَاءِ وَهُوَ السَّمِيعُ الْعَلِيمُ",
                  translit: "Bismillahil-ladhi la yadurru ma'asmihi shay'un fil-ardi wa la fis-sama'i wa huwas-sami'ul-'alim",
                  meaning: "In the name of Allah, with whose name nothing on earth or in the heavens can cause harm. He is the All-Hearing, the All-Knowing.", count: 3),
            Dhikr(id: "\(p)-raditu",
                  arabic: "رَضِيتُ بِاللَّهِ رَبًّا، وَبِالْإِسْلَامِ دِينًا، وَبِمُحَمَّدٍ ﷺ نَبِيًّا",
                  translit: "Raditu billahi rabba, wa bil-islami dina, wa bi-Muhammadin nabiyya",
                  meaning: "I am pleased with Allah as my Lord, Islam as my religion, and Muhammad ﷺ as my Prophet.", count: 3),
            Dhikr(id: "\(p)-subhan",
                  arabic: "سُبْحَانَ اللَّهِ وَبِحَمْدِهِ",
                  translit: "SubhanAllahi wa bihamdihi",
                  meaning: "Glory be to Allah, and praise be to Him.", count: 100),
        ]
        if self == .evening {
            list.insert(Dhikr(id: "e-audhu",
                              arabic: "أَعُوذُ بِكَلِمَاتِ اللَّهِ التَّامَّاتِ مِنْ شَرِّ مَا خَلَقَ",
                              translit: "A'udhu bi-kalimatillahit-tammati min sharri ma khalaq",
                              meaning: "I seek refuge in the perfect words of Allah from the evil of what He has created.", count: 3),
                        at: 4)
        }
        return list
    }
}
