import SwiftUI

/// Edit a post you already made — organised by WHAT you're changing
/// (2026-11-26: one card holding the caption field, the place chips and the
/// whole add-a-place form at once was overcrowded).
///
/// Opens on a short list — Caption, Place — each row showing its current
/// value. Tapping one shows just that editor, with a back arrow. Adding a new
/// place is its own step under Place.
struct EditPostCard: View {
    let log: PrayerLog
    /// 2026-11-28: opened from Today's "Add a caption" line — straight to the
    /// caption, and its Done saves and closes (one step, not two).
    var captionOnly = false
    /// Opened from the photo's "+ Add place" pill: straight to the place
    /// picker, and Done saves and closes.
    var placeOnly = false
    @EnvironmentObject private var state: AppState
    @Environment(\.closeModal) private var close

    private enum Step { case list, caption, place, newPlace }

    @State private var step: Step = .list
    @State private var caption = ""
    @State private var place: PlaceTag?
    @State private var placeName: String?
    @State private var jamaat = false
    /// Shows the "Saved" badge on the place just added, for a moment.
    @State private var justSaved = false
    @State private var editingPlace: SavedPlace?
    @State private var newPlaceKind: PlaceTag = .onTheGo
    @FocusState private var captionFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            Group {
                switch step {
                case .list: list
                case .caption: captionEditor
                case .place: placeEditor
                case .newPlace:
                    AddPlaceForm(initialTag: newPlaceKind, editing: editingPlace, onDone: { saved in
                        place = saved.tag
                        placeName = saved.name
                        justSaved = true
                        editingPlace = nil
                        newPlaceKind = .onTheGo
                        go(.place)
                    })  // the header's back arrow is the way out
                }
            }
            .transition(.opacity)
        }
        .onAppear {
            caption = log.caption ?? ""
            place = log.placeTag
            placeName = log.placeName
            jamaat = log.jamaat
            if captionOnly { step = .caption }
            if placeOnly { step = .place }
        }
    }

    // MARK: Header

    private var header: some View {
        // The back button mirrors the card's close button (2026-11-27) —
        // same glyph style, size and tint — with room before the title, so
        // the corners read as a pair instead of a chip jammed on the title.
        HStack(spacing: 14) {
            if step != .list {
                Button {
                    if step == .newPlace { editingPlace = nil; newPlaceKind = .onTheGo }
                    go(step == .newPlace ? .place : .list)
                } label: {
                    Image(systemName: "chevron.left.circle.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(Theme.inkMuted.opacity(0.45))
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Back")
            }
            Text(title)
                .font(Theme.sans(20, .bold))
                .foregroundStyle(Theme.inkDeep)
        }
    }

    private var title: String {
        switch step {
        case .list: return "Edit \(log.prayer.displayName)"
        case .caption: return "Caption"
        case .place: return "Where you prayed"
        case .newPlace:
            if editingPlace != nil { return "Edit place" }
            return newPlaceKind == .onTheGo ? "New place" : "Set your \(newPlaceKind.displayName.lowercased())"
        }
    }

    // MARK: List

    private var list: some View {
        VStack(spacing: 10) {
            row(icon: "text.bubble.fill", tint: Theme.qadaBlue, label: "Caption",
                value: caption.isEmpty ? "Add a caption" : caption) { go(.caption) }
            row(icon: "mappin.circle.fill", tint: Theme.amber, label: "Place",
                value: placeSummary) { go(.place) }
            if log.tier.isInWindow { jamaatRow }
            ChunkyButton(title: "Save changes", color: Theme.green, isEnabled: hasChanges) {
                save()
                close()
            }
            .padding(.top, 6)
        }
    }

    private var placeSummary: String {
        guard let place else { return "Not set" }
        if let placeName, !placeName.isEmpty { return "\(place.emoji) \(placeName)" }
        return "\(place.emoji) \(place.displayName)"
    }

    /// 2026-11-28: jamaat is answerable after posting, until the window
    /// closes — then it locks, since it can change XP.
    private var jamaatEditable: Bool { state.jamaatEditable(log) }

    private var jamaatRow: some View {
        Button {
            guard jamaatEditable else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(Theme.spring) { jamaat.toggle() }
        } label: {
            HStack(spacing: 12) {
                Text("🕌")
                    .font(.system(size: 18))
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Theme.green.opacity(0.14)))
                VStack(alignment: .leading, spacing: 2) {
                    Text("In jamaat")
                        .font(Theme.sans(12, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                    Text(jamaatEditable
                         ? (jamaat ? "Yes" : (log.jamaatUnanswered == true ? "Not answered" : "No"))
                         : "Locked — \(log.prayer.displayName)'s window has closed")
                        .font(Theme.sans(15, .semibold))
                        .foregroundStyle(jamaatEditable ? Theme.inkDeep : Theme.inkMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: jamaat ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(jamaat ? Theme.green : Theme.mist)
                    .opacity(jamaatEditable ? 1 : 0.5)
            }
            .padding(12)
            .background(Theme.bg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.pressable)
        .disabled(!jamaatEditable)
    }

    private func save() {
        if jamaatEditable, jamaat != log.jamaat || log.jamaatUnanswered == true {
            state.setJamaat(id: log.id, jamaat)
        }
        let captionOrPlaceChanged = PrayerLog.normalizedCaption(caption) != log.caption
            || place != log.placeTag
            || (place == nil ? nil : placeName) != log.placeName
        if captionOrPlaceChanged {
            state.editPost(id: log.id, caption: caption, placeTag: place, placeName: placeName)
        }
    }

    private var hasChanges: Bool {
        (jamaatEditable && jamaat != log.jamaat)
            || PrayerLog.normalizedCaption(caption) != log.caption
            || place != log.placeTag
            || (place == nil ? nil : placeName) != log.placeName
    }

    private func row(icon: String, tint: Color, label: String, value: String,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(tint)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(tint.opacity(0.14)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(label)
                        .font(Theme.sans(12, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                    Text(value)
                        .font(Theme.sans(15, .semibold))
                        .foregroundStyle(Theme.inkDeep)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.inkMuted)
            }
            .padding(12)
            .background(Theme.bg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.pressable)
    }

    // MARK: Editors

    /// Same rule as the camera's caption field: a hard stop at the server's
    /// 140, counted the way the server counts, with the count shown near it.
    private var captionEditor: some View {
        let used = caption.unicodeScalars.count
        let limit = PrayerLog.captionMaxScalars
        return VStack(alignment: .leading, spacing: 14) {
            TextField("A line for your circle…", text: $caption, axis: .vertical)
                .font(Theme.sans(16, .semibold))
                .lineLimit(2...4)
                .focused($captionFocused)
                .submitLabel(.done)
                .padding(12)
                .background(Theme.bg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .onAppear { captionFocused = true }
                .onChange(of: caption) { _, new in
                    // Return means done: a caption is one line on the wire.
                    var trimmed = new.replacingOccurrences(of: "\n", with: "")
                    if trimmed != new { captionFocused = false }
                    while trimmed.unicodeScalars.count > limit { trimmed.removeLast() }
                    if trimmed != new { caption = trimmed }
                }
            HStack {
                Spacer()
                Text("\(used) / \(limit)")
                    .font(Theme.sans(12, .bold))
                    .foregroundStyle(used >= limit ? Theme.amber : Theme.inkMuted)
                    .monospacedDigit()
            }
            .padding(.top, -6)
            ChunkyButton(title: captionOnly ? "Save caption" : "Done", color: Theme.green,
                         isEnabled: true) {
                if captionOnly { save(); close() } else { go(.list) }
            }
        }
    }

    private var placeEditor: some View {
        VStack(alignment: .leading, spacing: 14) {
            PlaceChipsRow(place: $place, placeName: $placeName,
                          onAddPlace: { go(.newPlace) },
                          onPick: { justSaved = false },
                          onEditPlace: { p in editingPlace = p; go(.newPlace) },
                          onAddPlaceOfKind: { kind in newPlaceKind = kind; go(.newPlace) },
                          selectedBadge: justSaved ? "Saved" : nil)
            .task(id: justSaved) {
                guard justSaved else { return }
                try? await Task.sleep(for: .seconds(2.2))
                withAnimation(Theme.spring) { justSaved = false }
            }
            if place == .home, state.settings.shareHomeArea == nil {
                HomeAreaPrompt()
            }
            ChunkyButton(title: placeOnly ? "Save place" : "Done", color: Theme.green,
                         isEnabled: true) {
                if placeOnly { save(); close() } else { go(.list) }
            }
        }
    }

    private func go(_ next: Step) {
        captionFocused = false
        withAnimation(Theme.spring) { step = next }
    }
}
