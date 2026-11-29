import SwiftUI

// MARK: - Today pager (v5 mockup)

/// The Today screen: swipe sideways between today's prayers, scroll down into
/// each prayer's circle feed. Opens on the live window and follows it as the
/// day moves on. Only the sideways swipe snaps — each page scrolls freely.
struct TodayPager: View {
    let onPost: (TodayPage) -> Void
    let onEnlarge: (GridEntry, Prayer) -> Void
    @AppStorage("hasSwipedPrayers") private var hasSwipedPrayers = false

    @EnvironmentObject private var state: AppState
    @Environment(\.appNow) private var now

    @State private var selection: String?
    @State private var travelSuggestionDismissed = false
    /// Which way the content slides: true = to a later prayer.
    @State private var forward = true
    /// Where the circle's photo carousels are on screen: a sideways drag
    /// that starts on one pages the photos, not the prayers.
    @State private var carouselFrames: [CGRect] = []

    private func go(to id: String, in pages: [TodayPage]) {
        let from = pages.firstIndex { $0.id == selection } ?? 0
        let to = pages.firstIndex { $0.id == id } ?? 0
        guard from != to else { return }
        forward = to > from
        UISelectionFeedbackGenerator().selectionChanged()
        // Short and eased: a full-width spring kept BOTH prayers fully
        // rendered on screen for most of a second, which is the lag.
        withAnimation(.easeOut(duration: 0.22)) { selection = id }
    }

    var body: some View {
        let pages = state.todayPages(now: now)
        let currentIndex = TodayPages.currentIndex(in: pages, now: now)
        let currentID = pages.indices.contains(currentIndex) ? pages[currentIndex].id : nil

        // ONE page view, not a TabView of them (2026-11-26): the header and
        // the day row stay put, and only the prayer below them slides when
        // you change prayer — by arrow, chip or a sideways swipe on it.
        let shown = pages.first { $0.id == selection } ?? pages.first { $0.id == currentID } ?? pages.first
        Group {
            if let shown {
                TodayPageView(page: shown,
                              pages: pages,
                              currentID: currentID,
                              forward: forward,
                              select: { id in go(to: id, in: pages) },
                              onPost: onPost,
                              onEnlarge: onEnlarge,
                              travelSuggestionDismissed: $travelSuggestionDismissed)
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 30, coordinateSpace: .global)
                            .onEnded { drag in
                                guard !carouselFrames.contains(where: { $0.contains(drag.startLocation) })
                                else { return }
                                let dx = drag.translation.width, dy = drag.translation.height
                                guard abs(dx) > 60, abs(dx) > abs(dy) * 1.5,
                                      let i = pages.firstIndex(where: { $0.id == shown.id }) else { return }
                                let j = dx < 0 ? i + 1 : i - 1
                                if pages.indices.contains(j) { go(to: pages[j].id, in: pages) }
                            })
            }
        }
        .onPreferenceChange(CarouselFramesKey.self) { carouselFrames = $0 }
        .onAppear { if selection == nil { selection = currentID } }
        .onChange(of: selection) { previous, now in
            // A move away from the live prayer that the app did not make.
            if previous != nil, now != currentID, !hasSwipedPrayers {
                withAnimation(Theme.spring) { hasSwipedPrayers = true }
            }
        }
        // A new window opening moves you onto it; a page you swiped to on
        // purpose stays put otherwise.
        .onChange(of: currentID) { previous, current in
            if selection == nil || selection == previous { selection = current }
        }
        // A travel toggle or a new day changes the pages under you.
        .onChange(of: pages.map(\.id)) { _, ids in
            if let selection, ids.contains(selection) { return }
            self.selection = currentID
        }
        // The tour points at the live prayer's page.
        .onChange(of: state.tutorialStep) { _, step in
            if step != nil { selection = currentID }
        }
    }
}

// MARK: - One page

struct TodayPageView: View {
    let page: TodayPage
    let pages: [TodayPage]
    let currentID: String?
    var forward: Bool = true
    let select: (String) -> Void
    let onPost: (TodayPage) -> Void
    let onEnlarge: (GridEntry, Prayer) -> Void
    @Binding var travelSuggestionDismissed: Bool

    @EnvironmentObject private var state: AppState
    @Environment(\.appNow) private var now

    @State private var scrolledIntoFeed = false
    @State private var showRecharge = false
    @State private var showResume = false
    @State private var showXPInfo = false
    @Environment(ModalHost.self) private var modalHost
    @Environment(\.selectTab) private var selectTab

    private var isCurrent: Bool { page.id == currentID }
    private var currentPage: TodayPage? { pages.first { $0.id == currentID } }

