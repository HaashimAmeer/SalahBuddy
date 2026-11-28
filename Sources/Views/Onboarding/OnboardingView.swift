import SwiftUI
import CoreLocation
import UserNotifications

/// v2 onboarding — three soft steps: mascot welcome + name, goal-setting
/// ("which prayer is hardest?" incl. none — seeds the goal3 challenge),
/// then permissions + "Let's go!". Owned by the home agent.
struct OnboardingView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject var auth: AuthService
    @EnvironmentObject var circleService: CircleService
    @ObservedObject private var location = LocationProvider.shared

    /// The steps, in order (2026-11-27). The route depends on what signing in
    /// found, so the screens are named and `step` indexes the current route.
    enum Step: Equatable {
        case welcome, kind, goal, permissions, xp, account, circle, welcomeBack
    }

    @State var step = 0
    /// "Already have an account? Sign in" on the first screen jumps straight
    /// to the account step.
    @State var jumpedToSignIn = false
    /// Signing in found an existing account (a backup or a circle): the
    /// short welcome-back route replaces the setup.
    @State var returning = false
    @State var restoredCount = 0
    @State var restoring = false
    @State var showCreateCircle = false
    @State var showJoinCircle = false

    var route: [Step] {
        if returning { return [.welcomeBack, .permissions] }
        if jumpedToSignIn { return [.welcome, .account] }
        var r: [Step] = [.welcome, .kind, .goal, .permissions, .xp, .account]
        if auth.isSignedIn { r.append(.circle) }
        return r
    }

    var current: Step { route[min(step, route.count - 1)] }
    private var stepCount: Int { route.count }
    @State var name = ""
    @State private var kind: String?      // v3.2: "brother" / "sister" (optional)
    /// "Prefer not to say" is an answer too — it is what lets Continue on
    /// with `kind` still nil.
    @State private var kindAnswered = false
    @State private var hardest: Prayer?
    @State private var pickedGoal = false
    @State private var notifGranted = false
    /// The person picked a city on the permissions step (instead of, or after
    /// declining, the device's location).
    @State private var cityChosen = false
    /// "Choose a city instead" was tapped while location was still on offer.
    @State private var showCitySearch = false
    @State private var keyboardUp = false
    @State private var mascotIn = false
    /// Step 0 owns a TextField, so the keyboard is up when Continue is tapped.
    /// Advancing has to put it away FIRST — see `advance()`.
    @FocusState var nameFocused: Bool

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            decorations

            VStack(spacing: 0) {
                stepDots
                    .padding(.top, 18)

                GeometryReader { geo in
                ScrollView(showsIndicators: false) {
                    Group {
                        switch current {
                        case .welcome: welcomeStep
                        case .kind: kindStep
                        case .goal: goalStep
                        case .permissions: permissionsStep
                        case .xp: xpStep
                        case .account: accountStep
                        case .circle: circleStep
                        case .welcomeBack: welcomeBackStep
                        }
                    }
                    // One identity per step + an explicit crossfade. The switch
                    // already changed identity implicitly, which left SwiftUI
                    // diffing two structurally unrelated trees and animating
                    // the difference as a layout change. Saying "these are
                    // different views, fade between them" is both cheaper and
                    // what it looked like it was meant to do.
                    .id(step)
                    .transition(.opacity)
                    .padding(.horizontal, 24)
                    // Room under the progress dots even when a step is tall
                    // enough to fill the screen (2026-11-27).
                    .padding(.top, 32)
                    .padding(.bottom, 24)
                    // Centred in the space between the dots and the footer,
                    // growing past it (and scrolling) only when a step is
                    // taller. Every step used to hug the top and leave the
                    // lower half of the phone empty.
                    // Optically centred (2026-11-27): the middle of the top 86%, a
                    // little above true centre, so the name field and the
                    // promises don't sit in the bottom half of the phone.
                    .frame(minHeight: geo.size.height * (current == .account ? 1 : 0.86),
                           alignment: .center)
                }
                }

                // On the location step the keyboard is for the city search,
                // and a footer riding up on it covered the very results being
                // typed for — so there it steps aside while typing. On the
                // name step it stays, so Continue is reachable.
                if !(keyboardUp && current == .permissions) {
                    footer
                        .padding(.horizontal, 24)
                        .padding(.bottom, current == .account ? 80 : 24)
                }
            }
        }
        // NO implicit .animation(_:value: step) here. Every mutation of `step`
        // already goes through withAnimation(Theme.spring), so a container-wide
        // implicit animation animated each step change TWICE. Worse, an
        // implicit animation on the whole ZStack also captures layout changes
        // this view did not cause — including the keyboard's own safe-area
        // resize — and re-times the system's dismissal curve to our spring.
        // That is why the jank only ever showed on a device: the Simulator
        // defaults to a connected hardware keyboard, so the software keyboard
        // never appears and never joins the transition.
        .onAppear {
            withAnimation(.spring(response: 0.6, dampingFraction: 0.55)) { mascotIn = true }
            refreshNotificationStatus()
        }
        .scrollDismissesKeyboard(.interactively)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardUp = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardUp = false
        }
    }

    // MARK: - Chrome

    /// Subtle crescent/star accents per §2.
    private var decorations: some View {
        VStack {
            HStack {
                Spacer()
                Image(systemName: "moon.stars.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(Theme.green.opacity(0.14))
                    .padding(.trailing, 30)
                    .padding(.top, 60)
            }
            Spacer()
        }
        .ignoresSafeArea()
    }

    private var stepDots: some View {
        HStack(spacing: 8) {
            ForEach(0..<stepCount, id: \.self) { i in
                Capsule()
                    .fill(i == step ? Theme.green : Theme.greenSoft)
                    .frame(width: i == step ? 22 : 8, height: 8)
            }
        }
    }

    private var footerTitle: String {
        if current == .circle && circleService.phase != .inCircle { return "Just me for now" }
        return step == stepCount - 1 ? "Let's go! 🚀" : "Continue"
    }

    /// The account step brings its own buttons (sign in, or skip) — the
    /// footer's Continue only appears there once you ARE signed in.
    private var showsContinue: Bool {
        current != .account || auth.isSignedIn
    }

    private var footer: some View {
        VStack(spacing: 10) {
            if showsContinue {
                ChunkyButton(title: footerTitle, color: Theme.green, isEnabled: canContinue) {
                    advance()
                }
            } else if current == .account && !restoring {
                // The account step's actions all live in the footer
                // (2026-11-27): Apple, Google, and the way past — together at
                // the bottom, with the promises centred above.
                SignInPanel(skipTitle: jumpedToSignIn ? "Back" : "Skip for now",
                            skipNote: jumpedToSignIn ? nil : "You can sign in any time from Settings.",
                            parts: .buttons,
                            onSkip: skipAccount,
                            onSignedIn: { hadCircle in handleSignedIn(hadCircle: hadCircle) })
            }
            if current == .permissions && !locationResolved {
                // An explicit way past, naming what it costs — the old screen
                // let Continue fall through to the default city silently.
                Button {
                    advance()
                } label: {
                    Text("Skip — use \(state.settings.locationName) times for now")
                        .font(Theme.sans(13, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                        .underline()
                }
                .buttonStyle(.pressable)
            }
            if step > 0 && !returning && current != .account {
                Button {
                    withAnimation(Theme.spring) {
                        if jumpedToSignIn { jumpedToSignIn = false; step = 0 } else { step -= 1 }
                    }
                } label: {
                    Text("Back")
                        .font(Theme.sans(14, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                }
                .buttonStyle(.pressable)
            }
        }
    }

    /// Each step asks for one thing, and Continue waits for it (2026-11-27):
    /// a name, a brother/sister/prefer-not answer, a goal (or "None, really").
    private var canContinue: Bool {
        guard !restoring else { return false }
        switch current {
        case .welcome: return !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .kind: return kindAnswered
        case .goal: return pickedGoal
        case .permissions: return locationResolved
        default: return true
        }
    }

    private func advance() {
        // Drop the keyboard before the step animation rather than alongside it.
        // Two concurrent animations over the same layout is the whole bug: the
        // keyboard's dismissal resizes the safe area while the step transition
        // is mid-flight, and the ScrollView re-resolves its content offset
        // against a height that is still moving.
        nameFocused = false
        if step < stepCount - 1 {
            withAnimation(Theme.spring) { step += 1 }
        } else {
            finish()
        }
    }

    // MARK: - Step 0: welcome + name

    private var welcomeStep: some View {
        VStack(spacing: 22) {
            MascotView(mood: .happy, size: 120)
                .scaleEffect(mascotIn ? 1 : 0.6)
                .opacity(mascotIn ? 1 : 0)

            VStack(spacing: 6) {
                Text("Hi! I'm Hilal 🌙")
                    .font(Theme.sans(28, .bold))
                    .foregroundStyle(Theme.inkDeep)
                // v3.9: everyone starts solo, so the tagline can't promise a
                // circle on day one — it points at one instead.
                Text("One salah at a time — just you to start,\nand a circle whenever you want one.")
                    .font(Theme.sans(15, .semibold))
                    .foregroundStyle(Theme.inkMuted)
                    .multilineTextAlignment(.center)
            }

            nameCard

            // Reinstalls and new phones skip the setup (2026-11-27).
            Button {
                nameFocused = false
                withAnimation(Theme.spring) { jumpedToSignIn = true; step = 1 }
            } label: {
                (Text("Already have an account? ").foregroundStyle(Theme.inkMuted)
                 + Text("Sign in").foregroundStyle(Theme.green).bold())
                    .font(Theme.sans(15, .semibold))
            }
            .buttonStyle(.pressable)
        }
    }

    private var nameCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("What should we call you?")
                .font(Theme.sans(15, .semibold))
                .foregroundStyle(Theme.inkDeep)
            TextField("Your name", text: $name)
                .focused($nameFocused)
                .submitLabel(.done)
                .onSubmit { nameFocused = false }
                .font(Theme.sans(18, .semibold))
                .foregroundStyle(Theme.inkDeep)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Theme.bg)
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(Theme.inkMuted.opacity(0.25), lineWidth: 1)
                        )
                )
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    // MARK: - Step 1: brother / sister (v3.2, optional)

    private var kindStep: some View {
        VStack(spacing: 18) {
            Text("A little about you")
                .font(Theme.sans(26, .bold))
                .foregroundStyle(Theme.inkDeep)
            Text("It helps us tailor things, like Jumma on Fridays or gentle breaks when you can't pray.")
                .font(Theme.sans(14, .semibold))
                .foregroundStyle(Theme.inkMuted)
                .multilineTextAlignment(.center)

            HStack(spacing: 12) {
                // v3.8: settled on 🧔🏽‍♂️ for brother.
                kindChip("brother", emoji: "🧔🏽‍♂️", label: "Brother")
                kindChip("sister", emoji: "🧕", label: "Sister")
            }

            // A choice like the other two, not a link that skips ahead.
            Button {
                kind = nil
                kindAnswered = true
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } label: {
                Text("Prefer not to say")
                    .font(Theme.sans(15, kindAnswered && kind == nil ? .bold : .semibold))
                    .foregroundStyle(kindAnswered && kind == nil ? Theme.inkDeep : Theme.inkMuted)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(kindAnswered && kind == nil ? Theme.greenSoft : Theme.surface,
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(kindAnswered && kind == nil ? Theme.green : Theme.mist.opacity(0.5),
                                      lineWidth: 1.5))
            }
            .buttonStyle(.pressable)
        }
    }

    private func kindChip(_ value: String, emoji: String, label: String) -> some View {
        let selected = kind == value
        return Button {
            kind = value
            kindAnswered = true
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } label: {
            VStack(spacing: 8) {
                Text(emoji).font(.system(size: 40))
                Text(label)
                    .font(Theme.sans(16, selected ? .bold : .semibold))
                    .foregroundStyle(selected ? Theme.inkDeep : Theme.inkMuted)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 22)
            .background(selected ? Theme.greenSoft : Theme.surface,
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(selected ? Theme.green : Theme.mist.opacity(0.5), lineWidth: 1.5)
            )
        }
        .buttonStyle(.pressable)
    }

    // MARK: - Step 1: goal setting

    private var goalStep: some View {
        VStack(spacing: 22) {

            VStack(spacing: 6) {
                Text("Which prayer is hardest for you?")
                    .font(Theme.sans(22, .bold))
                    .foregroundStyle(Theme.inkDeep)
                    .multilineTextAlignment(.center)
                Text("We'll make it your goal — gentle nudges,\nextra XP when you stick with it.")
                    .font(Theme.sans(14, .semibold))
                    .foregroundStyle(Theme.inkMuted)
                    .multilineTextAlignment(.center)
            }

            VStack(spacing: 10) {
                ForEach(Prayer.allCases) { prayer in
                    goalRow(title: "\(prayer.emoji) \(prayer.displayName)",
                            subtitle: goalSubtitle(for: prayer),
                            isSelected: pickedGoal && hardest == prayer) {
                        hardest = prayer
                        pickedGoal = true
                    }
                }
                goalRow(title: "😌 None, really",
                        subtitle: "I'll keep my own pace",
                        isSelected: pickedGoal && hardest == nil) {
                    hardest = nil
                    pickedGoal = true
                }
            }
        }
    }

    private func goalSubtitle(for prayer: Prayer) -> String {
        switch prayer {
        case .fajr: return "Those early mornings…"
        case .dhuhr: return "Busy middle of the day"
        case .asr: return "The afternoon slips by"
        case .maghrib: return "Right at dinnertime"
        case .isha: return "Sleep wins sometimes"
        }
    }

    private func goalRow(title: String, subtitle: String,
                         isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(Theme.spring) { action() }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(Theme.sans(16, .semibold))
                        .foregroundStyle(Theme.inkDeep)
                    Text(subtitle)
                        .font(Theme.sans(12, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                }
                Spacer(minLength: 8)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(isSelected ? Theme.green : Theme.inkMuted.opacity(0.35))
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(isSelected ? Theme.greenSoft.opacity(0.6) : Theme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(isSelected ? Theme.green.opacity(0.6) : .clear, lineWidth: 1.5)
            )
        }
        .buttonStyle(.pressable)
    }

    // MARK: - Step 2: permissions

    private var permissionsStep: some View {
        VStack(spacing: 22) {
            MascotView(mood: .happy, size: 84)

            VStack(spacing: 6) {
                Text("Your prayer times")
                    .font(Theme.sans(24, .bold))
                    .foregroundStyle(Theme.inkDeep)
                Text("They depend on where you are.")
                    .font(Theme.sans(15, .semibold))
                    .foregroundStyle(Theme.inkMuted)
                    .multilineTextAlignment(.center)
            }

            locationCard
            remindersCard
        }
        .onAppear {
            // Permission already granted (a reinstall, or a city picked once
            // before) used to leave this on "Finding you…" for good: follow the
            // device again and ask for a fresh fix (2026-11-27).
            guard locationGranted, !cityChosen else { return }
            if !state.settings.useDeviceLocation { state.settings.useDeviceLocation = true }
            location.refreshLocation(force: true)
        }
    }

    // MARK: Location

    private var locationGranted: Bool {
        location.authorizationStatus == .authorizedWhenInUse
            || location.authorizationStatus == .authorizedAlways
    }

    private var locationDenied: Bool {
        location.authorizationStatus == .denied || location.authorizationStatus == .restricted
    }

    /// Prayer times are pinned to a real place: the device's, or a city the
    /// person picked. Granting permission alone is not enough — the fix has to
    /// have landed, or the screen would claim a city it does not have.
    private var locationResolved: Bool {
        cityChosen || (locationGranted && state.isUsingDeviceLocation)
    }

    private var locationCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ZStack {
                    Circle().fill(Theme.qadaBlue.opacity(0.16)).frame(width: 42, height: 42)
                    Image(systemName: "location.fill")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Theme.qadaBlue)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(locationTitle)
                        .font(Theme.sans(17, .bold))
                        .foregroundStyle(Theme.inkDeep)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text(locationSubtitle)
                        .font(Theme.sans(12.5, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if locationResolved && !showCitySearch {
                    // Changing the city sits ON the row it changes
                    // (2026-11-27) — it was an underlined line under the Asr
                    // picker that read as a footnote.
                    Button {
                        withAnimation(Theme.spring) { showCitySearch = true }
                    } label: {
                        Text("Change")
                            .font(Theme.sans(14, .bold))
                            .foregroundStyle(Theme.green)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Capsule().fill(Theme.greenSoft))
                    }
                    .buttonStyle(.pressable)
                } else if locationGranted && !cityChosen {
                    ProgressView()
                }
            }

            if !locationResolved && !locationGranted && !locationDenied && !showCitySearch {
                ChunkyButton(title: "Use my location", color: Theme.qadaBlue, isEnabled: true) {
                    location.requestPermission()
                }
                Button {
                    withAnimation(Theme.spring) { showCitySearch = true }
                } label: {
                    Text("Choose a city instead")
                        .font(Theme.sans(13, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                        .underline()
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.pressable)
            } else if locationGranted && !locationResolved && !showCitySearch {
                Button {
                    withAnimation(Theme.spring) { showCitySearch = true }
                } label: {
                    Text("Choose a city instead")
                        .font(Theme.sans(13, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                        .underline()
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.pressable)
            } else if showCitySearch || locationDenied {
                CitySearchField(placeholder: "Search for your city") { match in
                    state.chooseCity(match)
                    withAnimation(Theme.spring) {
                        cityChosen = true
                        showCitySearch = false
                    }
                }
            }

            if locationResolved && !showCitySearch {
                Divider()
                // One row (2026-11-27): the label and its choice side by side.
                HStack(spacing: 12) {
                    Text("Asr")
                        .font(Theme.sans(15, .semibold))
                        .foregroundStyle(Theme.inkDeep)
                    SegmentedChoice(options: [.init(AsrMadhab.shafi, "Standard"),
                                              .init(AsrMadhab.hanafi, "Hanafi")],
                                    selection: $state.settings.madhab)
                }
            }
        }
        .padding(16)
        .cardStyle()
        .animation(Theme.spring, value: locationResolved)
    }

    private var locationTitle: String {
        if locationResolved { return state.activeLocationName }
        if locationDenied { return "Pick your city" }
        if locationGranted { return "Finding you…" }
        return "Where do you pray?"
    }

    private var locationSubtitle: String {
        if locationResolved {
            if let schedule = state.todaySchedule,
               let next = schedule.windows.first(where: { $0.start > AppClock.now }) {
                return "Next: \(next.prayer.displayName) at \(next.start.formatted(date: .omitted, time: .shortened))"
            }
            return "Prayer times set for here"
        }
        if locationDenied { return "Location is off, so search for where you are." }
        if locationGranted { return "Getting your location for accurate times." }
        return "We use it only to work out prayer times."
    }

    // MARK: Reminders

    /// A real button (2026-11-27): the row used to be the button, with only
    /// a chevron to say so, and people didn't know to tap it.
    private var remindersCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ZStack {
                    Circle().fill(Theme.gold.opacity(0.16)).frame(width: 42, height: 42)
                    Image(systemName: "bell.fill")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Theme.gold)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Prayer reminders")
                        .font(Theme.sans(17, .bold))
                        .foregroundStyle(Theme.inkDeep)
                    Text(notifGranted ? "Reminders are on 🎉"
                         : "When each prayer comes in, and a last call before it closes.")
                        .font(Theme.sans(12.5, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if notifGranted {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(Theme.green)
                }
            }
            if !notifGranted {
                ChunkyButton(title: "Turn on reminders", color: Theme.green, isEnabled: true) {
                    requestNotifications()
                }
                Text("Recommended. You can fine-tune them in Settings.")
                    .font(Theme.sans(12.5, .semibold))
                    .foregroundStyle(Theme.inkMuted)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(16)
        .cardStyle()
        .animation(Theme.spring, value: notifGranted)
    }

    private func requestNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            Task { @MainActor in
                notifGranted = granted
                if granted {
                    var s = state.settings
                    s.notificationsEnabled = true
                    state.settings = s
                }
            }
        }
    }

    private func refreshNotificationStatus() {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            Task { @MainActor in
                notifGranted = settings.authorizationStatus == .authorized
                    || settings.authorizationStatus == .provisional
            }
        }
    }

    // MARK: - Finish

    func finish() {
        if returning {
            // Everything came back from the backup — only mark this phone done.
            var s = state.settings
            s.hasOnboarded = true
            state.settings = s
            return
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { state.setName(trimmed) }
        // v3.9: new accounts start solo — the circle begins empty and grows one
        // invite at a time. Set before the settings write so the refresh it
        // triggers already derives the empty circle.
        state.markStartedSolo()
        var s = state.settings
        s.memberKind = kind
        s.hardestPrayer = hardest          // seeds the goal3 challenge
        s.hasOnboarded = true
        state.settings = s                 // single write: didSet persists + refreshes
    }
}

// MARK: - Steps 4–5 (v5 mockup)

extension OnboardingView {

    /// Step 4: earlier = more XP. The four parts of a window, as `LogTier`
    /// scores them.
    var xpStep: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Earlier = more XP ⚡")
                    .font(Theme.sans(28, .heavy))
                    .foregroundStyle(Theme.inkDeep)
                Text("Pray, snap your spot, and post. The sooner in the window, the more you earn.")
                    .font(Theme.sans(15, .semibold))
                    .foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // The window, drawn as a timeline: four parts, each with its score
            // stacked over it, and the two ends labelled so "first part" means
            // something without a sentence explaining it.
            VStack(spacing: 10) {
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(Self.quarters, id: \.label) { quarter in
                        VStack(spacing: 8) {
                            Text("+\(quarter.tier.xp)")
                                .font(Theme.sans(22, .heavy))
                                .foregroundStyle(quarter.color)
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(quarter.color)
                                .frame(height: quarter.barHeight)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                HStack {
                    Text("Window opens")
                    Spacer()
                    Text("closes")
                }
                .font(Theme.sans(12, .bold))
                .foregroundStyle(Theme.inkMuted)
            }
            .padding(18)
            .cardStyle()

            VStack(spacing: 10) {
                bonusRow(emoji: "🕌", title: "Prayed in jamaat?",
                         detail: "Always counts as +\(LogTier.onTime.xp)")
                bonusRow(emoji: "💙", title: "Missed the window?",
                         detail: "Make it up the same day for +\(LogTier.qada.xp)")
            }
        }
    }

    private func bonusRow(emoji: String, title: String, detail: String) -> some View {
        HStack(spacing: 12) {
            Text(emoji)
                .font(.system(size: 22))
                .frame(width: 42, height: 42)
                .background(Circle().fill(Theme.greenSoft.opacity(0.6)))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(Theme.sans(15, .bold))
                    .foregroundStyle(Theme.inkDeep)
                Text(detail)
                    .font(Theme.sans(13, .semibold))
                    .foregroundStyle(Theme.inkMuted)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .cardStyle()
    }

    /// Four colours that read as a gradient from best to least, without red
    /// (Theme rule). The last two used to be near-identical oranges.
    private static let quarters: [(tier: LogTier, label: String, color: Color, barHeight: CGFloat)] = [
        (.onTime, "First", Color(hex: 0x1F8A50), 44),
        (.prayed, "Second", Theme.green, 32),
        (.lastCall, "Third", Theme.gold, 24),
        (.closeCall, "Last", Theme.amber, 18),
    ]

    /// Signed in: start a circle or join one, right here (2026-11-27).
    var circleStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Pray with your people")
                .font(Theme.sans(28, .heavy))
                .foregroundStyle(Theme.inkDeep)
            if let circle = circleService.snapshot.circle, circleService.phase == .inCircle {
                VStack(alignment: .leading, spacing: 12) {
                    Text("\(circle.emoji) You're in \(circle.name)")
                        .font(Theme.sans(18, .bold))
                        .foregroundStyle(Theme.inkDeep)
                    Text("Invite code")
                        .font(Theme.sans(12, .heavy))
                        .foregroundStyle(Theme.inkMuted)
                    Text(circle.code)
                        .font(.system(size: 30, weight: .heavy, design: .monospaced))
                        .foregroundStyle(Theme.green)
                    ShareLink(item: "Pray with me? 🌙 Join my circle on SalahBuddy with this code: \(circle.code)\n\n\(AppState.inviteLink(code: circle.code))") {
                        Label("Send an invite", systemImage: "square.and.arrow.up")
                            .font(Theme.sans(15, .bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(Capsule().fill(Theme.green))
                    }
                }
                .padding(18)
                .cardStyle()
            } else {
                Text("Post your prayer and your circle's photos come in underneath it, live.")
                    .font(Theme.sans(15, .semibold))
                    .foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                circleChoice(emoji: "✨", title: "Start a circle",
                             detail: "Name it, then share a six-letter code.") {
                    showCreateCircle = true
                }
                circleChoice(emoji: "🤝", title: "Join with a code",
                             detail: state.pendingJoinCode.map { "Your invite code \($0) is ready." }
                                ?? "Type the code a friend sent you.") {
                    showJoinCircle = true
                }
            }
        }
        .sheet(isPresented: $showCreateCircle) { CreateCircleSheet().presentationDetents([.large]) }
        .sheet(isPresented: $showJoinCircle) {
            JoinCircleSheet(initialCode: state.pendingJoinCode).presentationDetents([.large])
        }
        .onAppear {
            // Arrived through an invite link: open the join screen, code in.
            if state.pendingJoinCode != nil, circleService.phase != .inCircle { showJoinCircle = true }
        }
        .onChange(of: circleService.phase) { _, phase in
            if phase == .inCircle { state.pendingJoinCode = nil }
        }
    }

    private func circleChoice(emoji: String, title: String, detail: String,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Text(emoji)
                    .font(.system(size: 26))
                    .frame(width: 52, height: 52)
                    .background(Circle().fill(Theme.greenSoft))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(Theme.sans(17, .bold))
                        .foregroundStyle(Theme.inkDeep)
                    Text(detail)
                        .font(Theme.sans(14, .medium))
                        .foregroundStyle(Theme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Theme.inkMuted)
            }
            .padding(16)
            .cardStyle()
        }
        .buttonStyle(.pressable)
    }

    /// "Save your progress" — the account, right before Today (2026-11-27).
    var accountStep: some View {
        VStack(spacing: 20) {
            MascotView(mood: .happy, size: 84)
            VStack(spacing: 6) {
                Text(jumpedToSignIn ? "Welcome back 👋" : "Save your progress")
                    .font(Theme.sans(26, .heavy))
                    .foregroundStyle(Theme.inkDeep)
                Text(jumpedToSignIn
                     ? "Sign in with the account you used before."
                     : "Back up your journey and pray with real friends.")
                    .font(Theme.sans(15, .semibold))
                    .foregroundStyle(Theme.inkMuted)
                    .multilineTextAlignment(.center)
            }
            if restoring {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Looking for your journey…")
                        .font(Theme.sans(15, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
            } else if auth.isSignedIn {
                Label("You're signed in", systemImage: "checkmark.circle.fill")
                    .font(Theme.sans(17, .bold))
                    .foregroundStyle(Theme.green)
                    .padding(.vertical, 30)
            } else {
                SignInPanel(skipTitle: "", skipNote: nil, showsSkip: false, parts: .promises,
                            onSkip: skipAccount,
                            onSignedIn: { hadCircle in handleSignedIn(hadCircle: hadCircle) })
            }
        }
    }

    func skipAccount() {
        if jumpedToSignIn {
            withAnimation(Theme.spring) { jumpedToSignIn = false; step = 0 }
        } else {
            finish()
        }
    }

    /// After sign-in: is this an account we already know? A backup or a
    /// circle means yes — restore and take the short route. Otherwise carry
    /// on with setup (name prefilled from Apple or Google if we had none).
    func handleSignedIn(hadCircle: Bool) {
        restoring = true
        Task { @MainActor in
            let remote = try? await JourneyBackup.shared.fetch()
            if let remote { restoredCount = state.applyRestore(remote) }
            restoring = false
            if remote != nil || hadCircle {
                withAnimation(Theme.spring) {
                    jumpedToSignIn = false
                    returning = true
                    step = 0
                }
            } else if jumpedToSignIn {
                if name.trimmingCharacters(in: .whitespaces).isEmpty { name = state.profile.name }
                withAnimation(Theme.spring) { jumpedToSignIn = false; step = 1 }
            } else {
                // A new account at the end of setup: on to the circle step.
                withAnimation(Theme.spring) { step += 1 }
            }
        }
    }

    /// The short route's first screen: what came back.
    var welcomeBackStep: some View {
        VStack(spacing: 20) {
            MascotView(mood: .happy, size: 120)
            VStack(spacing: 8) {
                Text("Welcome back\(state.profile.name.isEmpty ? "" : ", \(state.profile.name)") 👋")
                    .font(Theme.sans(26, .heavy))
                    .foregroundStyle(Theme.inkDeep)
                    .multilineTextAlignment(.center)
                Text("Everything's right where you left it.")
                    .font(Theme.sans(15, .semibold))
                    .foregroundStyle(Theme.inkMuted)
            }
            VStack(alignment: .leading, spacing: 14) {
                if restoredCount > 0 {
                    restoredRow(emoji: "📿", text: "\(restoredCount) prayers restored")
                    restoredRow(emoji: "🔥", text: "Your \(state.profile.streak)-day streak and \(state.profile.earnedBadges.count) badges")
                }
                if let circle = circleService.snapshot.circle {
                    restoredRow(emoji: circle.emoji, text: "You're in \(circle.name)")
                } else {
                    restoredRow(emoji: "🤝", text: "Start or join a circle from the Circle tab")
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle()
        }
    }

    private func restoredRow(emoji: String, text: String) -> some View {
        HStack(spacing: 12) {
            Text(emoji).font(.system(size: 22))
            Text(text)
                .font(Theme.sans(16, .semibold))
                .foregroundStyle(Theme.inkDeep)
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Permission row

/// One tappable permission row: icon bubble, title/subtitle, check or chevron.
struct OnboardingPermissionRow: View {
    let icon: String
    let tint: Color
    let title: String
    let subtitle: String
    let granted: Bool
    let action: () -> Void

    var body: some View {
        Button {
            guard !granted else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(tint.opacity(0.16))
                        .frame(width: 42, height: 42)
                    Image(systemName: icon)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(tint)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(Theme.sans(16, .semibold))
                        .foregroundStyle(Theme.inkDeep)
                    Text(subtitle)
                        .font(Theme.sans(12, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                        .lineLimit(2)
                }

                Spacer(minLength: 8)

                Image(systemName: granted ? "checkmark.circle.fill" : "chevron.right.circle.fill")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(granted ? Theme.green : Theme.inkMuted.opacity(0.5))
            }
        }
        .buttonStyle(.pressable)
        .animation(Theme.spring, value: granted)
    }
}
