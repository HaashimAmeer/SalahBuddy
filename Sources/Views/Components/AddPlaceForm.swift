import SwiftUI
import MapKit

/// Add a saved place by hand: what it is (Home / Masjid / Work), what you
/// call it, and where — your current spot, or an address you search for.
///
/// Before this, the only way to save a place was to be standing in it and tag
/// a prayer there (2026-11-26: "what if I want to add a manual location").
struct AddPlaceForm: View {
    var initialTag: PlaceTag = .onTheGo
    /// Set to edit a saved place instead of adding one (2026-11-27).
    var editing: SavedPlace? = nil
    /// Called with the place once it is saved.
    let onDone: (SavedPlace) -> Void
    var onCancel: (() -> Void)? = nil

    @EnvironmentObject private var state: AppState
    @State private var tag: PlaceTag = .onTheGo
    /// Once the person taps a kind themselves, guesses stop overriding it.
    @State private var tagChosen = false
    @State private var name = ""
    @State private var picked: AddressMatch?
    @State private var useHere = false
    /// "Change" opens the options WITHOUT dropping the current spot — it
    /// stays until a new one is picked, and "Keep this spot" goes back.
    @State private var changing = false
    /// The chosen spot's street address, looked up once it is on the map.
    @State private var address: String?
    @State private var query = ""
    @State private var results: [AddressMatch] = []
    @State private var searching = false
    @State private var task: Task<Void, Never>?
    private let search: AddressSearching = MapKitAddressSearch()

    /// "Other" is the on-the-go tag (2026-11-27): a parking lot or a
    /// friend's place needn't pretend to be home, work or a masjid.
    private static let tags: [PlaceTag] = [.masjid, .home, .work, .onTheGo]

    private static func label(_ t: PlaceTag) -> String { t == .onTheGo ? "Other" : t.displayName }

    private var canSave: Bool { picked != nil || useHere }