    var body: some View {
        let status = state.pageStatus(page, now: now)
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    TodayHeader()
                        .id("tour-home-top")
                    travelNotes
                    YourDayRow(pages: pages, selectedID: page.id, select: select)
                        .tutorialTarget(.earlierToday)
                        .id("tour-earlier")
                    // Everything below the day row is THE PRAYER, and it
                    // crossfades when the prayer changes.
                    VStack(alignment: .leading, spacing: 14) {
                    viewingBanner
                    PrayerCard(page: page, status: status, isCurrent: isCurrent,
                               onPost: { onPost(page) },
                               onEnlarge: { onEnlarge($0, page.prayer) },
                               showRecharge: $showRecharge,
                               showResume: $showResume,
                               showXPInfo: $showXPInfo)
                        .modifier(TourTargetIf(active: isCurrent, target: .postPhoto))
                    upNext(status)
                    if isCurrent {
                        MakeUpSection()
                    }
                    dhikrShortcut(status)
                    CircleFeed(page: page, status: status,
                               onEnlarge: { onEnlarge($0, page.prayer) })
                    endCard(proxy)
                    }
                    // A quick crossfade (2026-11-26, chosen over a slide and a
                    // card lift). Short, so two prayers are only both on
                    // screen for a moment.
                    .id(page.id)
                    .transition(.opacity)
                }
                .padding(.horizontal, 16)
                .padding(.top, 18)
                .padding(.bottom, 28)
            }
            .onScrollGeometryChange(for: Bool.self) { geo in
                geo.contentOffset.y > 520
            } action: { _, down in
                withAnimation(Theme.spring) { scrolledIntoFeed = down }
            }
            .overlay(alignment: .bottom) { floatingControls(proxy, status: status) }
            // v3.7: the guided tour scrolls its targets into view.
            .onChange(of: state.tutorialStep) { previous, step in
                guard isCurrent else { return }
                withAnimation(Theme.spring) {
                    if step == nil, previous != nil { proxy.scrollTo("tour-home-top", anchor: .top) }
                    if step == Tour.postPhotoIndex { proxy.scrollTo("tour-home-top", anchor: .top) }
                    if step == Tour.earlierTodayIndex { proxy.scrollTo("tour-earlier", anchor: .center) }
                }
            }
        }
        // Not sheets any more (2026-11-26): the dhikr shortcut goes to the
        // Dhikr TAB rather than opening a second copy of it, and the two small
        // ones are centred cards (`ModalHost`). The flags stay as the triggers
        // because the cards below set them through bindings.
        .onChange(of: showRecharge) { _, open in
            guard open else { return }
            showRecharge = false
            selectTab(3)
        }
        .onChange(of: showResume) { _, open in
            guard open else { return }
            showResume = false
            modalHost.present { ResumeSheet() }
        }
        .onChange(of: showXPInfo) { _, open in
            guard open else { return }
            showXPInfo = false
            modalHost.present { ScoringExplainerContent() }
        }
    }

    // MARK: Travel

    @ViewBuilder
    private var travelNotes: some View {
        if isCurrent, state.pendingTravelNotice != nil {
            TimeZoneChangeBanner()
        } else if isCurrent, !state.isTraveling {
            TravelSuggestionBanner(dismissed: $travelSuggestionDismissed)
        }
        if state.isTraveling {
            HStack(spacing: 10) {
                Text("🧳").font(.system(size: 20))
                // 2026-11-28: back near a saved Home, or in the zone you left —
                // say so, and make switching off the obvious button.
                let home = state.looksHomeWhileTraveling()
                Text(home ? "Looks like you're home 🏠 — stop combining prayers?"
                          : "Traveling — pray Dhuhr + Asr and Maghrib + Isha together, and log once.")
                    .font(Theme.sans(13, .bold))
                    .foregroundStyle(Theme.inkDeep)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button(home ? "Turn off" : "I'm home") {
                    withAnimation(Theme.spring) { state.setTraveling(false) }
                }
                .font(Theme.sans(12, .heavy))
                .foregroundStyle(home ? .white : Theme.inkMuted)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 10).fill(home ? Theme.green : Theme.bg))
                .buttonStyle(.pressable)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .cardStyle()
        }
    }

    // MARK: Which prayer is live

    /// On any other page, the live prayer — while it still wants your post —
    /// stays one tap away.
    @ViewBuilder
    private var viewingBanner: some View {
        if !isCurrent, let current = currentPage,
           state.pageStatus(current, now: now) == .open {
            HStack(spacing: 12) {
                Text(current.prayer.emoji).font(.system(size: 24))
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(current.title) is open now")
                        .font(Theme.sans(15, .heavy))
                        .foregroundStyle(Theme.inkDeep)
                    Text(openLine(current))
                        .font(Theme.sans(12, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                        .monospacedDigit()
                }
                Spacer(minLength: 4)
                Button {
                    select(current.id)
                } label: {
                    Text("Post 📸")
                        .font(Theme.sans(13, .heavy))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.green))
                }
                .buttonStyle(.pressable)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Theme.greenSoft, lineWidth: 2))
        }
    }

    private func openLine(_ current: TodayPage) -> String {
        let left = "\(HomeTimeFormat.countdown(to: current.end, from: now)) left"
        guard let tier = state.pageTier(current), tier.isInWindow else { return left }
        return "\(left), +\(tier.xp) XP if you pray now"
    }

    // MARK: Up next / dhikr

    @ViewBuilder
    private func upNext(_ status: TodayPageStatus) -> some View {
        if isCurrent, case .logged = status,
           let index = pages.firstIndex(where: { $0.id == page.id }),
           pages.indices.contains(index + 1),
           let start = pages[index + 1].start, start > now {
            let next = pages[index + 1]
            HStack(spacing: 10) {
                Text(next.prayer.emoji).font(.system(size: 20))
                Text("Up next: \(next.title) at \(HomeTimeFormat.clock(start))")
                    .font(Theme.sans(13, .bold))
                    .foregroundStyle(Theme.inkMuted)
                Spacer(minLength: 4)
                Text(HomeTimeFormat.countdown(to: start, from: now))
                    .font(Theme.sans(15, .heavy))
                    .foregroundStyle(Theme.inkDeep)
                    .monospacedDigit()
            }
            .padding(.horizontal, 4)
        }
    }

    @ViewBuilder
    private func dhikrShortcut(_ status: TodayPageStatus) -> some View {
        let waiting: Bool = {
            switch status {
            case .logged, .upcoming: return true
            default: return false
            }
        }()
        if isCurrent, waiting {
            Button { showRecharge = true } label: {
                HStack(spacing: 12) {
                    Text("📿").font(.system(size: 24))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Dhikr & deeds while you wait")
                            .font(Theme.sans(15, .heavy))
                            .foregroundStyle(Theme.inkDeep)
                        Text("🌟 \(state.dhikrToday) dhikr today, +\(state.recoveryXPToday) XP")
                            .font(Theme.sans(12, .semibold))
                            .foregroundStyle(Theme.inkMuted)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Theme.inkMuted)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardStyle()
            }
            .buttonStyle(.pressable)
        }
    }

    // MARK: End of the feed

    @ViewBuilder
    private func endCard(_ proxy: ScrollViewProxy) -> some View {
        if !state.isSoloMode, scrolledIntoFeed {
            // A quiet end line (2026-11-26). Its own "Back to the top" button
            // sat under the floating "↑ Isha" pill doing the same job.
            Text("That's everyone for \(page.title) \(page.prayer.emoji)")
                .font(Theme.sans(13, .semibold))
                .foregroundStyle(Theme.inkMuted)
                .frame(maxWidth: .infinity)
                .padding(.top, 12)
                .padding(.bottom, 90)   // clear of the floating controls
        }
    }

    // MARK: Floating controls

    @ViewBuilder
    private func floatingControls(_ proxy: ScrollViewProxy, status: TodayPageStatus) -> some View {
        if scrolledIntoFeed {
            ZStack {
                Button {
                    withAnimation(Theme.spring) { proxy.scrollTo("tour-home-top", anchor: .top) }
                } label: {
                    Text("↑ \(page.title)")
                        .font(Theme.sans(13, .heavy))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(Capsule().fill(Theme.inkDeep))
                        .shadow(color: .black.opacity(0.2), radius: 9, y: 6)
                }
                .buttonStyle(.pressable)

                if isCurrent, status == .open {
                    HStack {
                        Spacer()
                        Button {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            onPost(page)
                        } label: {
                            Image(systemName: "camera.fill")
                                .font(.system(size: 24, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 62, height: 62)
                                .background(Circle().fill(Theme.green))
                                .shadow(color: Theme.green.opacity(0.5), radius: 0, y: 5)
                        }
                        .buttonStyle(.pressable)
                        .accessibilityLabel("Post your \(page.title) photo")
                    }
                    .padding(.trailing, 18)
                }
            }
            .padding(.bottom, 14)
            .transition(.scale(scale: 0.86).combined(with: .opacity))
        }
    }
}

/// `.tutorialTarget` on one page only — every page carries the same card, and
/// the tour must spotlight the live one.
private struct TourTargetIf: ViewModifier {
    let active: Bool
    let target: TutorialTarget

    func body(content: Content) -> some View {
        if active { content.tutorialTarget(target) } else { content }
    }
}

// MARK: - Your day

/// Five prayers at a glance — tap one to swipe to it.
struct YourDayRow: View {
    let pages: [TodayPage]
    let selectedID: String
    let select: (String) -> Void
    @Namespace private var selectionNS

    @EnvironmentObject private var state: AppState
    @Environment(\.appNow) private var now

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // No "YOUR DAY" label or ‹ › arrows (2026-11-26): the chips are
            // the navigation, and swiping the card does the same.

