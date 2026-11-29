import SwiftUI
import UIKit

/// The break-card entry point — the Recharge space as a dismissable sheet.
// MARK: - Dhikr tab (v3.8 — permanent, for everyone)

/// The dedicated Dhikr tab: the same Recharge space, always available, with a
/// page header instead of a sheet close button.
struct DhikrView: View {
    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    header
                    RechargeBody()
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("Dhikr")
                .font(Theme.sans(30, .bold))
                .foregroundStyle(Theme.inkDeep)
            Text("📿").font(.system(size: 22))
            Spacer()
        }
        .padding(.top, 16)
    }
}

// MARK: - Shared Recharge body

/// A real digital tasbih counter (unlimited taps) + good-deed prompts. Dhikr
/// and deeds earn XP toward your level and the weekly scoreboard, up to a
/// state-aware daily cap — past it the act keeps going, just without points.
/// Shared by the Dhikr tab and the break-card sheet.
struct RechargeBody: View {
    @EnvironmentObject private var state: AppState

    @State private var pulse = false
    /// Set when a tap finishes a full 33/33/34 round (2026-11-28): the counter
    /// steps aside for a clear "round complete" moment, and the person
    /// chooses whether to go again.
    @State private var roundJustFinished = false

    var body: some View {
        VStack(spacing: 20) {
            intro
            DhikrStatsRow()
            tasbihCard
            xpNote
            AdhkarCard()
            deedsSection
        }
    }

