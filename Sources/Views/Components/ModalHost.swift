import SwiftUI

/// The app's one centred pop-up card, drawn above the tab bar.
///
/// Small things — how scoring works, the break's "welcome back", a new group
/// challenge, a badge's explanation — used to slide up from the bottom as
/// sheets (2026-11-26 review: "stuff pops up and swipes up from the bottom").
/// They now appear as a centred card, the language Journey's info pop-ups
/// already spoke, from ONE place, so every screen gets the same card, the same
/// dimming and the same spring.
///
/// `@Observable`, not `ObservableObject`: only `RootView`'s overlay reads
/// `content`, so presenting a card invalidates that overlay and nothing else.
/// Journey used to own its pop-ups as `@State`, and opening one re-evaluated
/// the entire page underneath — charts, calendar, challenges — which is the
/// stutter that showed on "How scoring works".
@Observable
@MainActor
final class ModalHost {
    private(set) var content: AnyView?
    /// Edge-to-edge overlays that bring their own chrome (the photo viewer),
    /// drawn above the tab bar like the cards.
    private(set) var fullScreen: AnyView?

    func presentFullScreen<V: View>(@ViewBuilder _ view: () -> V) {
        let built = AnyView(view())
        withAnimation(Theme.spring) { fullScreen = built }
    }

    func dismissFullScreen() {
        withAnimation(Theme.spring) { fullScreen = nil }
    }

    func present<V: View>(@ViewBuilder _ view: () -> V) {
        let built = AnyView(view())
        withAnimation(Theme.spring) { content = built }
    }

    func dismiss() {
        withAnimation(Theme.spring) { content = nil }
    }
}

/// What a card's own buttons call to close it ("Not yet", "Start the
/// challenge"). `@Environment(\.dismiss)` does nothing for an overlay.
private struct CloseModalKey: EnvironmentKey {
    static let defaultValue: @MainActor () -> Void = {}
}

/// Switch tabs from anywhere — "Dhikr while you wait" goes to the Dhikr tab
/// instead of opening a second copy of it in a sheet.
private struct SelectTabKey: EnvironmentKey {
    static let defaultValue: @MainActor (Int) -> Void = { _ in }
}

extension EnvironmentValues {
    var closeModal: @MainActor () -> Void {
        get { self[CloseModalKey.self] }
        set { self[CloseModalKey.self] = newValue }
    }

    var selectTab: @MainActor (Int) -> Void {
        get { self[SelectTabKey.self] }
        set { self[SelectTabKey.self] = newValue }
    }
}

extension View {
    /// The look of a page pushed onto a tab's stack from a root that hides the
    /// navigation bar: the bar comes back (with its back button), inline, over
    /// the app's ground.
    func pushedPage(_ title: String = "") -> some View {
        self
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
    }
}