            HStack(spacing: 6) {
                ForEach(pages) { page in
                    chip(page)
                }
            }
            if !hasSwipedPrayers {
                HStack(spacing: 6) {
                    Image(systemName: "hand.draw.fill")
                    Text("Swipe the card sideways to move between prayers")
                }
                .font(Theme.sans(12, .semibold))
                .foregroundStyle(Theme.inkMuted)
                .frame(maxWidth: .infinity)
                .padding(.top, 2)
                .transition(.opacity)
            }
        }
    }

    /// Set the first time the person changes prayer (swipe, chip or arrow),
    /// after which the hint has done its job.
    @AppStorage("hasSwipedPrayers") private var hasSwipedPrayers = false

    private func chip(_ page: TodayPage) -> some View {
        let status = state.pageStatus(page, now: now)
        let selected = page.id == selectedID
        let look = style(status)
        return Button { select(page.id) } label: {
            VStack(spacing: 2) {
                Text(page.prayer.emoji).font(.system(size: 17))
                Text(page.combinedWith == nil ? page.prayer.displayName
                                              : "\(page.prayer.displayName)+")
                    .font(Theme.sans(11, .heavy))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(page.isYesterdayIsha ? "Last night" : label(page, status))
                    .font(Theme.sans(10, .heavy))
                    .foregroundStyle(look.sub)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .monospacedDigit()
            }
            .foregroundStyle(look.ink)
            // Inner padding (2026-11-26): with six chips before Fajr the
            // labels ran into the chip's edges.
            .padding(.horizontal, 5)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(look.bg))
            // ONE outline that slides from chip to chip (2026-11-26) — the
            // motion lives here, so the content below can change instantly.
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Theme.inkDeep, lineWidth: 2)
                        .matchedGeometryEffect(id: "selected-prayer", in: selectionNS)
                }
            }
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("\(page.title), \(label(page, status))")
    }

    private func label(_ page: TodayPage, _ status: TodayPageStatus) -> String {
        switch status {
        case .logged(let log):
            // Blue chips are make-ups; say so, since colour alone didn't.
            if log.tier == .qada { return "Made up" }
            return log.tier.xp > 0 ? "✓ +\(log.tier.xp)" : "✓"
        case .open:
            return HomeTimeFormat.countdown(to: page.end, from: now)
        case .upcoming:
            return page.start.map(HomeTimeFormat.clock) ?? ""
        case .missed:
            return "Missed"
        case .beforeJoining:
            return "Earlier"
        case .excused:
            return "Resting"
        }
    }

    private func style(_ status: TodayPageStatus) -> (bg: Color, ink: Color, sub: Color) {
        switch status {
        case .logged(let log):
            let color = log.tier.isInWindow ? Theme.color(for: .inWindow(log.tier))
                                            : (log.tier == .forgot ? Theme.green : Theme.qadaBlue)
            return (color.opacity(0.22), Theme.inkDeep, Theme.inkDeep)
        case .open:
            return (Theme.gold.opacity(0.28), Theme.inkDeep, Color(hex: 0x7A5600))
        case .upcoming:
            return (Theme.surface, Theme.inkDeep, Theme.inkMuted)
        case .missed:
            return (Theme.mist.opacity(0.45), Theme.inkMuted, Theme.inkMuted)
        case .beforeJoining:
            return (Theme.surface.opacity(0.7), Theme.inkDeep, Theme.inkMuted)
        case .excused:
            return (Theme.lilac.opacity(0.2), Theme.inkDeep, Theme.lilac)
        }
    }
}

// MARK: - The prayer card

/// One card per prayer: your photo fills it once you post; before that it is
/// the countdown and the camera; afterwards, a made-up, missed, resting or
/// coming-up card.
struct PrayerCard: View {
    let page: TodayPage
    let status: TodayPageStatus
    let isCurrent: Bool
    let onPost: () -> Void
    let onEnlarge: (GridEntry) -> Void
    @Binding var showRecharge: Bool
    @Binding var showResume: Bool
    @Binding var showXPInfo: Bool

    @Environment(ModalHost.self) private var modalHost
    @EnvironmentObject private var state: AppState
    @Environment(\.appNow) private var now

    var body: some View {
        switch status {
        case .logged(let log):
            loggedCard(log)
        case .open:
            openCard
        case .upcoming:
            upcomingCard
        case .missed(let canMakeUp):
            missedCard(canMakeUp: canMakeUp)
        case .beforeJoining(let canMakeUp):
            missedCard(canMakeUp: canMakeUp, beforeJoining: true)
        case .excused:
            restingCard
        }
    }

    private var title: some View {
        Text("\(page.prayer.emoji) \(page.title)")
            .font(Theme.sans(22, .heavy))
            .foregroundStyle(Theme.inkDeep)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }

    // MARK: Logged

