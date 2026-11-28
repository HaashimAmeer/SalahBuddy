import SwiftUI

// MARK: - Tap-to-enlarge detail (v3.8 — design session)

/// What HomeView needs to show the centered enlarge modal.
struct EnlargedPost: Identifiable, Equatable {
    let entry: GridEntry
    let prayer: Prayer
    var id: String { entry.id }
    static func == (l: EnlargedPost, r: EnlargedPost) -> Bool { l.id == r.id }
}

/// Tapping a square pops this open IN PLACE (inside `CenteredModal`, which
/// supplies the dim + close X) — the photo larger, with the details taken off
/// the small tile (location, full time, tier). No scrolling.
struct PrayerPhotoDetailContent: View {
    let entry: GridEntry
    let prayer: Prayer
    /// When set, a close button sits on the photo's corner — attached to the
    /// thing it closes, not floating in the screen's (2026-11-26).
    var onClose: (() -> Void)? = nil
    @State private var image: UIImage?

    /// The photo, then who / when / where under it, laid out to sit on the
    /// dark backdrop of `PhotoViewer` (2026-11-26: the white pop-up with a
    /// "You" title and two chips read as bland).
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            photo
                .overlay(alignment: .topTrailing) {
                    if let onClose {
                        Button(action: onClose) {
                            Image(systemName: "xmark")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 34, height: 34)
                                .background(Circle().fill(.black.opacity(0.45)))
                        }
                        .buttonStyle(.pressable)
                        .padding(12)
                        .accessibilityLabel("Close")
                    }
                }
                .shadow(color: .black.opacity(0.35), radius: 24, y: 10)

            HStack(spacing: 12) {
                Text(entry.member.emoji)
                    .font(.system(size: 22))
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(.white.opacity(0.14)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.member.isYou ? "You" : entry.member.name)
                        .font(Theme.sans(19, .heavy))
                        .foregroundStyle(.white)
                    if case .posted(_, _, let at) = entry.state {
                        Text("\(prayer.emoji) \(prayer.displayName) at \(at.formatted(date: .omitted, time: .shortened))")
                            .font(Theme.sans(13.5, .semibold))
                            .foregroundStyle(.white.opacity(0.75))
                    }
                }
                Spacer(minLength: 0)
                if let place = entry.placeLabel {
                    Text(place)
                        .font(Theme.sans(13, .bold))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(1)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(.white.opacity(0.14)))
                }
                if entry.member.isYou, case .posted(_, let tier, _) = entry.state {
                    Text(tier.label)
                        .font(Theme.sans(12.5, .heavy))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Theme.color(for: .inWindow(tier))))
                }
            }

            if let caption = entry.caption, !caption.isEmpty {
                Text("“\(caption)”")
                    .font(Theme.sans(16, .semibold))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var photo: some View {
        Group {
            switch entry.state {
            case .posted(.photo(let filename), _, _):
                Group {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        Theme.greenSoft.opacity(0.5)
                    }
                }
                .task(id: filename) {
                    let name = filename
                    image = await Task.detached(priority: .userInitiated) {
                        PhotoStore.load(name)
                    }.value
                }
            case .posted(.illustration(let seed), _, _):
                IllustratedPrayerCard(seed: seed)
            default:
                Theme.greenSoft.opacity(0.5)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var detailRow: some View {
        HStack(spacing: 8) {
            if case .posted(_, let tier, let at) = entry.state {
                chip(tier.label, Theme.color(for: .inWindow(tier)))
                chip(at.formatted(date: .omitted, time: .shortened), Theme.inkMuted)
            }
            if let place = entry.placeLabel {
                chip(place, Theme.qadaBlue)
            }
        }
    }

    private func chip(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(Theme.sans(12.5, .bold))
            .foregroundStyle(color)
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(Capsule().fill(color.opacity(0.14)))
            .lineLimit(1)
    }
}

// MARK: - Make-up (qada) section

/// Today's passed-unlogged prayers as small tap-only rows, with gentle
/// "you missed out" copy — no shaming, no red.
struct MakeUpSection: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        // v3.6: per-prayer excuse — a miss from BEFORE a mid-day break started
        // is still make-up-able.
        let prayers = state.makeUpPrayers.filter {
            !state.isExcused(prayer: $0, dayKey: state.todayKey)
        }
        if !prayers.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(state.makeUpIsBeforeJoiningOnly ? "Already prayed today?" : "Make up")
                    .font(Theme.sans(13, .bold))
                    .foregroundStyle(Theme.inkMuted)
                    .textCase(.uppercase)

                // Day one asks a question; every other day states a fact. The
                // rows underneath are identical either way.
                if state.makeUpIsBeforeJoiningOnly {
                    Text("Add the ones you've already prayed today — they still count 💙")
                        .font(Theme.sans(13, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                } else if state.missedOutXPToday > 0 {
                    Text("You missed out on +\(state.missedOutXPToday) XP today — a make-up still counts 💙")
                        .font(Theme.sans(13, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                ForEach(prayers) { prayer in
                    row(for: prayer)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .cardStyle()
        }
    }

    private func row(for prayer: Prayer) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(Theme.spring) { state.logQada(prayer) }
        } label: {
            HStack(spacing: 10) {
                Text(prayer.emoji)
                Text("Make up \(prayer.displayName)")
                    .font(Theme.sans(15, .semibold))
                    .foregroundStyle(Theme.inkDeep)
                Spacer(minLength: 8)
                Text("+\(LogTier.qada.xp) XP")
                    .font(Theme.sans(13, .bold))
                    .foregroundStyle(Theme.qadaBlue)
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.qadaBlue)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Theme.qadaBlue.opacity(0.08))
            )
        }
        .buttonStyle(.pressable)
    }
}

/// One friend's nudge chip — emoji + name + a wave; flips to "✓" once sent.
struct NudgeChip: View {
    let member: CircleMember
    let prayer: Prayer
    let dayKey: String

    @EnvironmentObject private var state: AppState

    private var sent: Bool {
        state.nudgesSent.contains(state.nudgeKey(member: member, prayer: prayer, dayKey: dayKey))
    }

    var body: some View {
        Button {
            guard !sent else { return }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            withAnimation(Theme.spring) {
                state.queueNudge(to: member, prayer: prayer, dayKey: dayKey)
            }
        } label: {
            // Says what it DOES (2026-11-26): it was the friend's name and a
            // 👋, which read as a name tag, not a button.
            Group {
                if sent {
                    // Once sent it stops being a button: a quiet line, not a
                    // ticked pill.
                    Label("Reminder sent", systemImage: "paperplane.fill")
                        .font(Theme.sans(13, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                        .padding(.vertical, 9)
                } else {
                    HStack(spacing: 6) {
                        Text("👋").font(.system(size: 14))
                        Text("Nudge \(member.name)")
                            .font(Theme.sans(14, .bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(Capsule().fill(Theme.green))
                }
            }
        }
        .buttonStyle(.pressable)
        .disabled(sent)
    }
}

// MARK: - Travel mode (v3.3)
// v3.6: the manual travel toggle and the "Can't pray right now?" entry moved
// to Settings (design session) — they're occasional, not everyday actions.
// Only the location-based auto-suggestion stays on Today.

/// v4: the device crossed several timezones since it last looked.
///
/// Distinct from `TravelSuggestionBanner` below, which fires on DISTANCE from
/// your saved home and only ever offers to combine prayers. This one fires on
/// the clock moving, and its job is to say the two things a traveller actually
/// wants to know on landing: the times you are looking at are the local ones
/// now, and the day you spent in the air is not going to cost you a streak.
/// HomeView shows one or the other, never both — two travel banners stacked
/// would be noise at precisely the moment someone is tired and disoriented.
struct TimeZoneChangeBanner: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject private var location = LocationProvider.shared

    var body: some View {
        if let notice = state.pendingTravelNotice {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "globe")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Theme.qadaBlue)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(headline)
                            .font(Theme.sans(13, .bold))
                            .foregroundStyle(Theme.inkDeep)
                        Text("Your streak is safe for the days you were crossing.")
                            .font(Theme.sans(11.5, .semibold))
                            .foregroundStyle(Theme.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                }

                HStack(spacing: 14) {
                    if !state.isTraveling {
                        Button("Combine prayers") {
                            withAnimation(Theme.spring) {
                                state.setTraveling(true)
                                state.pendingTravelNotice = nil
                            }
                        }
                        .font(Theme.sans(13, .bold))
                        .foregroundStyle(Theme.green)
                        .buttonStyle(.pressable)
                    }
                    Button("Got it") {
                        withAnimation(Theme.spring) { state.pendingTravelNotice = nil }
                    }
                    .font(Theme.sans(13, .semibold))
                    .foregroundStyle(Theme.inkMuted)
                    .buttonStyle(.pressable)
                    Spacer(minLength: 0)
                }
                .id(notice.id)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle()
        }
    }

    /// Name the place when CoreLocation knows it; otherwise say the true thing
    /// without pretending to know where "here" is.
    private var headline: String {
        if let place = location.placeName ?? nonEmptyFallback {
            return "Prayer times now follow \(place)"
        }
        return "Prayer times updated for your new timezone"
    }

    private var nonEmptyFallback: String? {
        let name = state.settings.locationName
        return name.isEmpty ? nil : name
    }
}

/// Auto-suggestion banner: shows when you're far from your saved Home.
struct TravelSuggestionBanner: View {
    @EnvironmentObject private var state: AppState
    @Binding var dismissed: Bool

    var body: some View {
        if !dismissed, !state.isTraveling, state.shouldSuggestTravel() {
            HStack(spacing: 10) {
                Image(systemName: "airplane")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Theme.qadaBlue)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Looks like you're away from home")
                        .font(Theme.sans(13, .bold))
                        .foregroundStyle(Theme.inkDeep)
                    Text("Combine prayers while you travel?")
                        .font(Theme.sans(11.5, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                }
                Spacer(minLength: 8)
                Button("Not now") { withAnimation(Theme.spring) { dismissed = true } }
                    .font(Theme.sans(12, .semibold))
                    .foregroundStyle(Theme.inkMuted)
                    .buttonStyle(.pressable)
                Button("Enable") {
                    withAnimation(Theme.spring) { state.setTraveling(true) }
                }
                .font(Theme.sans(13, .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Capsule().fill(Theme.qadaBlue))
                .buttonStyle(.pressable)
            }
            .padding(12)
            .background(Theme.qadaBlue.opacity(0.10),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

// MARK: - Excused-day footer
// v3.6: gone from Today — the "Can't pray right now?" flow lives in Settings
// (BreakAndTravelCard), and resuming asks WHEN you started praying again
// (ResumeSheet in Views/Recovery).


/// Story-style photo viewer (2026-11-26). The photo shows WHOLE in the
/// middle, with a blurred copy of itself filling the screen behind it; who /
/// when on top, caption and place under it. The ways to move are drawn, not
/// guessed: a grabber says "swipe down to close", and with more than one post
/// there are ‹ › buttons and an "n of m" between them (tapping the photo's
/// left / right half does the same).
struct PhotoViewer: View {
    let entries: [GridEntry]
    let prayer: Prayer
    /// Each photo's own prayer when the set spans several (a day, a week,
    /// starred) — 2026-11-27: the header said the first photo's prayer for
    /// every photo after it.
    var prayerByEntry: [String: Prayer] = [:]
    /// Photos from different days (a week, starred) show the day too.
    var showsDate = false
    let onClose: () -> Void

    @State private var index: Int
    @State private var position: Int?
    @State private var dragY: CGFloat = 0

    init(entries: [GridEntry], start: GridEntry, prayer: Prayer,
         prayerByEntry: [String: Prayer] = [:], showsDate: Bool = false,
         onClose: @escaping () -> Void) {
        self.prayerByEntry = prayerByEntry
        self.showsDate = showsDate
        let posted = entries.filter { if case .posted = $0.state { return true }; return false }
        let list = posted.isEmpty ? [start] : posted
        self.entries = list
        self.prayer = prayer
        self.onClose = onClose
        let first = list.firstIndex { $0.id == start.id } ?? 0
        _index = State(initialValue: first)
        _position = State(initialValue: first)
    }

    private var entry: GridEntry { entries[min(index, entries.count - 1)] }
    private var many: Bool { entries.count > 1 }

    var body: some View {
        ZStack {
            // A fixed dark ground. It used to be the photo re-blurred at full
            // screen on every swipe, which is most of what stuttered.
            LinearGradient(colors: [Color(hex: 0x1A2420), Color(hex: 0x0B0F0D)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            VStack(spacing: 14) {
                header
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 10)
                // Native paging (2026-11-26): every photo laid side by side,
                // the system doing the finger-following, snapping and
                // momentum. Neighbours are already loaded when you arrive.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        ForEach(entries.indices, id: \.self) { i in
                            StoryPhoto(entry: entries[i])
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                                .padding(.horizontal, 20)
                                .containerRelativeFrame(.horizontal)
                                .id(i)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $position)
                .scrollDisabled(!many)
                // The page counts as changed once it is past HALFWAY — the
                // name, dots and buttons move with your finger instead of
                // popping in after the scroll has settled.
                .onScrollGeometryChange(for: Int.self) { geo in
                    guard geo.containerSize.width > 0 else { return 0 }
                    return Int((geo.contentOffset.x / geo.containerSize.width).rounded())
                } action: { _, page in
                    let p = min(max(page, 0), entries.count - 1)
                    guard p != index else { return }
                    UISelectionFeedbackGenerator().selectionChanged()
                    withAnimation(.easeInOut(duration: 0.22)) { index = p }
                }
                if let caption = entry.caption, !caption.isEmpty {
                    Text(caption)
                        .font(Theme.sans(17, .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 20)
                }
                if many { pager.padding(.horizontal, 20) }
            }
            .padding(.bottom, 8)
        }
        .offset(y: max(0, dragY))
        // Typed out: Xcode 26.3 (GitHub's runner) calls the untyped form ambiguous.
        .opacity(Double(1 - min(CGFloat(0.4), max(CGFloat(0), dragY) / CGFloat(600))))
        // Down to close. Only a clearly vertical drag counts, so it never
        // fights the sideways paging.
        .simultaneousGesture(
            DragGesture(minimumDistance: 20)
                .onChanged { v in
                    guard v.translation.height > abs(v.translation.width) * 1.4 else { return }
                    dragY = v.translation.height
                }
                .onEnded { v in
                    if dragY > 120 { close() }
                    else { withAnimation(Theme.spring) { dragY = 0 } }
                })
        .transition(.opacity)
    }

    /// A friend's name says whose photo is next; your own name says nothing
    /// (2026-11-27: "Haashim >" through a set of only your photos).
    private func pagerName(_ e: GridEntry, fallback: String) -> String {
        e.member.isYou ? fallback : e.member.name
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text(entry.member.emoji)
                .font(.system(size: 18))
                .frame(width: 40, height: 40)
                .background(Circle().fill(.white.opacity(0.2)))
            VStack(alignment: .leading, spacing: 1) {
                // Name with the time beside it, then the prayer and place as
                // small chips — not one "A · B · C" string (2026-11-26).
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(entry.member.isYou ? "You" : entry.member.name)
                        .font(Theme.sans(17, .heavy))
                        .contentTransition(.opacity)
                    if case .posted(_, _, let at) = entry.state {
                        Text(showsDate ? at.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
                                       : at.formatted(date: .omitted, time: .shortened))
                            .font(Theme.sans(13, .semibold))
                            .opacity(0.7)
                            .contentTransition(.opacity)
                    }
                }
                HStack(spacing: 14) {
                    let shown = prayerByEntry[entry.id] ?? prayer
                    infoChip("\(shown.emoji) \(shown.displayName)")
                    if let place = entry.placeLabel { infoChip(place) }
                }
            }
            Spacer()
            Button { close() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .bold))
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(.white.opacity(0.18)))
            }
            .buttonStyle(.pressable)
            .accessibilityLabel("Close")
        }
        .foregroundStyle(.white)
    }

    /// Plain icon + text, no capsule — the pills read as buttons.
    private func infoChip(_ text: String) -> some View {
        Text(text)
            .font(Theme.sans(13, .semibold))
            .opacity(0.85)
            .lineLimit(1)
    }

    /// Dots say "there's more, sideways"; the buttons say WHO is next.
    private var pager: some View {
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                ForEach(entries.indices, id: \.self) { i in
                    Capsule()
                        .fill(.white.opacity(i == index ? 0.95 : 0.35))
                        .frame(width: i == index ? 18 : 7, height: 7)
                }
            }
            .animation(Theme.spring, value: index)
            HStack {
                pagerButton(name: index > 0 ? pagerName(entries[index - 1], fallback: "Previous") : nil,
                            leading: true) { step(-1) }
                Spacer()
                pagerButton(name: index < entries.count - 1 ? pagerName(entries[index + 1], fallback: "Next") : nil,
                            leading: false) { step(1) }
            }
        }
    }

    private func pagerButton(name: String?, leading: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if leading { Image(systemName: "chevron.left") }
                Text(name ?? "")
                    .lineLimit(1)
                if !leading { Image(systemName: "chevron.right") }
            }
            .font(Theme.sans(14, .bold))
            .foregroundStyle(.white)
            .contentTransition(.opacity)
            .padding(.horizontal, 16)
            .frame(height: 44)
            .background(Capsule().fill(.white.opacity(0.18)))
        }
        .buttonStyle(.pressable)
        // Fades and settles in rather than appearing in one frame.
        .opacity(name == nil ? 0 : 1)
        .scaleEffect(name == nil ? 0.92 : 1)
        .animation(.easeInOut(duration: 0.22), value: name)
        .disabled(name == nil)
    }

    private func step(_ delta: Int) {
        let next = index + delta
        guard entries.indices.contains(next) else { return }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.9)) { position = next }
    }

    private func close() {
        withAnimation(Theme.spring) { onClose() }
    }
}

