import SwiftUI

/// The app-wide "Undo" bar (2026-11-26): what you just did, and a way to take
/// it back, for five seconds. Sits just above the tab bar on every tab.
///
/// The countdown lives HERE, in `.task(id:)`, not in `AppState`: a post opens
/// the celebration card first, and the five seconds should start when the bar
/// can actually be seen, not while it waits behind that card.
struct UndoToast: View {
    let offer: AppState.UndoOffer
    @EnvironmentObject private var state: AppState

    static let seconds: Double = 5

    var body: some View {
        HStack(spacing: 12) {
            Text(offer.message)
                .font(Theme.sans(14, .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .contentTransition(.opacity)
            Spacer(minLength: 4)
            Button { withAnimation(Theme.spring) { state.takeUndo() } } label: {
                Text("Undo")
                    .font(Theme.sans(14, .heavy))
                    .foregroundStyle(Color(hex: 0x8FE3B0))
                    .padding(.horizontal, 6)
                    .frame(height: 36)
            }
            .buttonStyle(.pressable)
        }
        .padding(.leading, 18)
        .padding(.trailing, 10)
        .frame(height: 52)
        .background(Capsule().fill(Theme.inkDeep))
        .shadow(color: .black.opacity(0.2), radius: 12, y: 4)
        .padding(.horizontal, 20)
        // Swipe it away early.
        .gesture(DragGesture(minimumDistance: 10).onEnded { v in
            if v.translation.height > 20 {
                withAnimation(Theme.spring) { state.dismissUndo(offer.id) }
            }
        })
        .task(id: offer.id) {
            try? await Task.sleep(for: .seconds(Self.seconds))
            guard !Task.isCancelled else { return }
            withAnimation(Theme.spring) { state.dismissUndo(offer.id) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Undo") { state.takeUndo() }
    }
}
