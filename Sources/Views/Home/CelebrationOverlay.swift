import SwiftUI

/// The moment after a prayer is logged: a centred card on a soft dim.
///
/// Was a 140pt open-mouthed mascot and a 46pt "+5 XP" floating straight on the
/// dimmed screen, with confetti every time — loud for a make-up worth five
/// points, and the screen behind showing through the words (2026-11-26
/// review: "seems childish"). Now it is a card in the app's own language —
/// the same centred card every other pop-up uses — with the XP as a chip, the
/// mascot small and smiling, and confetti saved for the moments that earn it
/// (perfect day, level up, a badge, a streak).
struct CelebrationOverlay: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.selectTab) private var selectTab

    @State private var confettiTrigger = 0
    @State private var appeared = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.3).ignoresSafeArea()

            ConfettiBurstView(trigger: confettiTrigger)
                .allowsHitTesting(false)

            if let result = state.celebration {
                card(result)
                    .scaleEffect(appeared ? 1 : 0.9)
                    .opacity(appeared ? 1 : 0)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { dismiss() }
        .onAppear { fire() }
        .onChange(of: state.celebration) { _, newValue in
            if newValue != nil { fire() }
        }
    }

    private func card(_ result: LogResult) -> some View {
        let tint = Theme.color(for: result.prayer)
        return VStack(spacing: 0) {
            // A band in the prayer's own colour, the mascot sitting on its
            // edge: the card says WHICH prayer before you read a word.
            ZStack(alignment: .bottom) {
                LinearGradient(colors: [tint.opacity(0.55), tint.opacity(0.18)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .frame(height: 96)
                    .overlay(alignment: .topTrailing) {
                        Text(result.prayer.emoji)
                            .font(.system(size: 34))
                            .padding(14)
                            .opacity(0.9)
                    }
                MascotView(mood: isBigMoment(result) ? .celebrating : .happy, size: 76)
                    .offset(y: 38)
            }
            .padding(.bottom, 38)

            VStack(spacing: 14) {
                VStack(spacing: 4) {
                    Text(headline(result))
                        .font(Theme.sans(22, .bold))
                        .foregroundStyle(Theme.inkDeep)
                        .multilineTextAlignment(.center)
                    Text("\(result.prayer.displayName), \(result.tier.label.lowercased())")
                        .font(Theme.sans(14, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                }

                Text("+\(result.xpEarned) XP")
                    .font(Theme.sans(17, .heavy))
                    .foregroundStyle(xpColor(result))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(xpColor(result).opacity(0.14)))

                dayProgress(current: result.prayer)

                if result.tier == .qada, let log = madeUpLog(result) {
                    MissReasonPicker(logID: log.id)
                }

                let rows = extraRows(result)
                if !rows.isEmpty {
                    VStack(spacing: 8) {
                        ForEach(rows, id: \.text) { row in
                            HStack(spacing: 10) {
                                Text(row.emoji).font(.system(size: 17))
                                Text(row.text)
                                    .font(Theme.sans(14, .semibold))
                                    .foregroundStyle(Theme.inkDeep)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Theme.bg))
                        }
                    }
                }

                ChunkyButton(title: "Done", color: Theme.green, isEnabled: true) { dismiss() }
                    .padding(.top, 4)
                if result.tier.isInWindow {
                    Button {
                        dismiss()
                        selectTab(3)
                    } label: {
                        // 2026-11-27: an outlined second button, not a link —
                        // it read as fine print. Done stays the way out.
                        HStack(spacing: 6) {
                            Text("Next: after-prayer tasbih")
                                .font(Theme.sans(15, .bold))
                            Text("· 1 min")
                                .font(Theme.sans(13, .semibold))
                                .foregroundStyle(Theme.inkMuted)
                            Image(systemName: "arrow.right")
                                .font(.system(size: 12, weight: .bold))
                        }
                        .foregroundStyle(Theme.green)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .overlay(Capsule().strokeBorder(Theme.green.opacity(0.45), lineWidth: 1.5))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.pressable)
                }
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 22)
        }
        .frame(maxWidth: 320)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .shadow(color: .black.opacity(0.16), radius: 24, x: 0, y: 8)
        .padding(.horizontal, 28)
    }

    /// Today's five, the one just logged ringed — "how's my day going" at a
    /// glance, which is the question right after posting.
    private func dayProgress(current: Prayer) -> some View {
        // A plain progress bar, not five round emoji tokens: those read as
        // buttons to tap (2026-11-26). Label first, then thin segments.
        let done = Set(state.todayLogs.map(\.prayer))
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Today")
                    .font(Theme.sans(12.5, .semibold))
                    .foregroundStyle(Theme.inkMuted)
                Spacer()
                Text("\(done.count) of 5 prayers")
                    .font(Theme.sans(12.5, .bold))
                    .foregroundStyle(Theme.inkDeep)
            }
            HStack(spacing: 4) {
                ForEach(Prayer.allCases) { p in
                    Capsule()
                        .fill(done.contains(p) ? Theme.green : Theme.greenSoft.opacity(0.7))
                        .frame(height: 6)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(done.count) of 5 prayers today")
    }

    /// The make-up this celebration is for — the newest qada log of the prayer.
    private func madeUpLog(_ r: LogResult) -> PrayerLog? {
        state.logs.last { $0.prayer == r.prayer && $0.tier == .qada }
    }

    private func dismiss() {
        // Bare on purpose: HomeView animates `celebration != nil` already.
        state.celebration = nil
    }

    /// Card in, a success tap — and confetti only when the moment is bigger
    /// than one prayer.
    private func fire() {
        appeared = false
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { appeared = true }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        if let result = state.celebration, isBigMoment(result) {
            confettiTrigger += 1
            // 2026-11-28 haptics pass: a bigger moment gets a second, heavier
            // beat as the confetti bursts — "da-DUM", not the same tap as
            // any other post.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 1)
            }
        }
    }

    private func isBigMoment(_ r: LogResult) -> Bool {
        r.perfectDay || r.leveledUp || r.streakExtended || !r.newBadgeIDs.isEmpty
    }

    private func headline(_ r: LogResult) -> String {
        if r.perfectDay { return "Perfect day 🌟" }
        if r.leveledUp { return "Level up!" }
        if r.tier.isInWindow { return "Prayed, alhamdulillah" }
        return "Logged"
    }

    /// The tier's own colour, so the chip agrees with the rest of the app.
    private func xpColor(_ r: LogResult) -> Color {
        r.tier.isInWindow ? Theme.color(for: .inWindow(r.tier)) : Theme.qadaBlue
    }

    private struct Row { let emoji: String; let text: String }

    private func extraRows(_ r: LogResult) -> [Row] {
        var rows: [Row] = []
        if r.perfectDay { rows.append(Row(emoji: "🌟", text: "All five in window, +\(r.bonusXP) XP bonus")) }
        if r.streakExtended { rows.append(Row(emoji: "🔥", text: "\(state.profile.streak)-day streak")) }
        if r.leveledUp { rows.append(Row(emoji: "⬆️", text: "Reached level \(state.level), \(state.levelTitle)")) }
        for id in r.newBadgeIDs {
            if let badge = Badges.badge(id: id) { rows.append(Row(emoji: "🏅", text: "New badge: \(badge.name)")) }
        }
        return rows
    }
}


/// "What got in the way?" — optional, one tap, private. Shows a gentle tip
/// once something is picked; tapping the same chip again clears it.
struct MissReasonPicker: View {
    let logID: UUID
    @EnvironmentObject private var state: AppState

    private var picked: MissReason? { state.missReason(forLog: logID) }
    @State private var note = ""
    @FocusState private var noteFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("What got in the way?")
                    .font(Theme.sans(14, .bold))
                    .foregroundStyle(Theme.inkDeep)
                Spacer()
                Label("Only you see this", systemImage: "lock.fill")
                    .font(Theme.sans(11, .semibold))
                    .foregroundStyle(Theme.inkMuted)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 6)], spacing: 6) {
                ForEach(MissReason.allCases) { reason in
                    let on = picked == reason
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        withAnimation(Theme.spring) {
                            state.setMissReason(on ? nil : reason, forLog: logID)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(reason.emoji)
                            Text(reason.label)
                                .font(Theme.sans(12.5, on ? .bold : .semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .foregroundStyle(on ? Theme.inkDeep : Theme.inkMuted)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(on ? Theme.greenSoft : Theme.bg,
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(on ? Theme.green : .clear, lineWidth: 1.5))
                    }
                    .buttonStyle(.pressable)
                }
            }
            if picked == .other {
                // Your own words, inline (2026-11-26).
                TextField("What happened? (optional)", text: $note, axis: .vertical)
                    .font(Theme.sans(14, .semibold))
                    .lineLimit(1...3)
                    .focused($noteFocused)
                    .submitLabel(.done)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Theme.bg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .onAppear {
                        note = state.missNote(forLog: logID) ?? ""
                        noteFocused = true
                    }
                    .onChange(of: note) { _, new in
                        if new.contains("\n") {
                            note = new.replacingOccurrences(of: "\n", with: "")
                            noteFocused = false
                        }
                        state.setMissNote(note, forLog: logID)
                    }
                    .transition(.opacity)
            }
            if let tip = picked?.tip {
                Text(tip)
                    .font(Theme.sans(12.5, .semibold))
                    .foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
    }
}
