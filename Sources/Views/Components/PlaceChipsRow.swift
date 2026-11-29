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
    /// "Which masjid?" is open under the chips (2026-11-28).
    @State private var pickingMasjid = false
    @State private var masjidMatches: [NearbyMasjids.Match]? = nil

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
        state.settings.savedPlaces.filter {
            ($0.name ?? "").isEmpty == false && $0.id != nearbyMasjid?.id
        }
    }

    /// The saved masjid you're near: the Masjid chip wears its name, and it
    /// leaves the named row so it isn't offered twice.
    private var nearbyMasjid: SavedPlace? { state.nearbySavedMasjid() }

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
                    let near = tag == .masjid ? nearbyMasjid : nil
                    let on = place == tag && (placeName == nil || placeName == near?.name
                                              || !named.contains { $0.tag == tag && $0.name == placeName })
                    chip(emoji: tag.emoji, title: near?.displayName ?? tag.displayName,
                         selected: on, badge: on ? selectedBadge : nil,
                         unset: tag != .masjid && needsSetting(tag)) {
                        // Masjid (2026-11-28): near a saved one → that one, by
                        // name. Anywhere else → "Which masjid?" from Apple Maps.
                        if tag == .masjid {
                            if let near {
                                toggle(tag: .masjid, name: near.name)
                            } else if on {
                                toggle(tag: .masjid, name: nil)
                                withAnimation(Theme.spring) { pickingMasjid = false }
                            } else if let here = state.location.deviceCoordinate {
                                toggle(tag: .masjid, name: nil)
                                withAnimation(Theme.spring) { pickingMasjid = true }
                                masjidMatches = nil
                                Task {
                                    masjidMatches = await NearbyMasjids.search(near: here.latitude,
                                                                               here.longitude)
                                }
                            } else {
                                let opening = needsSetting(.masjid)
                                toggle(tag: .masjid, name: nil)
                                if opening { onAddPlaceOfKind?(.masjid) }
                            }
                            return
                        }
                        let opening = !on && needsSetting(tag)
                        toggle(tag: tag, name: tag == .onTheGo ? (state.location.neighborhoodName ?? state.location.placeName) : nil)
                        // Home / Masjid / Work with no spot yet (a fresh
                        // install): picking it IS setting it, so the form
                        // opens on its own instead of hiding behind a
                        // long-press (2026-11-28). Cancel keeps the pick.
                        if opening { onAddPlaceOfKind?(tag) }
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
        if pickingMasjid { masjidPicker }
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
        if tag == .masjid, let near = nearbyMasjid {
            // The chip is wearing a saved masjid's name: edit THAT masjid —
            // e.g. shorten "Muslim Association of Puget Sound" to "MAPS".
            if let onEditPlace {
                Button { onEditPlace(near) } label: {
                    Label("Edit name or place", systemImage: "pencil")
                }
            }
            Button(role: .destructive) {
                if place == .masjid && placeName == near.name { place = nil; placeName = nil }
                state.forgetPlace(id: near.id)
            } label: {
                Label("Remove", systemImage: "trash")
            }
        } else if tag == .onTheGo {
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

    /// A built-in kind that has nowhere saved for it yet.
    private func needsSetting(_ tag: PlaceTag) -> Bool {
        tag != .onTheGo && onAddPlaceOfKind != nil && anchor(for: tag) == nil
            && !named.contains { $0.tag == tag }
    }

    /// "Which masjid?" — the masjids around you, from Apple Maps. One tap
    /// saves it by name and real pin, so next time it's picked by itself.
    private var masjidPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("🕌 Which masjid?")
                .font(Theme.sans(15, .bold))
                .foregroundStyle(Theme.inkDeep)
            if let matches = masjidMatches {
                ForEach(matches) { m in
                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        let saved = state.addPlace(tag: .masjid, name: m.name,
                                                   latitude: m.latitude, longitude: m.longitude)
                        place = .masjid
                        placeName = saved.name
                        onPick()
                        withAnimation(Theme.spring) { pickingMasjid = false }
                    } label: {
                        HStack {
                            Text(m.name)
                                .font(Theme.sans(14.5, .semibold))
                                .foregroundStyle(Theme.inkDeep)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 8)
                            Text(NearbyMasjids.distance(m.meters))
                                .font(Theme.sans(12.5, .semibold))
                                .foregroundStyle(Theme.inkMuted)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Theme.inkMuted.opacity(0.6))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.pressable)
                }
                if matches.isEmpty {
                    Text("No masjids found nearby on Apple Maps.")
                        .font(Theme.sans(12.5, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Looking nearby…")
                        .font(Theme.sans(12.5, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                }
            }
            // Not on Apple Maps (new, or a musalla in a building): add it
            // where you're standing, with a name — then it's a saved masjid
            // like any other, picked by itself next time.
            HStack(spacing: 16) {
                if let onAddPlaceOfKind {
                    Button {
                        withAnimation(Theme.spring) { pickingMasjid = false }
                        onAddPlaceOfKind(.masjid)
                    } label: {
                        Label("Not listed? Add it", systemImage: "plus.circle.fill")
                            .font(Theme.sans(13, .bold))
                            .foregroundStyle(Theme.green)
                    }
                    .buttonStyle(.pressable)
                }
                Button {
                    withAnimation(Theme.spring) { pickingMasjid = false }
                } label: {
                    Text("Skip, just \"Masjid\"")
                        .font(Theme.sans(13, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                }
                .buttonStyle(.pressable)
            }
        }
        .padding(12)
        .background(Theme.bg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .transition(.opacity.combined(with: .move(edge: .top)))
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
                      unset: Bool = false,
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
                if badge == nil, unset {
                    // "Not set yet" — a tap will ask where it is.
                    Text("Set")
                        .font(Theme.sans(9.5, .heavy))
                        .foregroundStyle(Theme.green)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Theme.surface))
                        .overlay(Capsule().strokeBorder(Theme.green.opacity(0.5), lineWidth: 1))
                        .offset(y: -8)
                }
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
