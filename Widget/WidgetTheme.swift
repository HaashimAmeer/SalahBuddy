import SwiftUI
import UIKit

/// v5 §3 — the app's palette, on somebody's home screen.
///
/// The widget is the app's face next to Mail and Weather, so it uses the app's
/// tokens (`Theme`, compiled into this target) rather than a second palette
/// that would drift: mint ground, dark-green ink, tier colours straight out of
/// the grid's colour language, and NEVER red — a missed prayer is `Theme.mist`
/// here exactly as it is inside the app.
///
/// What `Theme` cannot do on its own is dark mode. Its tokens are fixed hexes
/// chosen for a light app that has always drawn its own background; a widget
/// draws on whatever the person's home screen is, and mint ink on a dark tile
/// is unreadable. So each token below is a PAIR — the app's own colour in
/// light, its dark-ground counterpart in dark — resolved per trait collection
/// by UIKit, which is the only mechanism that works inside a widget's
/// render-once-and-cache lifecycle (an `@Environment(\.colorScheme)` read would
/// be resolved when the timeline was BUILT, not when the tile is drawn).
enum WidgetTheme {

    /// The tile itself. Mint in light, a deep green that keeps the same hue in
    /// dark — the palette is a garden either way, never a black rectangle.
    static let ground: Color = pair(light: Theme.bg, dark: ActivityTheme.ground)

    /// A raised element on the ground: the post chips, the count pill.
    static let surface: Color = pair(light: Theme.surface, dark: ActivityTheme.surface)

    /// Primary text.
    static let ink: Color = pair(light: Theme.inkDeep, dark: ActivityTheme.ink)

    /// Secondary text — times, labels, the people still to pray.
    static let inkMuted: Color = pair(light: Theme.inkMuted, dark: ActivityTheme.inkMuted)

    /// Hairlines and the empty half of the progress track.
    static let divider: Color = pair(light: Theme.greenSoft, dark: ActivityTheme.divider)

    /// The accent that carries the count. Same green as the app's primary
    /// action, lifted in dark so it holds against the deep ground.
    static let accent: Color = pair(light: Theme.green, dark: ActivityTheme.accent)

    /// The accent at rest — the fill behind a chip that has NOT happened yet,
    /// where solid `accent` would claim the prayer was already prayed.
    static let accentSoft: Color = pair(light: Theme.greenSoft, dark: ActivityTheme.accentSoft)

    /// XP/streak gold, and nothing else — same rule as in the app.
    static let gold: Color = pair(light: Theme.gold, dark: ActivityTheme.gold)

    /// One post's colour: the grid's language, unchanged (deep green on time,
    /// mid green prayed, amber late, blue for a make-up). Lifted a little in
    /// dark so amber and blue do not sink into the ground.
    static func tier(_ tier: LogTier) -> Color {
        let light: Color = Theme.color(for: tier == .qada ? .qada : .inWindow(tier))
        return pair(light: light, dark: ActivityTheme.tier(tier))
    }

    /// Resolve at DRAW time, per trait collection.
    private static func pair(light: Color, dark: Color) -> Color {
        Color(UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light)
        })
    }
}

/// The Live Activity's palette: `WidgetTheme`'s dark half, FIXED (2026-11-29).
///
/// A home-screen tile is drawn as one piece, so a per-trait pair resolves the
/// same way for every token on it. A Live Activity is not: on the Lock Screen
/// iOS resolves `activityBackgroundTint` and the content against different
/// trait collections, so in light mode the card drew dark-mode ink (white
/// title, peach XP) over a light-resolved green glass — legible in neither.
/// The Dynamic Island is black in both modes anyway. So the activity draws one
/// palette, the deep-green "garden at night" its dark mode already looked
/// right in, and there is nothing left for two resolutions to disagree about.
enum ActivityTheme {
    static let ground = Color(hex: 0x0E2019)
    static let surface = Color(hex: 0x18342A)
    static let ink = Color(hex: 0xE7F3EB)
    static let inkMuted = Color(hex: 0x9CB8A9)
    static let divider = Color(hex: 0x24493B)
    static let accent = Color(hex: 0x54D392)
    static let accentSoft = Color(hex: 0x1D3D30)
    static let gold = Color(hex: 0xF7C548)

    /// The last fifteen minutes (2026-11-29, palette "1"): apricot, then
    /// terracotta for the last five. Warm and muted on purpose — a bright
    /// yellow or a true red fought the deep green.
    static let closing = Color(hex: 0xF5B77A)
    static let closingUrgent = Color(hex: 0xE2725B)

    static func closing(_ stage: ClosingStage) -> Color {
        stage == .urgent ? closingUrgent : closing
    }

    static func tier(_ tier: LogTier) -> Color {
        switch tier {
        case .onTime: return Color(hex: 0x3FBF7A)
        case .prayed: return Color(hex: 0x54D392)
        case .lastCall, .closeCall: return Color(hex: 0xF5B77A)
        case .qada: return Color(hex: 0x86AEF7)
        case .forgot: return Color(hex: 0xA9BAB1)
        }
    }
}
