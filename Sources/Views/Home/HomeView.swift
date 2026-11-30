import SwiftUI

/// Today screen. v5 (mockup): a sideways pager with one page per prayer
/// (`TodayPager`) — header, "Your day", the prayer's own card, make-ups, and
/// the circle's feed for that prayer. This view owns what sits above the
/// pager: the camera sheet, the celebration, and tap-to-enlarge.
struct HomeView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.appNow) private var now

    @State private var cameraTarget: CameraTarget?
    @Environment(ModalHost.self) private var modalHost

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()

            // v5 (mockup): swipe between today's prayers; each page scrolls
            // down into that prayer's circle feed.
            TodayPager(
                onPost: { page in
                    // The CTA only exists while the window is open, so
                    // `inWindowAtOpen` is true in practice — but it is
                    // answered from the clock rather than assumed, because it
                    // is what decides whether a qada gets apologised for.
                    cameraTarget = CameraTarget(prayer: page.prayer, dayKey: page.dayKey,
                                                windowEnd: page.end,
                                                inWindowAtOpen: now < page.end,
                                                combinedLead: page.combinedWith != nil ? page.prayer : nil)
                },
                onEnlarge: { entry, prayer in
                    // Above the tab bar, from the app's overlay host.
                    // Your own photo opens alone (2026-11-27): friends'
                    // posts have their own place, the feed carousel below.
                    let all = entry.member.isYou ? [entry] : AppState.gridEntryCoordinates(entry.id)
                        .map { state.gridEntries(for: prayer, dayKey: $0.dayKey) } ?? [entry]
                    modalHost.presentFullScreen {
                        PhotoViewer(entries: all, start: entry, prayer: prayer) {
                            modalHost.dismissFullScreen()
                        }
                    }
                })

            if state.celebration != nil {
                CelebrationOverlay()
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
                    .zIndex(10)
            }

            // v3.8: enlarge a tapped square in place — centered modal, no scroll.

        }
        .animation(Theme.spring, value: state.celebration != nil)
        // Full screen, like the Camera app — not a sheet sliding up over
        // Today (2026-11-26). The flow has its own close button.
        .fullScreenCover(item: $cameraTarget) { target in
            CameraFlowSheet(target: target, onClose: { cameraTarget = nil })
        }
        // The Live Activity's Post button: open the camera for that prayer if
        // its window is open and it isn't logged yet; otherwise just Today.
        .onChange(of: state.pendingPostPrayer) { _, prayer in
            guard let prayer else { return }
            state.pendingPostPrayer = nil
            // A post already in progress wins (2026-11-29). The Live Activity
            // moves on to the next prayer when a window closes, so tapping it
            // on the way back from praying used to swap the unfinished post's
            // camera for the NEXT prayer's — photo gone, and the retake landed
            // on the wrong prayer. The open flow knows which prayer it is for.
            guard cameraTarget == nil else { return }
            guard let page = state.todayPages(now: now).first(where: {
                ($0.prayer == prayer || $0.combinedWith == prayer)
                    && ($0.start ?? .distantPast) <= now && now < $0.end
            }) else { return }
            if case .open = state.pageStatus(page, now: now) {
                cameraTarget = CameraTarget(prayer: page.prayer, dayKey: page.dayKey,
                                            windowEnd: page.end, inWindowAtOpen: true,
                                            combinedLead: page.combinedWith != nil ? page.prayer : nil)
            }
        }
    }
}

// MARK: - Header

/// Compact header: date line + greeting on the left, streak flame + XP chip
/// on the right. A faint crescent accent sits behind the greeting.
struct TodayHeader: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.appNow) private var now

    var body: some View {
        // Compact (2026-11-26): the greeting and the streak on one row, so
        // the live prayer is what fills the screen. Level lives in Journey.
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(HomeTimeFormat.dayLine(now))
                    .font(Theme.sans(13, .semibold))
                    .foregroundStyle(Theme.inkMuted)
                Text("Salam, \(displayName)")
                    .font(Theme.sans(26, .bold))
                    .foregroundStyle(Theme.inkDeep)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                // The level, as one slim line rather than its own card.
                HStack(spacing: 8) {
                    Text("Level \(state.level)")
                        .font(Theme.sans(13, .heavy))
                        .foregroundStyle(Theme.inkDeep)
                    Text(state.levelTitle)
                        .font(Theme.sans(13, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.greenSoft)
                            Capsule().fill(Theme.gold)
                                .frame(width: max(5, geo.size.width * levelProgress))
                        }
                    }
                    .frame(height: 5)
                    .frame(maxWidth: .infinity)
                    Text("\(state.xpIntoLevel)/\(state.xpNeededForLevel) XP")
                        .font(Theme.sans(11.5, .bold))
                        .foregroundStyle(Theme.inkMuted)
                        .monospacedDigit()
                    // The streak closes the line (2026-11-26) — it was a lone
                    // flame floating beside the greeting.
                    StreakFlameView(streak: state.profile.streak, isLitToday: streakLitToday)
                        .scaleEffect(0.8)
                        .padding(.leading, 4)
                        .accessibilityLabel("\(state.profile.streak) day streak")
                }
                .padding(.top, 4)
                AnnouncementBanner()
                SalamWelcomeCard()
                    .padding(.top, 8)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 2)
    }

    private var levelProgress: Double {
        guard state.xpNeededForLevel > 0 else { return 1 }
        return min(1, Double(state.xpIntoLevel) / Double(state.xpNeededForLevel))
    }

    private var displayName: String {
        let trimmed = state.profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "friend" : trimmed
    }

    private var streakLitToday: Bool {
        state.profile.lastStreakDayKey == state.todayKey
    }
}

