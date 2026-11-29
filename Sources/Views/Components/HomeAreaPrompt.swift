import SwiftUI

/// Asked ONCE, the first time somebody tags a prayer Home (2026-11-28):
/// may the circle see the neighbourhood? A small card under the place chips,
/// never a modal — it must not stand between a quick snap and Post. Not
/// answering means "no"; Settings has the switch to change it later.
struct HomeAreaPrompt: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Text("🏠").font(.system(size: 22))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Show your circle your neighbourhood?")
                        .font(Theme.sans(15, .bold))
                        .foregroundStyle(Theme.inkDeep)
                    Text(state.settings.homeAreaName.map {
                        "Friends would see \"Home · \($0)\", never your address."
                    } ?? "Friends would see your neighbourhood, never your address.")
                        .font(Theme.sans(12.5, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 10) {
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    withAnimation(Theme.spring) { state.setShareHomeArea(true) }
                } label: {
                    Text("Show neighbourhood")
                        .font(Theme.sans(14, .bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(Theme.green))
                }
                .buttonStyle(.pressable)
                Button {
                    withAnimation(Theme.spring) { state.setShareHomeArea(false) }
                } label: {
                    Text("Just \"Home\"")
                        .font(Theme.sans(14, .bold))
                        .foregroundStyle(Theme.green)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Capsule().strokeBorder(Theme.green.opacity(0.5), lineWidth: 1.5))
                }
                .buttonStyle(.pressable)
            }
        }
        .padding(14)
        .background(Theme.bg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onAppear { state.refreshHomeAreaName() }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }
}