    private var intro: some View {
        Text(state.isOnBreak
             ? "Worship that still counts while you rest. Take your time — none of this is timed."
             : "A little dhikr, any time. Earn a bit of XP — and a lot more than points.")
            .font(Theme.sans(13, .semibold))
            .foregroundStyle(Theme.inkMuted)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Tasbih

    private var tasbihCard: some View {
        let total = state.dhikrToday
        let p = Recharge.position(forTotal: total)
        return VStack(spacing: 14) {
            // Named for what it is: the after-prayer tasbih, 33 / 33 / 34,
            // with the three steps shown so you know where you are.
            HStack {
                Text("After-prayer tasbih")
                    .font(Theme.sans(14, .bold))
                    .foregroundStyle(Theme.inkDeep)
                Spacer()
                HStack(spacing: 5) {
                    ForEach(Recharge.tasbih.indices, id: \.self) { i in
                        Capsule()
                            .fill(i < p.phraseIndex ? Theme.green
                                  : (i == p.phraseIndex ? Theme.green.opacity(0.5) : Theme.greenSoft))
                            .frame(width: i == p.phraseIndex ? 18 : 8, height: 6)
                    }
                }
                .animation(Theme.spring, value: p.phraseIndex)
            }
            VStack(spacing: 4) {
                Text(p.phrase.arabic)
                    .font(Theme.arabic(36, .semibold))
                    .foregroundStyle(Theme.inkDeep)
                Text(p.phrase.translit)
                    .font(Theme.sans(18, .bold))
                    .foregroundStyle(Theme.green)
                Text(p.phrase.meaning)
                    .font(Theme.sans(12, .semibold))
                    .foregroundStyle(Theme.inkMuted)
            }

            if roundJustFinished {
                roundComplete(rounds: total / Recharge.roundTotal)
            } else {
            Button {
                tap(currentPhraseIndex: p.phraseIndex)
            } label: {
                ZStack {
                    Circle().fill(Theme.greenSoft.opacity(0.5))
                    Circle()
                        .trim(from: 0, to: CGFloat(p.inSet) / CGFloat(p.phrase.count))
                        .stroke(Theme.green, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(Theme.spring, value: p.inSet)
                    VStack(spacing: 2) {
                        Text("\(p.inSet)")
                            .font(Theme.sans(56, .heavy))
                            .foregroundStyle(Theme.inkDeep)
                            .contentTransition(.numericText())
                        Text("of \(p.phrase.count)")
                            .font(Theme.sans(14, .bold))
                            .foregroundStyle(Theme.inkMuted)
                    }
                }
                .frame(width: 210, height: 210)
                .scaleEffect(pulse ? 0.96 : 1)
            }
            .buttonStyle(.pressable)

            Text("Tap to count")
                .font(Theme.sans(12, .semibold))
                .foregroundStyle(Theme.inkMuted.opacity(0.8))
            }

        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .cardStyle()
    }

    /// The round's end: a check, how many rounds today, and the choice.
    private func roundComplete(rounds: Int) -> some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().fill(Theme.green)
                VStack(spacing: 4) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 44, weight: .heavy))
                    Text("Round complete")
                        .font(Theme.sans(15, .bold))
                }
                .foregroundStyle(.white)
            }
            .frame(width: 210, height: 210)
            Text(rounds == 1 ? "1 full round today" : "\(rounds) full rounds today")
                .font(Theme.sans(13, .semibold))
                .foregroundStyle(Theme.inkMuted)
            HStack(spacing: 10) {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(Theme.spring) { roundJustFinished = false }
                } label: {
                    Text("Another round")
                        .font(Theme.sans(15, .bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Capsule().fill(Theme.green))
                }
                .buttonStyle(.pressable)
                Button {
                    withAnimation(Theme.spring) { roundJustFinished = false }
                } label: {
                    Text("Done")
                        .font(Theme.sans(15, .bold))
                        .foregroundStyle(Theme.green)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Capsule().strokeBorder(Theme.green.opacity(0.5), lineWidth: 1.5))
                }
                .buttonStyle(.pressable)
            }
        }
        .transition(.scale(scale: 0.9).combined(with: .opacity))
    }

    private func tap(currentPhraseIndex: Int) {
        let before = state.dhikrToday
        state.tapTasbih()
        let after = state.dhikrToday
        let newIndex = Recharge.position(forTotal: after).phraseIndex
        if after / Recharge.roundTotal > before / Recharge.roundTotal {
            // A full round (2026-11-28): success, then a firm knock, and the
            // counter steps aside until they choose to go again.
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 1)
            }
            withAnimation(Theme.spring) { roundJustFinished = true }
        } else if newIndex != currentPhraseIndex {
            // Switched phrase: a double knock, unmistakable from a count
            // without looking at the screen.
            let knock = UIImpactFeedbackGenerator(style: .heavy)
            knock.impactOccurred(intensity: 1)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { knock.impactOccurred(intensity: 1) }
        } else {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        withAnimation(.easeOut(duration: 0.08)) { pulse = true }
        withAnimation(.easeOut(duration: 0.20).delay(0.08)) { pulse = false }
    }

    private var xpNote: some View {
        Group {
            if state.isRecoveryCapped {
                Text("You've reached today's max XP 🤍 — keep going, it's all for Allah now")
            } else {
                Text("+\(state.recoveryXPToday) XP today. Up to \(state.recoveryDisplayCeiling), then it's all for Allah")
            }
        }
        .font(Theme.sans(12.5, .semibold))
        .foregroundStyle(Theme.lilac)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Good deeds

    private var deedsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Good deeds for today")
                .font(Theme.sans(16, .bold))
                .foregroundStyle(Theme.inkDeep)
            Text("A fresh set each day — tap when you've done one, tap again to undo.")
                .font(Theme.sans(12, .semibold))
                .foregroundStyle(Theme.inkMuted)

            // Remote config can replace the list without a build.
            ForEach(RemoteConfig.shared.goodDeeds()) { deed in
                deedRow(deed)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Tapping toggles. A deed is a claim about your own day, not a
    /// transaction, so an accidental tap has to be takeable-back — and the
    /// row is a 66pt target in a scrolling sheet, which is exactly the shape
    /// of thing people brush past. `uncompleteDeed` returns the XP by the same
    /// rules that granted it.
    private func deedRow(_ deed: GoodDeed) -> some View {
        let done = state.deedsDoneToday.contains(deed.id)
        return Button {
            UIImpactFeedbackGenerator(style: done ? .soft : .light).impactOccurred()
            withAnimation(Theme.spring) {
                if done { state.uncompleteDeed(deed.id) } else { state.completeDeed(deed.id) }
            }
        } label: {
            HStack(spacing: 12) {
                Text(deed.emoji).font(.system(size: 22))
                VStack(alignment: .leading, spacing: 2) {
                    Text(deed.title)
                        .font(Theme.sans(15, .semibold))
                        .foregroundStyle(Theme.inkDeep)
                    if let arabic = deed.arabic {
                        Text(arabic)
                            .font(Theme.arabic(17, .medium))
                            .foregroundStyle(Theme.green)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(done ? Theme.green : Theme.mist)
                    .contentTransition(.symbolEffect(.replace))
            }
            .padding(14)
            .background(done ? Theme.greenSoft.opacity(0.6) : Theme.surface,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(done ? Theme.green.opacity(0.4) : Theme.mist.opacity(0.35), lineWidth: 1)
            )
        }
        .buttonStyle(.pressable)
        .accessibilityAddTraits(done ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint(done ? "Double tap to undo" : "Double tap to mark done")
    }
}

// MARK: - Resume sheet (v3.6 — design session)

/// Ends a break by asking WHEN prayers actually resumed — people often start
/// praying again and forget to log for a day, so "just now" isn't always
/// right. Picking a prayer un-excuses today from that prayer onward; "before
/// today" un-excuses the whole day (older days can be edited in Journey).
struct ResumeSheet: View {
    @EnvironmentObject private var state: AppState
    /// Shown as a centred card (`ModalHost`) since 2026-11-26.
    @Environment(\.closeModal) private var dismiss
    @Environment(\.appNow) private var now

    var body: some View {
        VStack(spacing: 16) {
            Text("Welcome back 🌙")
                .font(Theme.sans(22, .bold))
                .foregroundStyle(Theme.inkDeep)
            Text("When did you start praying again? Prayers from then on count today — earlier ones stay excused.")
                .font(Theme.sans(13, .semibold))
                .foregroundStyle(Theme.inkMuted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 8) {
                option(title: "Just now", subtitle: currentPrayerSubtitle, emoji: "✨") {
                    resume(at: state.currentTodayBlock(now: now)?
                        .isYesterdayIsha == false
                        ? state.currentTodayBlock(now: now)?.prayer : nil)
                }
                ForEach(startedPrayers, id: \.self) { prayer in
                    option(title: "Since \(prayer.displayName)",
                           subtitle: windowTime(prayer), emoji: prayer.emoji) {
                        resume(at: prayer)
                    }
                }
                option(title: "Before today", subtitle: "The whole day counts", emoji: "📅") {
                    resume(at: nil)
                }
            }

            Button("Not yet — stay on break") { dismiss() }
                .font(Theme.sans(13, .semibold))
                .foregroundStyle(Theme.inkMuted)
                .buttonStyle(.pressable)
        }
    }

    /// Today's prayers whose windows already opened — the plausible answers.
    private var startedPrayers: [Prayer] {
        guard let schedule = state.todaySchedule else { return [] }
        return schedule.windows
            .filter { $0.start <= now }
            .sorted { $0.start < $1.start }
            .map(\.prayer)
    }

    private var currentPrayerSubtitle: String {
        if let block = state.currentTodayBlock(now: now), !block.isYesterdayIsha {
            return "\(block.prayer.displayName) onward counts"
        }
        return "From here on out"
    }

    private func windowTime(_ prayer: Prayer) -> String {
        guard let window = state.todaySchedule?.window(for: prayer) else { return "" }
        return window.start.formatted(date: .omitted, time: .shortened)
    }

    private func resume(at prayer: Prayer?) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        withAnimation(Theme.spring) { state.resumePrayers(startingAgainAt: prayer) }
        dismiss()
    }

    private func option(title: String, subtitle: String, emoji: String,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(emoji).font(.system(size: 20))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(Theme.sans(15, .bold))
                        .foregroundStyle(Theme.inkDeep)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(Theme.sans(12, .semibold))
                            .foregroundStyle(Theme.inkMuted)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.inkMuted.opacity(0.6))
            }
            .padding(14)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.pressable)
    }
}