    @ViewBuilder
    private func loggedCard(_ log: PrayerLog) -> some View {
        let mine = state.gridEntries(for: page.prayer, dayKey: page.dayKey)
            .first { $0.member.isYou }
        if let mine, case .posted = mine.state {
            // ONE card (2026-11-26): the photo at 4:3 inside it, and the
            // facts — prayer, time, tier, XP, caption — in a footer under it,
            // instead of a header row of pills over a full-bleed square with
            // "You 6:07 PM" painted across it. Undo moved into the "…" menu
            // (and a long-press): it is rare, and it sat there like a CTA.
            let canUndo = isCurrent && (page.dayKey == state.todayKey || page.isYesterdayIsha)
            VStack(alignment: .leading, spacing: 12) {
                GeometryReader { geo in
                    PhotoSquare(entry: mine, size: geo.size.width, bare: true)
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .aspectRatio(4 / 3, contentMode: .fit)
                // 2026-11-28: the caption sits ON the photo, exactly as the
                // circle sees it in the feed's story card — not as a loose
                // line under the footer.
                // 2026-11-28: the caption sits ON the photo, as the circle
                // sees it in the feed's story card, with the time opposite it
                // — bottom-right, where a camera stamps it. No caption: the
                // time keeps a small dark pill so it reads on any photo.
                .overlay(alignment: .bottom) {
                    let time = HomeTimeFormat.clock(log.loggedAt)
                    if let caption = log.caption, !caption.isEmpty {
                        HStack(alignment: .lastTextBaseline, spacing: 12) {
                            Text(caption)
                                .font(Theme.sans(16, .semibold))
                                .lineLimit(4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(time)
                                .font(Theme.sans(12.5, .bold))
                                .opacity(0.85)
                                .fixedSize()
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.top, 48)
                        .padding(.bottom, 14)
                        .background(LinearGradient(colors: [.black.opacity(0), .black.opacity(0.55)],
                                                   startPoint: .top, endPoint: .bottom))
                        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 20,
                                                          bottomTrailingRadius: 20,
                                                          style: .continuous))
                        .allowsHitTesting(false)
                    } else {
                        // 2026-11-28: "Add caption" sits on the photo, opposite
                        // the time, in the same dashed pill as "Add place".
                        HStack {
                            if canUndo {
                                Button {
                                    modalHost.present { EditPostCard(log: log, captionOnly: true) }
                                } label: {
                                    Label("Add caption", systemImage: "plus")
                                        .font(Theme.sans(12.5, .bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(Capsule().fill(.black.opacity(0.22)))
                                        .overlay(Capsule().strokeBorder(.white.opacity(0.6),
                                                                        style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                                }
                                .buttonStyle(.pressable)
                                .highPriorityGesture(TapGesture().onEnded {
                                    modalHost.present { EditPostCard(log: log, captionOnly: true) }
                                })
                                .accessibilityLabel("Add a caption to your \(page.title) post")
                            }
                            Spacer(minLength: 8)
                            // Plain text, like the captioned card: a pill
                            // beside the "Add caption" pill read as a second
                            // button. The shadow keeps it legible on a bright photo.
                            Text(time)
                                .font(Theme.sans(13, .bold))
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
                                .padding(.trailing, 4)
                                .allowsHitTesting(false)
                        }
                        .padding(12)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { onEnlarge(mine) }
                .overlay(alignment: .topLeading) {
                    if log.placeTag == nil, canUndo {
                        // No place yet: a quiet prompt where the pill would be.
                        Button {
                            modalHost.present { EditPostCard(log: log, placeOnly: true) }
                        } label: {
                            Label("Add place", systemImage: "plus")
                                .font(Theme.sans(12.5, .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(.black.opacity(0.22)))
                                .overlay(Capsule().strokeBorder(.white.opacity(0.6),
                                                                style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                        }
                        .buttonStyle(.pressable)
                        .highPriorityGesture(TapGesture().onEnded {
                            modalHost.present { EditPostCard(log: log, placeOnly: true) }
                        })
                        .padding(12)
                    } else if let tag = log.placeTag {
                        // Your own card names the saved place itself ("Al-Noor"),
                        // Home and Work included — they only ever show to you.
                        // Your own post shows YOUR exact spot; the note says
                        // what friends get instead.
                        TappablePlacePill(label: "\(tag.emoji) \(log.placeName ?? tag.displayName)",
                                          latitude: log.latitude, longitude: log.longitude,
                                          precise: true,
                                          note: Self.friendsSee(log, homeArea: state.homeArea))
                            .padding(12)
                    }
                }

                // 2026-11-28: name and time on the left; the badges —
                // jamaat, XP — one row on the right, same height, same line.
                HStack(alignment: .center, spacing: 8) {
                    // Time and place both live on the photo now (2026-11-28).
                    Text("\(page.prayer.emoji) \(page.title)")
                        .font(Theme.sans(19, .heavy))
                        .foregroundStyle(Theme.inkDeep)
                        .lineLimit(1)
                    .layoutPriority(1)
                    Spacer(minLength: 6)
                    if log.jamaat {
                        Text("🕌 Jamaat")
                            .font(Theme.sans(13, .heavy))
                            .foregroundStyle(Theme.inkDeep)
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                            .background(Capsule().fill(Theme.greenSoft))
                            .fixedSize()
                    }
                    Text("+\(log.xp) XP")
                        .font(Theme.sans(14, .heavy))
                        .foregroundStyle(Theme.color(for: .inWindow(log.tier)))
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(Capsule().fill(Theme.color(for: .inWindow(log.tier)).opacity(0.14)))
                        .fixedSize()
                    if canUndo {
                        Menu {
                            Button {
                                modalHost.present { EditPostCard(log: log) }
                            } label: {
                                Label("Edit post", systemImage: "pencil")
                            }
                            Button(role: .destructive) { undo() } label: {
                                Label("Undo post", systemImage: "arrow.uturn.backward")
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(Theme.inkMuted)
                                .frame(width: 34, height: 34)
                                .background(Circle().fill(Theme.bg))
                        }
                        .accessibilityLabel("More")
                    }
                }
                // 2026-11-28, "post now, details later": the one question
                // worth asking (it can change XP). The caption prompt lives on
                // the photo. Neither ever becomes a push.
                if canUndo, log.jamaatUnanswered == true, state.jamaatEditable(log, now: now) {
                    JamaatQuestion(log: log)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .animation(Theme.spring, value: log.jamaatUnanswered)
            .padding(12)
            .padding(.bottom, 2)
            .cardStyle()
            .contextMenu {
                if canUndo {
                    Button {
                        modalHost.present { EditPostCard(log: log) }
                    } label: { Label("Edit post", systemImage: "pencil") }
                    Button(role: .destructive) { undo() } label: {
                        Label("Undo post", systemImage: "arrow.uturn.backward")
                    }
                }
            }
        } else {
            // Made up, forgot to log, or an old photo-less log.
            // Same shape as the Missed card (2026-11-26): title with a status
            // pill on the right, the details underneath.
            let madeUp = log.tier != .forgot
            let tint = madeUp ? Theme.qadaBlue : Theme.green
            // Takes-back like the photo card (2026-11-26): a "…" menu and a
            // long-press, for a make-up tapped by mistake.
            let undoLabel = madeUp ? "Undo make-up" : "Undo"
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    title
                    Spacer(minLength: 4)
                    Label(madeUp ? "Made up" : "Prayed", systemImage: madeUp ? "heart.fill" : "checkmark.circle.fill")
                        .font(Theme.sans(12, .heavy))
                        .foregroundStyle(tint)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(tint.opacity(0.14)))
                    Menu {
                        Button(role: .destructive) { undoMadeUp(log) } label: {
                            Label(undoLabel, systemImage: "arrow.uturn.backward")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Theme.inkMuted)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(Theme.surface.opacity(0.7)))
                    }
                    .accessibilityLabel("More")
                }
                HStack(alignment: .firstTextBaseline) {
                    Text(madeUp ? "Logged \(HomeTimeFormat.clock(log.loggedAt)) as a make-up"
                                : "Prayed on time, logged \(HomeTimeFormat.clock(log.loggedAt))")
                        .font(Theme.sans(14, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                    Spacer()
                    if log.xp > 0 {
                        Text("+\(log.xp) XP")
                            .font(Theme.sans(15, .heavy))
                            .foregroundStyle(tint)
                    }
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(cardFill([Color(hex: 0xE8EEFC), Color(hex: 0xC9D6F6)]))
            .contextMenu {
                Button(role: .destructive) { undoMadeUp(log) } label: {
                    Label(undoLabel, systemImage: "arrow.uturn.backward")
                }
            }
        }
    }

    /// "Friends see: 🕌 MAPS Redmond, exact" — under your own spot's map.
    static func friendsSee(_ log: PrayerLog, homeArea: HomeArea?) -> String {
        let shared = RemotePost.sharedPlace(of: log, homeArea: homeArea)
        guard shared.label != nil else { return "Friends don't see where this was." }
        if shared.latitude == nil { return "Friends see the name only, not where." }
        return shared.precise ? "Friends see this exact spot."
                              : "Friends see a ~1 km square around here, not this spot."
    }

    private func undoMadeUp(_ log: PrayerLog) {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        withAnimation(Theme.spring) { state.undoLog(id: log.id) }
    }

    private func undo() {
        // Taking XP back feels different from earning it.
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        withAnimation(Theme.spring) {
            state.undoLog(page.prayer)
            if let partner = page.combinedWith { state.undoLog(partner) }
        }
    }

    // MARK: Open

    private var openCard: some View {
        // Room to breathe (2026-11-26): the callout made this card taller,
        // and at 6pt between rows it read as one crowded block.
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                title
                Spacer(minLength: 4)
                Text("ends \(HomeTimeFormat.clock(page.end))")
                    .font(Theme.sans(13, .bold))
                    .foregroundStyle(Color(hex: 0x3F6B55))
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(HomeTimeFormat.countdown(to: page.end, from: now))
                    .font(Theme.sans(46, .heavy))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(Theme.inkDeep)
                Text("left")
                    .font(Theme.sans(14, .bold))
                    .foregroundStyle(Color(hex: 0x3F6B55))
            }
            if state.logs.isEmpty {
                Text("Your first one 🌙 The photo is just your marker — it stays on this phone unless you start a circle.")
                    .font(Theme.sans(12.5, .semibold))
                    .foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            tierBar
                .padding(.top, 2)
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                onPost()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 17, weight: .bold))
                    Text("Post now")
                        .font(Theme.sans(18, .heavy))
                    if let xp = state.pageTier(page)?.xp {
                        Text("+\(xp) XP")
                            .font(Theme.sans(13, .heavy))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(.white.opacity(0.22)))
                    }
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(SinkButtonStyle())
            // Calm by default; in the last five minutes before the XP drops
            // the glow slowly breathes — motion only when it means something.
            .background {
                if urgentDrop {
                    UrgentGlow()
                        .allowsHitTesting(false)
                }
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
        // White with a green edge, like every other card (2026-11-26): the
        // mint-to-green gradient melted into the mint page, and the gold
        // callout had nothing to stand against.
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Theme.surface)
                .shadow(color: Theme.inkDeep.opacity(0.08), radius: 12, y: 6)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(Theme.green.opacity(0.28), lineWidth: 1.5)
        )
    }

    /// The gold bar: how long the XP you would earn now lasts. Tap for the
    /// scoring explainer.
    @ViewBuilder
    private var tierBar: some View {
        if let tier = state.pageTier(page), tier.isInWindow {
            let combinedWindow = page.combinedWith != nil ? state.combinedWindow(lead: page.prayer) : nil
            let window = combinedWindow ?? page.window
            let boundary = window.flatMap { TodayPages.tierBoundary(for: $0, at: now) }
            // An urgency CALLOUT, not a footnote (2026-11-26): what you get
            // for praying now, and when that drops — with the bar under it.
            // Lighter (2026-11-26): no tinted box or separate (i) — one line
            // saying the reward and when it drops, the stage bar under it.
            // The whole thing still opens "How scoring works".
            Button { showXPInfo = true } label: {
                VStack(alignment: .leading, spacing: 10) {
                    // One short line; the bar below already shows what the
                    // XP drops to.
                    Text(xpLine(tier: tier, boundary: boundary))
                        .font(Theme.sans(15, .heavy))
                        .foregroundStyle(Color(hex: 0x5C4100))
                        .monospacedDigit()
                    if let window {
                        StageBar(window: window, tier: tier)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .accessibilityLabel("What the XP bar means")
            // One soft tick as the XP on offer drops a stage, while you're
            // looking at it.
            .sensoryFeedback(.impact(weight: .light, intensity: 0.6), trigger: tier)
        }
    }

    private func xpLine(tier: LogTier, boundary: Date?) -> String {
        let each = page.combinedWith != nil ? " each" : ""
        guard let boundary else { return "⚡ +\(tier.xp) XP\(each) until it closes" }
        return "⚡ +\(tier.xp) XP\(each) for \(HomeTimeFormat.countdown(to: boundary, from: now))"
    }

    /// Under five minutes until the XP drops (or the window closes).
    private var urgentDrop: Bool {
        guard state.pageTier(page)?.isInWindow == true else { return false }
        let window = (page.combinedWith != nil ? state.combinedWindow(lead: page.prayer) : nil) ?? page.window
        guard let window, let boundary = TodayPages.tierBoundary(for: window, at: now) else { return false }
        return boundary.timeIntervalSince(now) < 5 * 60
    }

    /// "Drops to +20 in 16m 46s" — or, in the last quarter, the window itself.
    private func dropLine(tier: LogTier, boundary: Date?) -> String {
        guard let boundary else { return "Until the window closes" }
        let left = HomeTimeFormat.countdown(to: boundary, from: now)
        switch tier {
        case .onTime: return "Drops to +\(LogTier.prayed.xp) in \(left)"
        case .prayed: return "Drops to +\(LogTier.lastCall.xp) in \(left)"
        case .lastCall: return "Drops to +\(LogTier.closeCall.xp) in \(left)"
        default: return "Window closes in \(left)"
        }
    }

    private func barLabel(tier: LogTier, boundary: Date?) -> String {
        let each = page.combinedWith != nil ? " each" : ""
        guard let boundary else { return "⚡ +\(tier.xp) XP\(each)" }
        return "⚡ +\(tier.xp) XP\(each) · \(HomeTimeFormat.countdown(to: boundary, from: now))"
    }

    // MARK: Upcoming / missed / resting

    private var upcomingCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            title
            if let start = page.start {
                Text(HomeTimeFormat.countdown(to: start, from: now))
                    .font(Theme.sans(44, .heavy))
                    .monospacedDigit()
                    .foregroundStyle(Theme.inkMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text("until it opens at \(HomeTimeFormat.clock(start))")
                    .font(Theme.sans(13, .semibold))
                    .foregroundStyle(Theme.inkMuted)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardFill([Theme.greenSoft.opacity(0.5), Theme.surface]))
    }

    private func missedCard(canMakeUp: Bool, beforeJoining: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                title
                Spacer(minLength: 4)
                if !beforeJoining {
                    Label("Missed", systemImage: "exclamationmark.circle.fill")
                        .font(Theme.sans(12, .heavy))
                        .foregroundStyle(Color(hex: 0xB4621B))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Theme.amber.opacity(0.18)))
                }
            }
            Text(beforeJoining
                 ? "Ended at \(HomeTimeFormat.clock(page.end)), before you started. Already prayed it? Add it, it still counts 💙"
                 : "Not logged. The window ended at \(HomeTimeFormat.clock(page.end)).")
                .fixedSize(horizontal: false, vertical: true)
                .font(Theme.sans(14, .bold))
                .foregroundStyle(Theme.inkMuted)
            if canMakeUp {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(Theme.spring) {
                        let candidates = state.makeUpPrayers
                        for prayer in [page.prayer] + [page.combinedWith].compactMap({ $0 })
                        where candidates.contains(prayer) {
                            state.logQada(prayer)
                        }
                    }
                } label: {
                    Text(beforeJoining ? "I prayed \(page.title), +\(LogTier.qada.xp) XP"
                                       : "Make up \(page.title) for +\(LogTier.qada.xp) XP")
                        .font(Theme.sans(15, .heavy))
                        .foregroundStyle(beforeJoining ? Color(hex: 0x1F8A50) : Theme.qadaBlue)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        // A soft tint, not a saturated slab: the solid blue on
                        // a grey card clashed with the mint everywhere else
                        // (2026-11-26). Green when it may well have been
                        // prayed on time; blue only for a true make-up, the
                        // same blue as the make-up rows below it.
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill((beforeJoining ? Theme.green : Theme.qadaBlue).opacity(0.14)))
                }
                .buttonStyle(.pressable)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        // White, like every card, with the edge saying what happened: amber
        // for a real miss (a warning, inside the no-red palette), calm green
        // for a window that closed before you installed (2026-11-26).
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Theme.surface)
                .shadow(color: Theme.inkDeep.opacity(0.08), radius: 12, y: 6)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(beforeJoining ? Theme.green.opacity(0.28) : Theme.amber.opacity(0.7),
                              lineWidth: beforeJoining ? 1.5 : 2)
        )
    }

    private var restingCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                title
                Spacer()
                pill("Resting 🌙", Theme.lilac)
            }
            Text("Resting today — your streak is safe 💜")
                .font(Theme.sans(16, .heavy))
                .foregroundStyle(Color(hex: 0x4B3470))
            Text("Your circle just sees “Excused”.")
                .font(Theme.sans(13, .semibold))
                .foregroundStyle(Color(hex: 0x6B4A8C))
            HStack(spacing: 8) {
                Button { showRecharge = true } label: {
                    Text("📿 Dhikr & deeds")
                        .font(Theme.sans(14, .heavy))
                        .foregroundStyle(Color(hex: 0x4B3470))
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        // A soft lilac secondary button beside the solid
                        // "Resume prayers" (2026-11-26): it was white on the
                        // card's white and disappeared.
                        .background(RoundedRectangle(cornerRadius: 14)
                            .fill(Theme.lilac.opacity(0.16)))
                        .overlay(RoundedRectangle(cornerRadius: 14)
                            .strokeBorder(Theme.lilac.opacity(0.55), lineWidth: 1.5))
                }
                .buttonStyle(.pressable)
                if state.isOnBreak {
                    Button { showResume = true } label: {
                        Text("Resume prayers")
                            .font(Theme.sans(14, .heavy))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(RoundedRectangle(cornerRadius: 14).fill(Theme.lilac))
                    }
                    .buttonStyle(.pressable)
                }
            }
            .padding(.top, 4)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardFill([Color(hex: 0xF1EAFB), Color(hex: 0xDCCDF2)]))
    }

    // MARK: Bits

    private func pill(_ text: String, _ color: Color, ink: Color = .white) -> some View {
        Text(text)
            .font(Theme.sans(12, .heavy))
            .foregroundStyle(ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 10).fill(color))
            .lineLimit(1)
    }

    /// White, flat, with an outline in the card's own colour (2026-11-26):
    /// the diagonal gradients faded across the card and into the page. The
    /// darker of the two colours given is used for the edge.
    private func cardFill(_ colors: [Color]) -> some View {
        let edge = colors.last ?? Theme.green
        return RoundedRectangle(cornerRadius: 28, style: .continuous)
            .fill(Theme.surface)
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(edge, lineWidth: 1.5))
            .shadow(color: Theme.inkDeep.opacity(0.08), radius: 12, y: 6)
    }
}

