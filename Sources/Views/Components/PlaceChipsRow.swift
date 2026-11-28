import SwiftUI

/// "Where did you pray?" as one scrolling row of chips: your named places
/// first ("🕌 Al-Noor"), then the four plain tags, then a dashed "New place"
/// chip at the end. Shared by the camera and the edit card so the two can't
/// drift (2026-11-26: a "+ Add a place" link floating beside the label read
/// as an afterthought).
struct PlaceChipsRow: View {
    @Binding var place: PlaceTag?
    @Binding var placeName: String?
    let onAddPlace: () -> Void
    /// Clears any "we suggested this" note the caller shows.
    var onPick: () -> Void = {}
    /// Long-press → "Edit place" on a saved place (2026-11-27). Nil hides it.
    var onEditPlace: ((SavedPlace) -> Void)? = nil
    /// Long-press on a kind with nothing saved yet ("Set where it is"), or
    /// on On the go ("Save as a place"): opens the form for that kind.
    var onAddPlaceOfKind: ((PlaceTag) -> Void)? = nil
    /// 2026-11-27: a word the SELECTED tile wears for a moment ("Saved",
    /// "Nearby") instead of a sentence under the grid.
    var selectedBadge: String? = nil

    @EnvironmentObject private var state: AppState

    /// The last few distinct places you posted from, newest first — one tap
    /// to say "same as last time" (2026-11-26).
    private var recents: [(tag: PlaceTag, name: String?)] {
        var seen = Set<String>()
        var out: [(PlaceTag, String?)] = []
        for log in state.logs.sorted(by: { $0.loggedAt > $1.loggedAt }) {
            guard let tag = log.placeTag else { continue }
            let key = "\(tag.rawValue)|\(log.placeName ?? "")"
            if seen.insert(key).inserted { out.append((tag, log.placeName)) }
            if out.count == 3 { break }
        }
        return out.map { (tag: $0.0, name: $0.1) }
    }

    private var named: [SavedPlace] {
        state.settings.savedPlaces.filter { ($0.name ?? "").isEmpty == false }
    }

    var body: some View {
        // A wrapping grid, not a sideways scroll: in a narrow card the scroll
        // clipped "On the go" and hid "New place" off the edge entirely.
        VStack(alignment: .leading, spacing: 10) {
        // Recent only earns its row once the full list is long enough to
        // hunt through; with the four built-in tags it repeated them.
        if !recents.isEmpty, named.count >= 3 {
            sectionLabel("Recent")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 78), spacing: 8)], spacing: 8) {
                ForEach(recents.indices, id: \.self) { i in
                    let r = recents[i]
                    chip(emoji: r.tag.emoji,
                         title: (r.name?.isEmpty == false ? r.name! : r.tag.displayName),
                         selected: place == r.tag && placeName == r.name) {
                        toggle(tag: r.tag, name: r.name)
                    }
                }
            }
            sectionLabel("All places")
        }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 78), spacing: 8)], spacing: 8) {
                ForEach(named) { saved in
                    let on = place == saved.tag && placeName == saved.name
                    chip(emoji: saved.tag == .onTheGo ? PlaceTag.savedSpotEmoji : saved.tag.emoji,
                         title: saved.displayName,
                         selected: on, badge: on ? selectedBadge : nil) {
                        toggle(tag: saved.tag, name: saved.name)
                    }
                    .contextMenu {
                        if let onEditPlace {
                            Button { onEditPlace(saved) } label: {
                                Label("Edit place", systemImage: "pencil")
                            }
                        }
                        Button(role: .destructive) {
                            if on { place = nil; placeName = nil }
                            state.forgetPlace(id: saved.id)
                        } label: {
                            Label("Remove", systemImage: "trash")
                        }
                    }
                }
                ForEach(PlaceTag.allCases) { tag in
                    let on = place == tag && (placeName == nil
                                              || !named.contains { $0.tag == tag && $0.name == placeName })
                    chip(emoji: tag.emoji, title: tag.displayName,
                         selected: on, badge: on ? selectedBadge : nil) {
                        toggle(tag: tag, name: tag == .onTheGo ? state.location.placeName : nil)
                    }
                    .contextMenu { kindMenu(tag) }
                }
                Button(action: onAddPlace) {
                    VStack(spacing: 3) {
                        Image(systemName: "plus")
                            .font(.system(size: 17, weight: .bold))
                            .frame(height: 24)
                        Text("New place")
                            .font(Theme.sans(11, .semibold))
                    }
                    .foregroundStyle(Theme.green)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Theme.green.opacity(0.5),
                                      style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Add a new place")
        }
        if onEditPlace != nil {
            Text("Press and hold a place to edit it")
                .font(Theme.sans(11, .semibold))
                .foregroundStyle(Theme.inkMuted.opacity(0.8))
                .frame(maxWidth: .infinity)
        }
        }
    }

    /// The built-in kinds are editable too (2026-11-27). Home, Masjid and
    /// Work edit the spot remembered for them (the newest, unnamed one), or
    /// set one if there is none; On the go is wherever you are, so its only
    /// action is to keep this spot as a place of its own.
    @ViewBuilder
    private func kindMenu(_ tag: PlaceTag) -> some View {
        if tag == .onTheGo {
            if let onAddPlaceOfKind {
                Button { onAddPlaceOfKind(.onTheGo) } label: {
                    Label("Save as a place", systemImage: "pin")
                }
            }
        } else if let anchor = anchor(for: tag) {
            if let onEditPlace {
                Button { onEditPlace(anchor) } label: {
                    Label("Edit \(tag.displayName.lowercased())", systemImage: "pencil")
                }
            }
            Button(role: .destructive) { state.forgetPlace(id: anchor.id) } label: {
                Label("Forget this spot", systemImage: "trash")
            }
        } else if let onAddPlaceOfKind {
            Button { onAddPlaceOfKind(tag) } label: {
                Label("Set where your \(tag.displayName.lowercased()) is", systemImage: "mappin.and.ellipse")
            }
        }
    }

    /// The spot remembered for a kind: its newest unnamed saved place.
    private func anchor(for tag: PlaceTag) -> SavedPlace? {
        state.settings.savedPlaces
            .filter { $0.tag == tag && ($0.name ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
            .max { ($0.savedAt ?? .distantPast) < ($1.savedAt ?? .distantPast) }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(Theme.sans(11, .heavy))
            .foregroundStyle(Theme.inkMuted)
            .tracking(0.4)
    }

    private func toggle(tag: PlaceTag, name: String?) {
        let same = place == tag && placeName == name
        place = same ? nil : tag
        placeName = same ? nil : name
        onPick()
    }

    private func chip(emoji: String, title: String, selected: Bool, badge: String? = nil,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Text(emoji).font(.system(size: 20))
                Text(title)
                    .font(Theme.sans(11, selected ? .bold : .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 4)
            .padding(.vertical, 9)
            .background(selected ? Theme.greenSoft : Theme.bg,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(selected ? Theme.green : .clear, lineWidth: 1.5))
            .foregroundStyle(selected ? Theme.inkDeep : Theme.inkMuted)
            .overlay(alignment: .top) {
                if let badge {
                    Label(badge, systemImage: badge == "Saved" ? "checkmark" : "location.fill")
                        .font(Theme.sans(10, .heavy))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Theme.green))
                        .offset(y: -9)
                        .transition(.scale.combined(with: .opacity))
                }
            }
        }
        .buttonStyle(.pressable)
        .animation(Theme.spring, value: badge)
    }
}