/// "When did it start?" — turning a break on (2026-11-26). Today from now
/// is the default; you can pick an earlier prayer today, or a day up to
/// `GameEngine.breakBackdateDays` back for when you open the app late.
/// Prayers from then on are excused, and anything those days did to your
/// streak is given back.
struct BreakStartSheet: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.closeModal) private var dismiss
    @Environment(\.appNow) private var now

    @State private var dayKey: String?
    @State private var prayer: Prayer?

    var body: some View {
        let days = state.breakStartDays
        let day = dayKey ?? days.first ?? state.todayKey
        let prayers = prayers(on: day)
        let chosen = prayer.flatMap { prayers.contains($0) ? $0 : nil } ?? defaultPrayer(on: day, among: prayers)
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Start a break 🌙")
                    .font(Theme.sans(22, .bold))
                    .foregroundStyle(Theme.inkDeep)
                Text("When did it start? Prayers from then on are excused, and your streak is kept.")
                    .font(Theme.sans(13, .semibold))
                    .foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            label("Day")
            HStack(spacing: 6) {
                // Sized to their labels with even padding (2026-11-26) —
                // four equal widths squeezed "Yesterday" edge to edge.
                ForEach(days, id: \.self) { key in
                    chip(dayLabel(key), on: key == day, fill: false) {
                        withAnimation(Theme.spring) { dayKey = key; prayer = nil }
                    }
                }
                Spacer(minLength: 0)
            }

            label("Starting from")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 6)], spacing: 6) {
                ForEach(prayers, id: \.self) { p in
                    chip("\(p.emoji) \(p.displayName)", on: p == chosen) {
                        withAnimation(Theme.spring) { prayer = p }
                    }
                }
            }

            ChunkyButton(title: "Start break", color: Theme.lilac, isEnabled: chosen != nil) {
                guard let chosen else { return }
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                withAnimation(Theme.spring) {
                    state.startBreak(from: AppState.BreakStart(dayKey: day, prayer: chosen))
                }
                dismiss()
            }
            .padding(.top, 4)
        }
    }

    /// Past days offer all five; today offers the prayers whose windows have
    /// opened (a break cannot start at a prayer that hasn't come yet — that
    /// is just "now").
    private func prayers(on day: String) -> [Prayer] {
        guard day == state.todayKey else { return Prayer.allCases }
        guard let schedule = state.todaySchedule else { return Prayer.allCases }
        let open = schedule.windows.filter { $0.start <= now }.sorted { $0.start < $1.start }.map(\.prayer)
        return open.isEmpty ? [Prayer.allCases.first!] : open
    }

    /// Today: the prayer you're in. An earlier day: its first prayer.
    private func defaultPrayer(on day: String, among prayers: [Prayer]) -> Prayer? {
        day == state.todayKey ? prayers.last : prayers.first
    }

    private func dayLabel(_ key: String) -> String {
        if key == state.todayKey { return "Today" }
        guard let date = AppClock.date(fromDayKey: key) else { return key }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.abbreviated))
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(Theme.sans(12.5, .bold))
            .foregroundStyle(Theme.inkMuted)
            .padding(.bottom, -8)
    }

    private func chip(_ text: String, on: Bool, fill: Bool = true,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(Theme.sans(13.5, on ? .bold : .semibold))
                .foregroundStyle(on ? Color(hex: 0x4B3470) : Theme.inkMuted)
                .lineLimit(1)
                .fixedSize()
                .frame(maxWidth: fill ? .infinity : nil)
                .padding(.horizontal, fill ? 8 : 14)
                .padding(.vertical, 10)
                .background(on ? Theme.lilac.opacity(0.18) : Theme.bg,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(on ? Theme.lilac : .clear, lineWidth: 1.5))
        }
        .buttonStyle(.pressable)
    }
}