// MARK: - The circle feed

/// Everyone else's post for this prayer, one full-width card each, newest
/// first, then made-ups, then whoever is still to post. Scrolls freely with
/// the page, like a feed.
struct CircleFeed: View {
    let page: TodayPage
    let status: TodayPageStatus
    let onEnlarge: (GridEntry) -> Void

    @EnvironmentObject private var state: AppState
    @Environment(\.appNow) private var now

    var body: some View {
        if state.isSoloMode {
            soloCard
        } else if status == .upcoming {
            note("Your circle's \(page.title) photos show up here once it opens.")
        } else {
            let entries = feedEntries
            // Lazy: a feed of full-width photo cards is the heaviest thing on
            // the page, and only the ones on screen need building.
            // Posts get full cards; everyone still to pray shares ONE compact
            // card of rows (2026-11-26) — a whole tall card per person was
            // mostly empty space around one line.
            let waiting = entries.filter { $0.state == .waiting }
            let rest = entries.filter { $0.state != .waiting }
            LazyVStack(alignment: .leading, spacing: 14) {
                header(entries)
                if !waiting.isEmpty {
                    WaitingCard(entries: waiting, page: page, nudgeAllowed: nudgeAllowed)
                }
                // Everyone who prayed, as ONE story-style card you tap or
                // swipe through (2026-11-26) — the full-screen viewer's
                // interface brought into the feed, so nobody has to open a
                // photo and then page. Made-ups and misses sit as quiet rows
                // under it.
                let posts = rest.filter { if case .posted = $0.state { return true }; return false }
                let others = rest.filter { if case .posted = $0.state { return false }; return true }
                if !posts.isEmpty || !others.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        if !posts.isEmpty {
                            PrayedCarousel(entries: posts, onEnlarge: onEnlarge)
                        }
                        ForEach(Array(others.enumerated()), id: \.element.id) { i, entry in
                            if i > 0 || !posts.isEmpty { Divider().padding(.vertical, 12) }
                            QuietFeedRow(entry: entry)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardStyle()
                }
            }
        }
    }

