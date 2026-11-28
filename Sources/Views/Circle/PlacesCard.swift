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
                                                  longitude: entry.longitude))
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

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("Places you've prayed")
                    .font(Theme.sans(17, .bold))
                    .foregroundStyle(Theme.inkDeep)
                Text("NEW")
                    .font(Theme.sans(10, .heavy))
                    .foregroundStyle(Color(hex: 0x7A5600))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(hex: 0xFFF3D1)))
                Spacer()
                // No month label here: "Explorer of the month" below already
                // says the window, and a bare "November" floating top-right
                // read as a stray date (2026-11-26).
            }

            let pins = PlacesMap.circlePins(from: visits)
            if !pins.isEmpty, config.isEnabled(.placesMap) {
                PlacesMapView(pins: pins, height: 190, title: "Your circle's places")
            }
            if !spots.isEmpty {
                spotList(Array(spots.prefix(5)))
            }

            if let explorer {
                HStack(spacing: 10) {
                    Text("🏆").font(.system(size: 22))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Explorer of the month: \(explorer.name)")
                            .font(Theme.sans(14, .heavy))
                            .foregroundStyle(Theme.inkDeep)
                        Text(explorer.isYou
                             ? "\(explorer.spots) spots this month"
                             : "\(explorer.spots) spots this month. You have \(mine).")
                            .font(Theme.sans(12, .semibold))
                            .foregroundStyle(Theme.inkMuted)
                    }
                    Spacer(minLength: 0)
                }
            } else {
                Text("Tag a masjid or an on-the-go spot when you post, and it lands here.")
                    .font(Theme.sans(13, .semibold))
                    .foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // One line; the full rule is a tap away (2026-11-26: three lines
            // of fine print under the card).
            Button {
                modalHost.present {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("What your circle sees")
                            .font(Theme.sans(19, .bold))
                            .foregroundStyle(Theme.inkDeep)
                        Text("Only masjids and on-the-go spots appear here, by the name you give them. Home and Work are never shared.")
                            .font(Theme.sans(14, .semibold))
                            .foregroundStyle(Theme.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "lock.fill")
                    Text("Home and Work stay private")
                    Image(systemName: "info.circle")
                }
                .font(Theme.sans(12, .semibold))
                .foregroundStyle(Theme.inkMuted)
            }
            .buttonStyle(.pressable)
        }
        .padding(16)
        .cardStyle()
        .task(id: state.todayKey) {
            visits = state.placeVisitsThisMonth(now: AppClock.now)
        }
    }


    /// Most-visited first: where, who, how often.
    private func spotList(_ spots: [PlacesMap.Spot]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(spots.enumerated()), id: \.element.id) { i, spot in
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
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                if i < spots.count - 1 { Divider().padding(.leading, 56) }
            }
        }
        .background(Theme.bg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
