import SwiftUI
import UIKit

/// Press feedback for every tappable thing that is not a system control.
///
/// `.buttonStyle(.pressable)` was the app's default and it barely reacts to a
/// finger — a card or a pill sat perfectly still under the press, so a tap
/// read as "did that register?" (2026-11-26 review). This is the replacement:
/// a quick press-in that springs back, the same on every card and pill.
struct PressableButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            // The WHOLE frame is the target, as it was under `.plain`. A
            // custom style otherwise hit-tests only what is drawn, which left
            // every Spacer inside a row dead — "How scoring works" ignored
            // taps anywhere between its text and its chevron.
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.88 : 1)
            .animation(.spring(response: 0.2, dampingFraction: 0.65),
                       value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressableButtonStyle {
    static var pressable: PressableButtonStyle { PressableButtonStyle() }
}

/// The app's hero button: a soft pill with a gentle gradient and a tinted
/// glow, that presses IN while held and taps the Taptic Engine the moment the
/// finger lands (2026-11-26: the old hard "lip" under it read as a dated 3D
/// button next to the flat cards around it).
struct SinkButtonStyle: ButtonStyle {
    var color: Color = Theme.green
    var cornerRadius: CGFloat = 18

    func makeBody(configuration: Configuration) -> some View {
        SinkBody(configuration: configuration, color: color, cornerRadius: cornerRadius)
    }

    private struct SinkBody: View {
        let configuration: Configuration
        let color: Color
        let cornerRadius: CGFloat

        var body: some View {
            let pressed = configuration.isPressed
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            configuration.label
                .background(
                    shape.fill(LinearGradient(colors: [color.opacity(0.92), color],
                                              startPoint: .top, endPoint: .bottom))
                )
                .overlay(shape.strokeBorder(.white.opacity(0.18), lineWidth: 1))
                .overlay(shape.fill(Color.black.opacity(pressed ? 0.08 : 0)))
                .shadow(color: color.opacity(pressed ? 0.15 : 0.32),
                        radius: pressed ? 4 : 12, y: pressed ? 2 : 6)
                .scaleEffect(pressed ? 0.97 : 1)
                .animation(.spring(response: 0.18, dampingFraction: 0.7), value: pressed)
                .onChange(of: pressed) { _, isDown in
                    if isDown { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                }
        }
    }
}