    /// The Today screen's own nudge gate — the widget's `waiting[]` reads the
    /// same function, so the two surfaces cannot name different people.
    private var nudgeAllowed: Bool {
        WidgetSnapshotBuilder.nudgesAllowed(window: page.window,
                                            isCarryOver: page.isYesterdayIsha, now: now)
            && !state.isExcused(prayer: page.prayer, dayKey: page.dayKey)
    }

    private var feedEntries: [GridEntry] {
        let others = state.gridEntries(for: page.prayer, dayKey: page.dayKey)
            .filter { !$0.member.isYou && $0.state != .excused }
        func rank(_ entry: GridEntry) -> (Int, Date) {
            switch entry.state {
            case .posted(_, _, let at): return (0, at)
            case .qada(let at): return (1, at)
            case .waiting: return (2, .distantPast)
            default: return (3, .distantPast)
            }
        }
        return others.sorted {
            let a = rank($0), b = rank($1)
            return a.0 != b.0 ? a.0 < b.0 : a.1 > b.1
        }
    }

    private func header(_ entries: [GridEntry]) -> some View {
        let prayed = entries.filter {
            switch $0.state {
            case .posted, .qada: return true
            default: return false
            }
        }.count
        return HStack(alignment: .firstTextBaseline) {
            Text("YOUR CIRCLE AT \(page.title.uppercased())")
                .font(Theme.sans(12, .heavy))
                .foregroundStyle(Theme.inkMuted)
            Spacer()
            Text("\(prayed) of \(entries.count) prayed")
                .font(Theme.sans(12, .bold))
                .foregroundStyle(Color(hex: 0x1F8A50))
        }
        .padding(.horizontal, 2)
        .padding(.top, 8)
    }

    private var soloCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Pray with your people 🤝")
                .font(Theme.sans(16, .heavy))
                .foregroundStyle(Theme.inkDeep)
            Text("Start a circle from the Circle tab, and everyone's \(page.title) photos show up here.")
                .font(Theme.sans(13, .semibold))
                .foregroundStyle(Theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(Theme.sans(13, .semibold))
            .foregroundStyle(Theme.inkMuted)
            .frame(maxWidth: .infinity)
            .multilineTextAlignment(.center)
            .padding(.vertical, 20)
    }
}

/// One friend in the feed.
struct FeedCard: View {
    let entry: GridEntry
    let page: TodayPage
    let nudgeAllowed: Bool
    let onEnlarge: (GridEntry) -> Void

    @EnvironmentObject private var state: AppState
    @Environment(\.appNow) private var now

    var body: some View {
        switch entry.state {
        case .posted(_, let tier, let at):
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    avatar
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.member.name)
                            .font(Theme.sans(16, .heavy))
                            .foregroundStyle(Theme.inkDeep)
                        // Time and place here, small — not painted across the
                        // photo in 50pt type (2026-11-26).
                        Text(HomeTimeFormat.clock(at))
                        .font(Theme.sans(12.5, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                        .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    // No "On time!" / "Getting late" verdict on a FRIEND's
                    // prayer (2026-11-26): the feed is for praying together,
                    // not grading each other. Their score still counts on the
                    // leaderboard; your own card still shows your tier.
                }
                GeometryReader { geo in
                    PhotoSquare(entry: entry, size: geo.size.width, bare: true)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                // Square, the shape the photo is stored in, so nothing is
                // cropped away.
                .aspectRatio(1, contentMode: .fit)
                .contentShape(Rectangle())
                .onTapGesture { onEnlarge(entry) }
                .overlay(alignment: .topLeading) {
                    if let place = entry.placeLabel {
                        TappablePlacePill(label: place, latitude: entry.latitude,
                                          longitude: entry.longitude, precise: entry.placePrecise)
                            .padding(10)
                    }
                }
                if let caption = entry.caption, !caption.isEmpty {
                    Text(caption)
                        .font(Theme.sans(14.5, .semibold))
                        .foregroundStyle(Theme.inkDeep)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 2)
                }
            }
        case .qada(let at):
            statusCard(emoji: entry.member.emoji,
                       title: "\(entry.member.name) made it up",
                       subtitle: "Logged \(HomeTimeFormat.clock(at)) 💙",
                       colors: [Color(hex: 0xE8EEFC), Color(hex: 0xC9D6F6)]) { EmptyView() }
        case .waiting:
            statusCard(emoji: entry.member.emoji,
                       title: "\(entry.member.name) hasn't posted yet",
                       subtitle: minutesIn,
                       colors: [Color(hex: 0xDCEFE2), Color(hex: 0xC4E2CF)]) {
                if nudgeAllowed {
                    VStack(spacing: 6) {
                        NudgeChip(member: entry.member, prayer: page.prayer, dayKey: page.dayKey)
                        if !state.nudgesSent.contains(state.nudgeKey(member: entry.member,
                                                                     prayer: page.prayer,
                                                                     dayKey: page.dayKey)) {
                            Text("Sends \(entry.member.name) a gentle reminder")
                                .font(Theme.sans(11.5, .semibold))
                                .foregroundStyle(Theme.inkMuted)
                        }
                    }
                    .padding(.top, 4)
                }
            }
        case .missed, .excused:
            statusCard(emoji: entry.member.emoji,
                       title: "\(entry.member.name) didn't log it",
                       subtitle: "A make-up still counts 💙",
                       colors: [Color(hex: 0xE4E8E5), Color(hex: 0xC9CFCB)]) { EmptyView() }
        }
    }

    private var avatar: some View {
        Text(entry.member.emoji)
            .font(.system(size: 19))
            .frame(width: 38, height: 38)
            .background(Circle().fill(Theme.surface))
            .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
    }

    private var minutesIn: String {
        guard let start = page.start, now > start else { return "Still time to pray" }
        let minutes = Int(now.timeIntervalSince(start) / 60)
        if minutes < 60 { return "\(minutes) minutes into \(page.title)" }
        return "\(minutes / 60)h \(minutes % 60)m into \(page.title)"
    }

    private func statusCard<Extra: View>(emoji: String, title: String, subtitle: String,
                                         colors: [Color],
                                         @ViewBuilder extra: () -> Extra) -> some View {
        VStack(spacing: 8) {
            Text(emoji).font(.system(size: 44))
            Text(title)
                .font(Theme.sans(17, .heavy))
                .foregroundStyle(Theme.inkDeep)
                .multilineTextAlignment(.center)
            Text(subtitle)
                .font(Theme.sans(13, .semibold))
                .foregroundStyle(Theme.inkMuted)
            extra()
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
        .padding(.horizontal, 20)
        .background(RoundedRectangle(cornerRadius: 28, style: .continuous)
            .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)))
    }
}


