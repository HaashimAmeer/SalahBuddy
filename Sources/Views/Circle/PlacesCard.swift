import SwiftUI

// MARK: - Places you've prayed (v5 mockup)

@MainActor
extension AppState {

    /// Every place label your circle posted with this calendar month, up to
    /// now — yours included. The privacy filter is `PlacesMap`'s job.
    func placeVisitsThisMonth(now: Date) -> [PlacesMap.Visit] {
        let calendar = Calendar.current
        guard let monthStart = calendar.dateInterval(of: .month, for: now)?.start else { return [] }
        var visits: [PlacesMap.Visit] = []
        var day = monthStart
        while day <= now {
            let dayKey = AppClock.dayKey(for: day)
            for prayer in Prayer.allCases {
                for entry in gridEntries(for: prayer, dayKey: dayKey) {
                    guard case .posted = entry.state, let label = entry.placeLabel else { continue }
                    visits.append(PlacesMap.Visit(memberName: entry.member.isYou ? "You" : entry.member.name,
                                                  isYou: entry.member.isYou, label: label,
                                                  latitude: entry.latitude,
                                                  longitude: entry.longitude,
                                                  precise: entry.placePrecise))
                }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return visits
    }
}

/// The month's shared spots: a real map (2026-11-27 — it was a drawing with
/// pins at made-up positions and labels running into each other), then the
/// spots as a ranked list, then the Explorer of the month.
struct PlacesCard: View {
    @EnvironmentObject private var state: AppState

    @State private var visits: [PlacesMap.Visit] = []

    @Environment(ModalHost.self) private var modalHost
    @ObservedObject private var config = RemoteConfig.shared

    var body: some View {
        let spots = PlacesMap.spots(from: visits)
        let explorer = PlacesMap.explorer(from: visits)
        let mine = PlacesMap.spotCounts(from: visits)["You"] ?? 0

        let pins = PlacesMap.circlePins(from: visits)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("Places you've prayed")
                    .font(Theme.sans(17, .bold))
                    .foregroundStyle(Theme.inkDeep)
                Spacer()
                // 2026-11-28: the privacy rule is a lock in the corner, not a
                // line of fine print under the card. Tap for what's shared.
                Button { showPrivacy() } label: {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Theme.inkMuted)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Theme.bg))
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("What your circle sees")
            }

            if !pins.isEmpty, config.isEnabled(.placesMap) {
                PlacesMapView(pins: pins, height: 190, title: "Your circle's places")
            }
            if !spots.isEmpty {
                spotList(Array(spots.prefix(5)), pins: pins)
            }

            if let explorer {
                ExplorerCard(explorer: explorer, mine: mine)
            } else {
                Text("Tag a masjid or an on-the-go spot when you post, and it lands here.")
                    .font(Theme.sans(13, .semibold))
                    .foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .cardStyle()
        .task(id: state.todayKey) {
            visits = state.placeVisitsThisMonth(now: AppClock.now)
        }
    }


    private func showPrivacy() {
        modalHost.present {
            VStack(alignment: .leading, spacing: 12) {
                Text("What your circle sees")
                    .font(Theme.sans(19, .bold))
                    .foregroundStyle(Theme.inkDeep)
                privacyRow("🕌", "Masjids", "By name, at their exact spot")
                privacyRow("📌", "Spots you saved and named", "By name, at their exact spot")
                privacyRow("📍", "On the go", "The neighbourhood, within about 1 km")
                privacyRow("🏠", "Home", "Just \"Home\", or your neighbourhood if you choose. Never your address")
                privacyRow("💼", "Work", "Just \"Work\", never where")
            }
        }
    }

    private func privacyRow(_ emoji: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(emoji).font(.system(size: 18))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(Theme.sans(14.5, .bold))
                    .foregroundStyle(Theme.inkDeep)
                Text(detail)
                    .font(Theme.sans(13, .semibold))
                    .foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Most-visited first: where, who, how often. Tap one to see it on a map.
    private func spotList(_ spots: [PlacesMap.Spot], pins: [PlacePin]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(spots.enumerated()), id: \.element.id) { i, spot in
                let pin = pins.first { "\($0.emoji) \($0.label)" == spot.label }
                Button {
                    guard let pin else { return }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    modalHost.present {
                        PlaceMapCard(label: spot.label, latitude: pin.latitude,
                                     longitude: pin.longitude, precise: !pin.isArea)
                    }
                } label: {
                HStack(spacing: 12) {
                    Text(String(spot.label.prefix(1)))
                        .font(.system(size: 15))
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Theme.surface))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(String(spot.label.dropFirst(2)))
                            .font(Theme.sans(14.5, .semibold))
                            .foregroundStyle(Theme.inkDeep)
                            .lineLimit(1)
                        Text(ListFormatter.localizedString(byJoining: spot.people))
                            .font(Theme.sans(12, .semibold))
                            .foregroundStyle(Theme.inkMuted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Text(spot.visits == 1 ? "Once" : "\(spot.visits) times")
                        .font(Theme.sans(12.5, .bold))
                        .foregroundStyle(Theme.inkMuted)
                    if pin != nil {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Theme.inkMuted.opacity(0.6))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .disabled(pin == nil)
                if i < spots.count - 1 { Divider().padding(.leading, 56) }
            }
        }
        .background(Theme.bg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}


/// Explorer of the month, as a winner's card (2026-11-28): warm gold, the
/// trophy bobbing gently with a soft glow, and a little race bar of where you
/// stand. Reduce Motion keeps it still.
private struct ExplorerCard: View {
    let explorer: PlacesMap.Explorer
    let mine: Int
    @State private var glow = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(Color(hex: 0xFFD45C).opacity(glow ? 0.55 : 0.25))
                    .frame(width: 54, height: 54)
                    .scaleEffect(glow ? 1.12 : 0.92)
                    .blur(radius: 6)
                Text("🏆")
                    .font(.system(size: 30))
                    .rotationEffect(.degrees(glow ? 6 : -6))
                    .offset(y: glow ? -2 : 2)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("EXPLORER OF THE MONTH")
                    .font(Theme.sans(10.5, .heavy))
                    .tracking(0.6)
                    .foregroundStyle(Color(hex: 0x8A5A00))
                Text(explorer.isYou ? "You! 🎉" : explorer.name)
                    .font(Theme.sans(20, .heavy))
                    .foregroundStyle(Theme.inkDeep)
                Text(explorer.isYou
                     ? "\(explorer.spots) spots this month"
                     : "\(explorer.spots) spots · you have \(mine)")
                    .font(Theme.sans(12.5, .semibold))
                    .foregroundStyle(Color(hex: 0x6B4A00))
                if !explorer.isYou, explorer.spots > 0 {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.6))
                            Capsule().fill(Color(hex: 0xF0A800))
                                .frame(width: geo.size.width * min(1, Double(mine) / Double(explorer.spots)))
                        }
                    }
                    .frame(height: 6)
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(
            LinearGradient(colors: [Color(hex: 0xFFF4D2), Color(hex: 0xFFE39A)],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(Color(hex: 0xF0C24B).opacity(0.7), lineWidth: 1.5))
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) { glow = true }
        }
        .accessibilityElement(children: .combine)
    }
}