// MARK: - Stats (2026-11-26)

/// Today, this week, and a streak of days with any dhikr.
struct DhikrStatsRow: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        HStack(spacing: 10) {
            tile("\(state.dhikrToday)", "today")
            tile("\(state.dhikrThisWeek)", "this week")
            tile(state.dhikrStreak > 0 ? "\(state.dhikrStreak) 🔥" : "0", "day streak")
        }
    }

    private func tile(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(Theme.sans(20, .heavy))
                .foregroundStyle(Theme.inkDeep)
                .monospacedDigit()
                .contentTransition(.numericText())
            Text(label)
                .font(Theme.sans(11.5, .semibold))
                .foregroundStyle(Theme.inkMuted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .cardStyle()
    }
}

// MARK: - Morning & evening adhkar (2026-11-26)

/// The set for the time of day, each remembrance tapped up to its count.
/// The other set is one tap away.
struct AdhkarCard: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject private var config = RemoteConfig.shared
    /// Which sets are open. nil until first shown: then the set for the
    /// time of day starts open and the other folded under its header.
    @State private var open: Set<AdhkarSet>?

    /// The time of day's set first, the other after it.
    private var order: [AdhkarSet] {
        let now = state.currentAdhkarSet
        return [now, now == .morning ? .evening : .morning]
    }

    // Both sets as sections with a caret header (2026-11-26), not one set
    // with a "Show morning adhkar" link swapping it for the other.
    var body: some View {
        VStack(spacing: 12) {
            ForEach(order) { set in section(set) }
        }
        .onAppear { if open == nil { open = [state.currentAdhkarSet] } }
    }

    private func section(_ set: AdhkarSet) -> some View {
        let items = config.adhkar(set)   // remote config, else built in
        let done = items.filter { state.adhkarCount($0.id) >= $0.count }.count
        let isOpen = open?.contains(set) ?? (set == state.currentAdhkarSet)
        return VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(Theme.spring) {
                    var o = open ?? [state.currentAdhkarSet]
                    if isOpen { o.remove(set) } else { o.insert(set) }
                    open = o
                }
            } label: {
                HStack(spacing: 8) {
                    Text("\(set.emoji) \(set.title)")
                        .font(Theme.sans(16, .bold))
                        .foregroundStyle(Theme.inkDeep)
                    Spacer()
                    Text("\(done) of \(items.count)")
                        .font(Theme.sans(12.5, .bold))
                        .foregroundStyle(done == items.count ? Theme.green : Theme.inkMuted)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.inkMuted)
                        .rotationEffect(.degrees(isOpen ? 0 : -90))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .accessibilityHint(isOpen ? "Collapse" : "Expand")

            if isOpen {
                ForEach(items) { item in row(item) }
                    .transition(.opacity)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private func row(_ item: Dhikr) -> some View {
        let n = state.adhkarCount(item.id)
        let finished = n >= item.count
        // Always open (2026-11-26): the whole text, its transliteration and
        // meaning, with nothing to tap into. These are read, not skimmed.
        // Three layers, kept apart so they don't run together: the Arabic
        // across the full width, then how to say it (green, italic), then —
        // past a hairline — what it means. The counter sits in a footer
        // rather than squeezing the Arabic into two-thirds of the card.
        return VStack(alignment: .leading, spacing: 10) {
            if let arabic = item.arabic {
                Text(arabic)
                    .font(Theme.arabic(21, .medium))
                    .lineSpacing(6)
                    .foregroundStyle(Theme.inkDeep)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(item.translit)
                .font(Theme.sans(14, .semibold).italic())
                .foregroundStyle(Theme.green)
                .fixedSize(horizontal: false, vertical: true)
            Rectangle()
                .fill(Theme.inkMuted.opacity(0.15))
                .frame(height: 1)
            Text(item.meaning)
                .font(Theme.sans(13.5, .medium))
                .foregroundStyle(Theme.inkMuted)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                // No "Recite 3 times" label: the counter already says "0 / 3".
                Spacer()
                Button {
                    UIImpactFeedbackGenerator(style: n + 1 == item.count ? .medium : .light).impactOccurred()
                    withAnimation(Theme.spring) { state.tapAdhkar(item) }
                } label: {
                    HStack(spacing: 6) {
                        if finished {
                            // Done, but still counting if you carry on.
                            Image(systemName: "checkmark")
                            Text(n > item.count ? "\(n) times" : "Done")
                                .monospacedDigit()
                                .contentTransition(.numericText())
                        } else {
                            Image(systemName: "hand.tap.fill")
                            Text(item.count == 1 ? "Tap when said" : "\(n) / \(item.count)")
                                .monospacedDigit()
                                .contentTransition(.numericText())
                        }
                    }
                    .font(Theme.sans(13.5, .heavy))
                    .foregroundStyle(finished ? .white : Theme.inkDeep)
                    .padding(.horizontal, 16)
                    .frame(height: 40)
                    .background(Capsule().fill(finished ? Theme.green : Theme.greenSoft))
                }
                .buttonStyle(.pressable)
                .contextMenu {
                    Button("Reset count", role: .destructive) { state.resetAdhkar(item) }
                }
            }
            .padding(.top, 2)
        }
        .padding(14)
        .background(Theme.bg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .opacity(finished ? 0.65 : 1)
    }
}