/// The circle's posts for one prayer as a single card: who / when / where on
/// top, one large square photo, the caption, then dots and the next and
/// previous person by name. Swipe the photo or tap its left / right half to
/// move; the corner button opens the full-screen viewer.
struct PrayedCarousel: View {
    let entries: [GridEntry]
    let onEnlarge: (GridEntry) -> Void
    /// What the header and the next / previous buttons call an entry, and
    /// the emoji in its avatar. Default: the friend. Journey's day page
    /// passes the PRAYER instead, since every photo there is yours.
    var name: ((GridEntry) -> String)? = nil
    var emoji: ((GridEntry) -> String)? = nil
    /// Something to put in the photo's top-right corner (Journey: the star).
    var accessory: ((GridEntry) -> AnyView)? = nil

    private func nameOf(_ e: GridEntry) -> String { name?(e) ?? e.member.name }

    @State private var index = 0
    @State private var position: Int? = 0

    private var current: Int { min(index, entries.count - 1) }
    private var entry: GridEntry { entries[current] }
    private var many: Bool { entries.count > 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            GeometryReader { geo in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        ForEach(entries.indices, id: \.self) { i in
                            StoryPhoto(entry: entries[i])
                                .frame(width: geo.size.width, height: geo.size.height)
                                .overlay(alignment: .bottom) { captionOverlay(entries[i]) }
                                .overlay(alignment: .topTrailing) { accessory?(entries[i]) }
                                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                .contentShape(Rectangle())
                                // Tap the left / right half to step, like a
                                // story; on the photo itself so swipes still
                                // reach the scroll view.
                                .onTapGesture { loc in
                                    guard many else { return }
                                    step(loc.x < geo.size.width / 2 ? -1 : 1)
                                }
                                .overlay(alignment: .topLeading) {
                                    if let place = entries[i].placeLabel {
                                        TappablePlacePill(label: place, latitude: entries[i].latitude,
                                                          longitude: entries[i].longitude,
                                                          precise: entries[i].placePrecise)
                                            .padding(12)
                                    }
                                }
                                .id(i)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $position)
                .scrollDisabled(!many)
                .onScrollGeometryChange(for: Int.self) { g in
                    guard g.containerSize.width > 0 else { return 0 }
                    return Int((g.contentOffset.x / g.containerSize.width).rounded())
                } action: { _, page in
                    let p = min(max(page, 0), entries.count - 1)
                    guard p != index else { return }
                    UISelectionFeedbackGenerator().selectionChanged()
                    withAnimation(.easeInOut(duration: 0.22)) { index = p }
                }
            }
            // Tall, like the full-screen viewer (2026-11-26): the large
            // view IS the feed, so there is no expand button to find.
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .background(GeometryReader { g in
                Color.clear.preference(key: CarouselFramesKey.self, value: [g.frame(in: .global)])
            })
            if many { pager }
        }
        .onChange(of: entries.count) { _, n in
            if index >= n { index = max(0, n - 1); position = index }
        }
    }

    /// The caption ON the photo, story-style (2026-11-26): white over a soft
    /// dark fade at the bottom, up to four lines. It rides with its own
    /// photo as you swipe, and the card stays one height for every post.
    @ViewBuilder
    private func captionOverlay(_ e: GridEntry) -> some View {
        if let caption = e.caption, !caption.isEmpty {
            Text(caption)
                .font(Theme.sans(16, .semibold))
                .foregroundStyle(.white)
                // Four lines hold the server's full 140 at this size, so a
                // caption is never cut off with "…".
                .lineLimit(4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, 48)
                .padding(.bottom, 16)
                .background(LinearGradient(colors: [.black.opacity(0), .black.opacity(0.55)],
                                           startPoint: .top, endPoint: .bottom))
                .allowsHitTesting(false)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text(emoji?(entry) ?? entry.member.emoji)
                .font(.system(size: 19))
                .frame(width: 38, height: 38)
                .background(Circle().fill(Theme.surface))
                .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
            VStack(alignment: .leading, spacing: 1) {
                Text(nameOf(entry))
                    .font(Theme.sans(16, .heavy))
                    .foregroundStyle(Theme.inkDeep)
                HStack(spacing: 6) {
                    if case .posted(_, _, let at) = entry.state {
                        Text(HomeTimeFormat.clock(at))
                    }
                }
                .font(Theme.sans(12.5, .semibold))
                .foregroundStyle(Theme.inkMuted)
                .lineLimit(1)
            }
            .contentTransition(.opacity)
            // No "2 of 2" here (2026-11-26): it read as a repeat of the
            // section's "2 of 2 prayed", and the dots already say where you are.
            Spacer(minLength: 4)
        }
    }

    /// Dots for "there's more", and WHO is either side.
    private var pager: some View {
        HStack {
            pagerButton(name: current > 0 ? nameOf(entries[current - 1]) : nil,
                        leading: true) { step(-1) }
            Spacer()
            HStack(spacing: 5) {
                ForEach(entries.indices, id: \.self) { i in
                    Capsule()
                        .fill(i == current ? Theme.green : Theme.greenSoft)
                        .frame(width: i == current ? 16 : 6, height: 6)
                }
            }
            .animation(Theme.spring, value: current)
            Spacer()
            pagerButton(name: current < entries.count - 1 ? nameOf(entries[current + 1]) : nil,
                        leading: false) { step(1) }
        }
    }

    private func pagerButton(name: String?, leading: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if leading { Image(systemName: "chevron.left") }
                Text(name ?? "").lineLimit(1)
                if !leading { Image(systemName: "chevron.right") }
            }
            .font(Theme.sans(13, .bold))
            .foregroundStyle(Theme.inkDeep)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(Capsule().fill(Theme.bg))
            .contentTransition(.opacity)
        }
        .buttonStyle(.pressable)
        .opacity(name == nil ? 0 : 1)
        .animation(.easeInOut(duration: 0.22), value: name)
        .disabled(name == nil)
        .frame(maxWidth: 120, alignment: leading ? .leading : .trailing)
    }

    private func step(_ delta: Int) {
        let next = current + delta
        guard entries.indices.contains(next) else { return }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.9)) { position = next }
    }
}

struct CarouselFramesKey: PreferenceKey {
    static let defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) {
        value.append(contentsOf: nextValue())
    }
}

/// A friend who made it up or didn't log it: one line, no photo.
struct QuietFeedRow: View {
    let entry: GridEntry

    var body: some View {
        HStack(spacing: 10) {
            Text(entry.member.emoji)
                .font(.system(size: 17))
                .frame(width: 34, height: 34)
                .background(Circle().fill(Theme.bg))
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.member.name)
                    .font(Theme.sans(15, .bold))
                    .foregroundStyle(Theme.inkDeep)
                Text(subtitle)
                    .font(Theme.sans(12.5, .semibold))
                    .foregroundStyle(Theme.inkMuted)
            }
            Spacer(minLength: 0)
        }
    }

    private var subtitle: String {
        switch entry.state {
        case .qada(let at): return "Made it up at \(HomeTimeFormat.clock(at)) 💙"
        default: return "Didn't log it"
        }
    }
}


// MARK: - Live XP stages

/// The window's four XP stages side by side. Passed stages grey out, later
/// ones wait faded, and the current one DRAINS in real time (30fps, not a
/// once-a-second jump) with a glowing edge — a countdown you can see.
struct StageBar: View {
    let window: PrayerWindow
    let tier: LogTier

    private static let stages: [LogTier] = [.onTime, .prayed, .lastCall, .closeCall]

    private var current: Int { Self.stages.firstIndex(of: tier) ?? 3 }
    private var next: LogTier? {
        Self.stages.indices.contains(current + 1) ? Self.stages[current + 1] : nil
    }