/// The picture itself, filling whatever frame it is given.
struct StoryPhoto: View {
    let entry: GridEntry
    @State private var image: UIImage?

    var body: some View {
        switch entry.state {
        case .posted(.photo(let filename), _, _):
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Color.black
                }
            }
            .task(id: filename) {
                let name = filename
                image = await Task.detached(priority: .userInitiated) { PhotoStore.load(name) }.value
            }
        default:
            GeometryReader { geo in
                PhotoSquare(entry: entry, size: max(geo.size.width, geo.size.height), bare: true)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
            }
        }
    }
}


extension ModalHost {
    /// Your own photos in the story viewer, starting at `startFilename` —
    /// Journey's week highlights, starred photos and a day's photos
    /// (2026-11-27), so every photo grid in Journey opens the same way.
    func presentMyPhotos(_ posts: [(prayer: Prayer, entry: GridEntry)],
                         startFilename: String? = nil, startID: String? = nil,
                         showsDate: Bool) {
        let start = posts.first { post in
            if let startID { return post.entry.id == startID }
            if case .posted(.photo(let file), _, _) = post.entry.state { return file == startFilename }
            return false
        } ?? posts.first
        guard let start else { return }
        let prayers = Dictionary(posts.map { ($0.entry.id, $0.prayer) }, uniquingKeysWith: { a, _ in a })
        presentFullScreen {
            PhotoViewer(entries: posts.map(\.entry), start: start.entry, prayer: start.prayer,
                        prayerByEntry: prayers, showsDate: showsDate) { [weak self] in
                self?.dismissFullScreen()
            }
        }
    }
}
