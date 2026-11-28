import SwiftUI

// Owned by the components agent.
/// Badge tile: rich colored medallion when earned, flat grayscale when locked.
///
/// Motion only when there is a reason (2026-11-26 — a constant loop became
/// wallpaper): one sweep of light when the shelf appears (`shimmerToken`,
/// staggered by `delay`), a pop when tapped (`pop`), and a slow breathing
/// glow while `isNew` — earned but not looked at yet. Locked badges stay
/// still. Reduce Motion turns all of it off but the "New" dot.
struct BadgeIcon: View {
    let badge: Badge
    let earned: Bool
    var delay: Double = 0
    var shimmerToken: Int = 0
    var pop: Int = 0
    var isNew: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sweep: CGFloat = 0
    @State private var sweeping = false

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                if earned && isNew && !reduceMotion {
                    // Breathing glow for a badge you haven't opened yet.
                    TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
                        let t = ctx.date.timeIntervalSinceReferenceDate
                        let phase = (sin(t * 2 * .pi / 2.2) + 1) / 2
                        Circle()
                            .fill(Theme.gold)
                            .frame(width: 62, height: 62)
                            .blur(radius: 8 + 6 * phase)
                            .opacity(0.35 + 0.35 * phase)
                    }
                }

                Circle()
                    .fill(medallionStyle)
                    .frame(width: 62, height: 62)
                    .shadow(color: earned ? Theme.gold.opacity(0.4) : .clear,
                            radius: 6, y: 3)

                if earned {
                    Circle()
                        .stroke(Color(hex: 0xE09E12).opacity(0.55), lineWidth: 2)
                        .frame(width: 62, height: 62)
                    // glint
                    Circle()
                        .fill(LinearGradient(
                            colors: [.white.opacity(0.45), .clear],
                            startPoint: .topLeading, endPoint: .center))
                        .frame(width: 56, height: 56)
                    // The one-off sweep of light.
                    if sweeping {
                        LinearGradient(colors: [.clear, .white.opacity(0.75), .clear],
                                       startPoint: .leading, endPoint: .trailing)
                            .frame(width: 26, height: 90)
                            .rotationEffect(.degrees(25))
                            .offset(x: -50 + 100 * sweep)
                            .frame(width: 62, height: 62)
                            .clipShape(Circle())
                            .allowsHitTesting(false)
                    }
                }

                symbol
                    .symbolEffect(.bounce.up.byLayer, value: shimmerToken)
                    .symbolEffect(.bounce, value: pop)
            }
            .overlay(alignment: .topTrailing) {
                if earned && isNew {
                    Circle()
                        .fill(Theme.green)
                        .frame(width: 12, height: 12)
                        .overlay(Circle().stroke(.white, lineWidth: 2))
                        .offset(x: 2, y: -2)
                        .accessibilityLabel("New")
                }
            }
            .saturation(earned ? 1 : 0)
            .scaleEffect(earned ? 1 : 0.96)
            .animation(Theme.spring, value: earned)

            Text(badge.name)
                .font(Theme.sans(12, earned ? .bold : .semibold))
                .foregroundStyle(earned ? Theme.ink : Theme.inkSoft)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .opacity(earned ? 1 : 0.8)
        .onChange(of: shimmerToken) { _, _ in runSweep() }
    }

    private func runSweep() {
        guard earned, !reduceMotion else { return }
        sweep = 0
        sweeping = true
        withAnimation(.easeInOut(duration: 0.9).delay(delay)) { sweep = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay + 0.95) { sweeping = false }
    }

    private var symbol: some View {
        Image(systemName: badge.symbolName)
            .font(.system(size: 25, weight: .bold))
            .foregroundStyle(earned ? Color.white : Theme.inkSoft.opacity(0.55))
            .shadow(color: earned ? .black.opacity(0.15) : .clear,
                    radius: 1, y: 1)
    }

    private var medallionStyle: AnyShapeStyle {
        if earned {
            AnyShapeStyle(LinearGradient(
                colors: [Color(hex: 0xFFD66B), Theme.gold],
                startPoint: .topLeading, endPoint: .bottomTrailing))
        } else {
            AnyShapeStyle(Color(hex: 0xDCE8E0))   // v2 mint-neutral locked state
        }
    }
}

/// Journey's row of badges: earned first. Owns the moments the badges move —
/// one staggered shimmer each time the shelf appears, a pop on tap — and the
/// "seen" list behind the New glow.
struct BadgeShelf: View {
    let onSelect: (Badge) -> Void
    @EnvironmentObject private var state: AppState

    /// Badges you have opened since earning them, comma-joined. Absent on the
    /// first run after this shipped: everything already earned counts as seen
    /// then, so an update doesn't light up the whole shelf as "new".
    @AppStorage("seenBadgeIDs") private var seenRaw: String?
    @State private var shimmerToken = 0
    @State private var pops: [String: Int] = [:]

    private var seen: Set<String> { Set((seenRaw ?? "").split(separator: ",").map(String.init)) }

    var body: some View {
        let earned = Badges.all.filter { state.profile.earnedBadges[$0.id] != nil }
        let unearned = Badges.all.filter { state.profile.earnedBadges[$0.id] == nil }
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(Array((earned + unearned).enumerated()), id: \.element.id) { i, badge in
                    let isEarned = state.profile.earnedBadges[badge.id] != nil
                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        pops[badge.id, default: 0] += 1
                        if isEarned { markSeen(badge.id) }
                        // Let the pop land before the card covers it.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { onSelect(badge) }
                    } label: {
                        BadgeIcon(badge: badge, earned: isEarned,
                                  delay: Double(i) * 0.12,
                                  shimmerToken: shimmerToken,
                                  pop: pops[badge.id] ?? 0,
                                  isNew: isEarned && !seen.contains(badge.id))
                            .frame(width: 64)
                    }
                    .buttonStyle(.pressable)
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 6)
        }
        .onAppear {
            if seenRaw == nil { seenRaw = earned.map(\.id).joined(separator: ",") }
            // A beat after the tab settles, then once along the shelf.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { shimmerToken += 1 }
        }
    }

    private func markSeen(_ id: String) {
        var s = seen
        guard s.insert(id).inserted else { return }
        seenRaw = s.sorted().joined(separator: ",")
    }
}

#if DEBUG
#Preview {
    HStack(spacing: 18) {
        BadgeIcon(
            badge: Badge(id: "streak7", name: "On Fire",
                         symbolName: "flame.fill", detail: "Reach a 7-day streak"),
            earned: true)
        BadgeIcon(
            badge: Badge(id: "xp5000", name: "Luminary",
                         symbolName: "sun.max.fill", detail: "Earn 5,000 total XP"),
            earned: false)
    }
    .padding()
    .background(Theme.cream)
}
#endif