    var body: some View {
        // Where first (2026-11-27): the spot usually says what it is — a
        // search result named "Islamic Center" picks Masjid and fills the
        // name; anything else is just "Other" with its own name.
        VStack(alignment: .leading, spacing: 14) {
            Text("Where is it?")
                .font(Theme.sans(13, .semibold))
                .foregroundStyle(Theme.inkMuted)
            locationPicker

            Text("What is it?")
                .font(Theme.sans(13, .semibold))
                .foregroundStyle(Theme.inkMuted)
            HStack(spacing: 8) {
                ForEach(Self.tags) { t in tagChip(t) }
            }

            Text("Name (optional)")
                .font(Theme.sans(13, .semibold))
                .foregroundStyle(Theme.inkMuted)
            TextField(placeholder, text: $name)
                .font(Theme.sans(15, .semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Theme.bg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            // Full width like every card's main button; Cancel is a quiet
            // link under it (2026-11-27) — side by side, the button was
            // squeezed beside a word and read oddly wide and off-centre.
            VStack(spacing: 10) {
                ChunkyButton(title: editing == nil ? "Save place" : "Save changes",
                             color: Theme.green, isEnabled: canSave) { save() }
                if let onCancel {
                    Button("Cancel", action: onCancel)
                        .font(Theme.sans(14, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                        .buttonStyle(.pressable)
                }
            }
            .padding(.top, 4)
        }
        .onAppear {
            tag = initialTag
            if initialTag != .onTheGo { tagChosen = true }
            if let e = editing {
                tag = e.tag
                tagChosen = true
                name = e.name ?? ""
                picked = AddressMatch(title: "Current spot", subtitle: "",
                                      latitude: e.latitude, longitude: e.longitude)
            }
        }

        .animation(Theme.spring, value: picked)
        .animation(Theme.spring, value: useHere)
    }

    private var chosenCoordinate: CLLocationCoordinate2D? {
        if let picked { return CLLocationCoordinate2D(latitude: picked.latitude, longitude: picked.longitude) }
        if useHere { return state.location.deviceCoordinate }
        return nil
    }

    private var chosenTitle: String {
        if let picked { return picked.title }
        return "Where you are now"
    }

    /// The chosen spot is SHOWN — a small map with its pin and its address
    /// (2026-11-27) — rather than a row saying "Saved spot", which told you
    /// nothing about where that was.
    @ViewBuilder
    private var locationPicker: some View {
        if let coord = chosenCoordinate, !changing {
            spotPreview(coord)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                if state.location.deviceCoordinate != nil {
                    Button { picked = nil; useHere = true; changing = false } label: {
                        Label("Use where I am now", systemImage: "location.fill")
                            .font(Theme.sans(14, .bold))
                            .foregroundStyle(Theme.qadaBlue)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 11)
                            .background(Theme.qadaBlue.opacity(0.1),
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.pressable)
                }
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Theme.inkMuted)
                    TextField("Search an address or place", text: $query)
                        .font(Theme.sans(15, .semibold))
                        .autocorrectionDisabled()
                    if searching { ProgressView().scaleEffect(0.7) }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Theme.bg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .onChange(of: query) { _, q in schedule(q) }

                ForEach(results) { match in
                    Button {
                        picked = match
                        useHere = false
                        changing = false
                        if !tagChosen, Self.looksLikeMasjid(match) { tag = .masjid }
                        if name.isEmpty, tag != .home { name = match.title }
                        query = ""; results = []
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(match.title)
                                .font(Theme.sans(14, .semibold))
                                .foregroundStyle(Theme.inkDeep)
                            if !match.subtitle.isEmpty {
                                Text(match.subtitle)
                                    .font(Theme.sans(12, .semibold))
                                    .foregroundStyle(Theme.inkMuted)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Theme.bg.opacity(0.6),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.pressable)
                }
                if chosenCoordinate != nil {
                    Button {
                        query = ""; results = []
                        withAnimation(Theme.spring) { changing = false }
                    } label: {
                        Text("Keep this spot")
                            .font(Theme.sans(13, .bold))
                            .foregroundStyle(Theme.inkMuted)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 2)
                    }
                    .buttonStyle(.pressable)
                }
            }
        }
    }

    private func spotPreview(_ coord: CLLocationCoordinate2D) -> some View {
        let key = String(format: "%.5f,%.5f", coord.latitude, coord.longitude)
        return VStack(spacing: 0) {
            Map(initialPosition: .region(MKCoordinateRegion(center: coord,
                                                            latitudinalMeters: 600,
                                                            longitudinalMeters: 600)),
                interactionModes: []) {
                Annotation("", coordinate: coord, anchor: .bottom) {
                    Text(tag == .onTheGo ? PlaceTag.savedSpotEmoji : tag.emoji)
                        .font(.system(size: 18))
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(.white))
                        .overlay(Circle().strokeBorder(Theme.green.opacity(0.5), lineWidth: 1.5))
                        .shadow(color: .black.opacity(0.18), radius: 3, y: 2)
                }
            }
            .mapStyle(.standard(pointsOfInterest: .excludingAll))
            .frame(height: 120)
            .id(key)   // a new spot re-centres the map
            .allowsHitTesting(false)

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(chosenTitle)
                        .font(Theme.sans(14, .bold))
                        .foregroundStyle(Theme.inkDeep)
                        .lineLimit(1)
                    Text(address ?? picked?.subtitle.nilIfEmpty ?? "Finding the address…")
                        .font(Theme.sans(12, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                Button {
                    withAnimation(Theme.spring) { changing = true }
                } label: {
                    Text("Change")
                        .font(Theme.sans(13, .bold))
                        .foregroundStyle(Theme.green)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(Theme.greenSoft))
                }
                .buttonStyle(.pressable)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Theme.bg)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .task(id: key) {
            address = nil
            let geocoder = CLGeocoder()
            let marks = try? await geocoder.reverseGeocodeLocation(
                CLLocation(latitude: coord.latitude, longitude: coord.longitude))
            guard let m = marks?.first else { return }
            let street = [m.subThoroughfare, m.thoroughfare].compactMap { $0 }.joined(separator: " ")
            address = [street.isEmpty ? m.name : street, m.locality]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        }
    }

    private func tagChip(_ t: PlaceTag) -> some View {
        let selected = tag == t
        return Button { tag = t; tagChosen = true } label: {
            VStack(spacing: 3) {
                Text(t == .onTheGo ? PlaceTag.savedSpotEmoji : t.emoji).font(.system(size: 20))
                Text(Self.label(t)).font(Theme.sans(12, selected ? .bold : .semibold))
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(selected ? Theme.greenSoft : Theme.bg,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(selected ? Theme.green : .clear, lineWidth: 1.5))
            .foregroundStyle(selected ? Theme.inkDeep : Theme.inkMuted)
        }
        .buttonStyle(.pressable)
    }

    private var placeholder: String {
        switch tag {
        case .masjid: return "e.g. Masjid Al-Noor"
        case .onTheGo:
            // The spot's own name is the suggestion, used if left blank —
            // a placeholder, since a city-level name is often too coarse
            // to type over.
            if useHere, let spot = state.location.placeName { return spot }
            return "e.g. Campus library, Rest stop"
        default: return "e.g. \(tag.displayName)"
        }
    }

    static func looksLikeMasjid(_ match: AddressMatch) -> Bool {
        let text = "\(match.title) \(match.subtitle)".lowercased()
        return ["masjid", "mosque", "islamic", "musalla", "jamia", "jame", "muslim"]
            .contains { text.contains($0) }
    }

    private func schedule(_ q: String) {
        task?.cancel()
        guard q.trimmingCharacters(in: .whitespaces).count >= 3 else {
            results = []; searching = false; return
        }
        searching = true
        task = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            let found = await search.search(q)
            guard !Task.isCancelled else { return }
            results = found
            searching = false
        }
    }

    private func save() {
        let lat: Double, lon: Double
        if let picked { lat = picked.latitude; lon = picked.longitude }
        else if let here = state.location.deviceCoordinate { lat = here.latitude; lon = here.longitude }
        else { return }
        // An "Other" spot always carries a name, or it would draw as a
        // second plain "On the go" chip.
        var finalName = name
        if tag == .onTheGo, finalName.trimmingCharacters(in: .whitespaces).isEmpty {
            finalName = picked?.title ?? state.location.placeName ?? "Saved spot"
        }
        if let editing,
           let updated = state.updatePlace(id: editing.id, tag: tag, name: finalName,
                                           latitude: lat, longitude: lon) {
            onDone(updated)
            return
        }
        let place = state.addPlace(tag: tag, name: finalName, latitude: lat, longitude: lon)
        onDone(place)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