    /// ONE bar for the stage you're in (2026-11-26): full when the stage
    /// starts, draining as its time runs out — read like a battery. Gold,
    /// turning amber in the last ten minutes. The full four-stage breakdown
    /// lives in "How scoring works".
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let quarter = window.end.timeIntervalSince(window.start) / 4
            let stageEnd = window.start.addingTimeInterval(quarter * Double(current + 1))
            let secondsLeft = max(0, stageEnd.timeIntervalSince(ctx.date))
            let left = quarter > 0 ? min(1, secondsLeft / quarter) : 0
            let urgent = secondsLeft < 10 * 60
            let fill = urgent ? Theme.amber : Theme.gold
            VStack(spacing: 6) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color(hex: 0x7A5600).opacity(0.12))
                        Capsule()
                            .fill(fill)
                            .frame(width: max(8, geo.size.width * left))
                            .animation(.linear(duration: 1), value: left)
                    }
                }
                .frame(height: 10)
                // Both ends of the bar, labelled (restored 2026-11-27: without
                // "now" the bar read as unexplained). In the last part, what
                // comes next is a same-day make-up.
                HStack {
                    Text("+\(tier.xp) now")
                        .font(Theme.sans(12, .heavy))
                        .foregroundStyle(Color(hex: 0x7A5600))
                    Spacer()
                    Text(next.map { "+\($0.xp) next" } ?? "then +\(LogTier.qada.xp) as a make-up")
                        .font(Theme.sans(12, .semibold))
                        .foregroundStyle(Color(hex: 0x7A5600).opacity(0.6))
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("+\(tier.xp) XP now")
    }
}

/// A slow breathing green glow behind the Post button, shown only when the
/// XP is about to drop.
struct UrgentGlow: View {
    var body: some View {
        TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            let phase = (sin(t * 2 * .pi / 2.4) + 1) / 2   // 0…1, 2.4s breath
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Theme.green)
                .blur(radius: 10 + 8 * phase)
                .opacity(0.25 + 0.35 * phase)
                .scaleEffect(1 + 0.03 * phase)
        }
    }
}



/// Where a photo was taken, as a small pill in its top-left corner
/// (2026-11-28) — the same on your own card and in friends' feed cards.
struct PlacePill: View {
    let label: String
    /// A small chevron says "tap to see it on a map".
    var showsChevron = false
    var body: some View {
        HStack(spacing: 4) {
            Text(label).lineLimit(1)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .heavy))
                    .opacity(0.8)
            }
        }
        .font(Theme.sans(12.5, .bold))
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(.black.opacity(0.35)))
    }
}

/// "Prayed in jamaat?" under your own quick post (2026-11-28) — asked once,
/// answerable until the window closes. It says what a Yes is worth when it
/// is worth something (jamaat is a floor, so an on-time post gains nothing).
struct JamaatQuestion: View {
    let log: PrayerLog
    @EnvironmentObject private var state: AppState

    private var isJumma: Bool { GameEngine.isJumma(prayer: log.prayer, date: log.loggedAt) }
    private var lift: Int { GameEngine.prayerXP(tier: log.tier, jamaat: true) - log.xp }

    var body: some View {
        HStack(spacing: 10) {
            Text("🕌").font(.system(size: 20))
            VStack(alignment: .leading, spacing: 1) {
                Text(isJumma ? "Prayed Jumma?" : "Prayed in jamaat?")
                    .font(Theme.sans(14.5, .bold))
                    .foregroundStyle(Theme.inkDeep)
                if lift > 0 {
                    Text("Yes lifts this to +\(log.xp + lift) XP")
                        .font(Theme.sans(11.5, .semibold))
                        .foregroundStyle(Theme.green)
                }
            }
            Spacer(minLength: 6)
            answer("No", filled: false) { state.setJamaat(id: log.id, false) }
            answer("Yes", filled: true) { state.setJamaat(id: log.id, true) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Theme.bg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func answer(_ title: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: filled ? .medium : .light).impactOccurred()
            withAnimation(Theme.spring) { action() }
        } label: {
            Text(title)
                .font(Theme.sans(13.5, .bold))
                .foregroundStyle(filled ? .white : Theme.green)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(Capsule().fill(filled ? Theme.green : .clear))
                .overlay(Capsule().strokeBorder(Theme.green.opacity(filled ? 0 : 0.5), lineWidth: 1.5))
        }
        .buttonStyle(.pressable)
    }
}

/// Everyone still to pray this prayer, one row each: who, how long it's been,
/// and a small Nudge on the right that becomes a quiet "Sent" once used.
struct WaitingCard: View {
    let entries: [GridEntry]
    let page: TodayPage
    let nudgeAllowed: Bool

    @EnvironmentObject private var state: AppState
    @Environment(\.appNow) private var now

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Still to pray")
                    .font(Theme.sans(14, .bold))
                    .foregroundStyle(Theme.inkDeep)
                Spacer()
                Text(sinceOpen)
                    .font(Theme.sans(12, .semibold))
                    .foregroundStyle(Theme.inkMuted)
            }
            .padding(.bottom, 6)
            ForEach(Array(entries.enumerated()), id: \.element.id) { i, entry in
                if i > 0 { Divider().padding(.leading, 48) }
                row(entry)
            }
            if nudgeAllowed {
                Text("A nudge sends them a gentle reminder.")
                    .font(Theme.sans(11.5, .semibold))
                    .foregroundStyle(Theme.inkMuted)
                    .padding(.top, 8)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private func row(_ entry: GridEntry) -> some View {
        let sent = state.nudgesSent.contains(state.nudgeKey(member: entry.member,
                                                           prayer: page.prayer,
                                                           dayKey: page.dayKey))
        return HStack(spacing: 12) {
            Text(entry.member.emoji)
                .font(.system(size: 20))
                .frame(width: 36, height: 36)
                .background(Circle().fill(Theme.bg))
            Text(entry.member.name)
                .font(Theme.sans(15, .semibold))
                .foregroundStyle(Theme.inkDeep)
            Spacer(minLength: 8)
            if nudgeAllowed {
                let key = state.nudgeKey(member: entry.member, prayer: page.prayer, dayKey: page.dayKey)
                if sent {
                    Label("Sent", systemImage: "paperplane.fill")
                        .font(Theme.sans(12.5, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                } else if state.pendingNudgeKeys.contains(key) {
                    // The grace window: nothing has gone out yet.
                    Button {
                        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                        withAnimation(Theme.spring) {
                            state.undoNudge(member: entry.member, prayer: page.prayer, dayKey: page.dayKey)
                        }
                    } label: {
                        // One word and a small ring that runs out with the
                        // grace window — no "Sending…" text (2026-11-26).
                        HStack(spacing: 7) {
                            UndoCountdownRing(seconds: AppState.nudgeGraceSeconds)
                                .frame(width: 14, height: 14)
                            Text("Undo")
                                .font(Theme.sans(13, .bold))
                                .foregroundStyle(Theme.green)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().strokeBorder(Theme.green.opacity(0.5), lineWidth: 1.5))
                    }
                    .buttonStyle(.pressable)
                    .transition(.opacity)
                } else {
                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        withAnimation(Theme.spring) {
                            state.queueNudge(to: entry.member, prayer: page.prayer, dayKey: page.dayKey)
                        }
                    } label: {
                        Text("👋 Nudge")
                            .font(Theme.sans(13, .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(Theme.green))
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel("Nudge \(entry.member.name)")
                }
            }
        }
        .padding(.vertical, 8)
    }

    private var sinceOpen: String {
        guard let start = page.start, now > start else { return "" }
        let m = Int(now.timeIntervalSince(start) / 60)
        return m < 60 ? "\(m)m into \(page.title)" : "\(m / 60)h \(m % 60)m into \(page.title)"
    }
}



/// A ring that empties over `seconds` once shown — the undo window, visible.
struct UndoCountdownRing: View {
    let seconds: Double
    @State private var left: CGFloat = 1

    var body: some View {
        ZStack {
            Circle().stroke(Theme.greenSoft, lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: left)
                .stroke(Theme.green, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .onAppear {
            withAnimation(.linear(duration: seconds)) { left = 0 }
        }
    }
}
