import SwiftUI

/// Search-and-pick a city: a field, its candidates, and an honest "no match".
///
/// Lifted out of Settings (v4.1) so onboarding can offer the same picker when
/// somebody declines location — before this, the only way to leave the Seattle
/// default was a toggle three screens deep. Nothing reaches the caller that the
/// person did not tap off the list (see `CitySearch.swift` for why).
struct CitySearchField: View {
    var placeholder: String = "Search for a city"
    var search: CitySearching = MapKitCitySearch()
    let onSelect: (CityMatch) -> Void

    @State private var query = ""
    @State private var isSearching = false
    @State private var matches: [CityMatch] = []
    /// nil = nothing searched yet, so an empty list is not read as "no such city".
    @State private var searchedQuery: String?
    @State private var task: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.inkMuted)
                TextField(placeholder, text: $query)
                    .font(Theme.sans(15, .semibold))
                    .foregroundStyle(Theme.inkDeep)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                if isSearching {
                    ProgressView().scaleEffect(0.7)
                } else if !query.isEmpty {
                    Button { clear() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(Theme.inkMuted.opacity(0.6))
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.bg))
            .onChange(of: query) { _, newValue in schedule(newValue) }

            ForEach(matches) { match in
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onSelect(match)
                    clear()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "mappin.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(Theme.amber)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(match.city)
                                .font(Theme.sans(15, .semibold))
                                .foregroundStyle(Theme.inkDeep)
                            if !match.subtitle.isEmpty {
                                Text(match.subtitle)
                                    .font(Theme.sans(12, .semibold))
                                    .foregroundStyle(Theme.inkMuted)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Theme.bg.opacity(0.6)))
                }
                .buttonStyle(.pressable)
            }

            if let searched = searchedQuery, matches.isEmpty, !isSearching {
                Text("No city matched \"\(searched)\". Try a larger city nearby, or check your connection.")
                    .font(Theme.sans(12, .semibold))
                    .foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Debounced; the previous keystroke's search is cancelled so a slow,
    /// stale answer cannot repaint the list after a faster, newer one.
    private func schedule(_ raw: String) {
        task?.cancel()
        let q = raw.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else {
            matches = []; searchedQuery = nil; isSearching = false
            return
        }
        isSearching = true
        task = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            let results = await search.search(q)
            guard !Task.isCancelled else { return }
            matches = results
            searchedQuery = q
            isSearching = false
        }
    }

    private func clear() {
        task?.cancel()
        query = ""; matches = []; searchedQuery = nil; isSearching = false
    }
}