// MARK: - Camera sheet routing

/// Identifiable target for the camera sheet (prayer + the schedule day the
/// log will attach to — yesterday's dayKey for the pre-fajr isha block).
struct CameraTarget: Identifiable, Equatable {
    let prayer: Prayer
    let dayKey: String
    /// v4.1: when the window this flow is racing closes — for a travel pair the
    /// END of the pair, which is the deadline `logCombined` will actually be
    /// judged against. The confirm screen counts down to it.
    let windowEnd: Date
    /// v4.1: was the window still open when this flow was OPENED? A qada that
    /// lands out of a flow that started in-window is a lapse and is explained;
    /// a flow that set out to record a make-up is a choice and is left alone.
    /// No default — the one thing a future make-up caller must not get wrong.
    let inWindowAtOpen: Bool
    /// v3.3: when set, posting logs this prayer AND its travel partner together
    /// (jam') via `logCombined`. `prayer` is the lead (earlier) prayer.
    var combinedLead: Prayer? = nil
    var id: String { "\(dayKey)|\(prayer.rawValue)\(combinedLead != nil ? "|combined" : "")" }
}


/// One line from remote config (`announcement`) — "Ramadan Mubarak 🌙",
/// a heads-up about an outage. Dismissible; a new text shows again.
struct AnnouncementBanner: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject private var config = RemoteConfig.shared
    @AppStorage("dismissedAnnouncement") private var dismissed = ""
    @State private var arrived = false

    var body: some View {
        if let a = config.announcement(todayKey: state.todayKey), a.text != dismissed {
            let parts = Self.split(a.text)
            // 2026-11-27: a real card, not a line — tinted, with the emoji
            // in its own badge and an optional bold title, so it reads as
            // news on the first open rather than one more row of the page.
            HStack(alignment: .top, spacing: 12) {
                Group {
                    if let emoji = parts.emoji {
                        Text(emoji).font(.system(size: 22))
                    } else {
                        Image(systemName: "megaphone.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(Theme.green)
                    }
                }
                .frame(width: 42, height: 42)
                .background(Circle().fill(.white))
                .scaleEffect(arrived ? 1 : 0.6)

                VStack(alignment: .leading, spacing: 3) {
                    if let title = a.title, !title.isEmpty {
                        Text(title)
                            .font(Theme.sans(15, .heavy))
                            .foregroundStyle(Theme.inkDeep)
                    }
                    Text(parts.body)
                        .font(Theme.sans(a.title?.isEmpty == false ? 13.5 : 15,
                                         a.title?.isEmpty == false ? .semibold : .bold))
                        .foregroundStyle(a.title?.isEmpty == false ? Theme.inkMuted : Theme.inkDeep)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, a.title?.isEmpty == false ? 2 : 10)

                Button {
                    withAnimation(Theme.spring) { dismissed = a.text }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(Theme.inkDeep.opacity(0.6))
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(.white.opacity(0.7)))
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Dismiss")
            }
            .padding(14)
            .background(
                LinearGradient(colors: [Theme.greenSoft, Theme.greenSoft.opacity(0.55)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Theme.green.opacity(0.35), lineWidth: 1.5))
            .transition(.move(edge: .top).combined(with: .opacity))
            .onAppear {
                withAnimation(.spring(response: 0.45, dampingFraction: 0.55).delay(0.25)) { arrived = true }
            }
        }
    }

    /// A leading emoji goes in the badge, the rest is the message.
    static func split(_ text: String) -> (emoji: String?, body: String) {
        guard let first = text.first,
              first.unicodeScalars.first?.properties.isEmojiPresentation == true
                || (first.unicodeScalars.count > 1 && first.unicodeScalars.first?.properties.isEmoji == true)
        else { return (nil, text) }
        let rest = text.dropFirst().trimmingCharacters(in: .whitespaces)
        return (String(first), rest.isEmpty ? text : rest)
    }
}


/// "Amira and Harun welcomed you 💛" (2026-11-27) — the salams a newcomer
/// received, once, until dismissed. Names come from the circle mirror; a
/// salam from someone no longer in the circle is left out.
struct SalamWelcomeCard: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject private var salams = Salams.shared

    var body: some View {
        let names = salams.unseen.compactMap { s in
            state.circleSnapshot.profiles.first { $0.id == s.sender_id }?.name
        }
        if !names.isEmpty {
            HStack(spacing: 12) {
                Text("👋")
                    .font(.system(size: 22))
                    .frame(width: 42, height: 42)
                    .background(Circle().fill(.white))
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Salams.names(names)) said salam")
                        .font(Theme.sans(15, .heavy))
                        .foregroundStyle(Theme.inkDeep)
                    Text("Welcome to the circle 💛")
                        .font(Theme.sans(13.5, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    withAnimation(Theme.spring) { salams.dismiss() }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(Theme.inkDeep.opacity(0.6))
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(.white.opacity(0.7)))
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Dismiss")
            }
            .padding(14)
            .background(Theme.greenSoft, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Theme.green.opacity(0.35), lineWidth: 1.5))
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}
