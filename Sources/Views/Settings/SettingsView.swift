import SwiftUI
import ActivityKit
import UserNotifications
import UIKit
import PhotosUI

/// Settings tab (v3.6 rehaul) — a proper profile section (photo + name) up
/// top, then the occasional controls: breaks & travel (moved here from Today),
/// prayer-time calculation, location (editable when not using the device),
/// notification options, About, and a DEBUG developer section.
struct SettingsView: View {
    @ObservedObject private var photoBackup = PhotoCloudBackup.shared
    @EnvironmentObject private var state: AppState
    // v4: the developer card is where demo and real circles are told apart,
    // and where an account is signed out again.
    @EnvironmentObject private var auth: AuthService
    @EnvironmentObject private var circleService: CircleService
    @Environment(\.scenePhase) private var scenePhase

    @State private var name: String = ""
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    @State private var showDeniedAlert = false
    @State private var showResetConfirm = false
    /// Re-renders the Developer row the moment the 7-tap unlock lands.
    @AppStorage(BuildEnv.developerUnlockKey) private var developerUnlocked = false
    @State private var versionTaps = 0
    @ObservedObject private var remoteConfig = RemoteConfig.shared
    /// Confirmation for "Fill 3-week demo history", which rewrites history on
    /// screens you cannot see from here.
    @State private var demoFillReceipt: String?
    @State private var demoFillDismissTask: Task<Void, Never>?
    // v4 §1: account deletion. Separate from `showResetConfirm` on purpose —
    // one wipes this phone and leaves the server alone, the other does exactly
    // the opposite, and sharing a flag between them is how they get confused.
    @State private var showDeleteAccountConfirm = false
    @State private var isDeletingAccount = false
    @State private var deleteAccountFailed = false
    // v4.1: saved places became a list you can name, move and prune one at a
    // time, which needs a screen rather than the one-line summary that used to
    // sit here with a single "forget everything" button.
    @State private var showSavedPlaces = false

    @State private var showSignIn = false

    /// v5 (mockup): iOS-style — a root list of what you flip or glance at,
    /// and everything you CHOOSE behind a row that slides in a page. The cards
    /// themselves are unchanged; only where they sit moved.
    private enum Page: Hashable {
        case profile, prayerTimes, circleAndWidget, help, developer
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 16) {
                        header
                        topRow
                        notificationsCard
                        BreakAndTravelCard()
                        navGroup
                        if BuildEnv.isBeta { betaCard }
                        Text("Made with 🤲 to help you keep all five, every day.")
                            .font(Theme.sans(13, .semibold))
                            .foregroundStyle(Theme.inkMuted)
                            .padding(.top, 4)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Page.self) { page in
                detail(page)
            }
            // Pushed, not sheets (2026-11-26): multi-step flows slide in from
            // the right like every other Settings page.
            .navigationDestination(isPresented: $showSignIn) {
                SignInSheet()
                    .environmentObject(auth)
                    .environmentObject(circleService)
                    .pushedPage()
            }
            .navigationDestination(isPresented: $showSavedPlaces) {
                SavedPlacesSheet()
                    .environmentObject(state)
            }
        }
        .tint(Theme.inkDeep)
        .onAppear {
            name = state.profile.name
            refreshNotificationStatus()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshNotificationStatus() }
        }
        // These three used to call NotificationManager.reschedule() again.
        // `AppState.settings.didSet` already reschedules on EVERY settings
        // write, so each of them ran the whole cancel-and-requeue twice — and
        // it happens synchronously, on the main thread, inside whatever
        // animation the control that changed the setting started. That is what
        // made the Asr madhab toggle stutter: a JSON write, a full Adhan
        // schedule recompute and two notification requeues landing between the
        // spring's first and second frame.
        .alert("Notifications are off", isPresented: $showDeniedAlert) {
            Button("Open Settings") { openSystemSettings() }
            Button("Not now", role: .cancel) {}
        } message: {
            Text("SalahBuddy needs permission to remind you. Enable notifications in the system Settings app.")
        }
        .confirmationDialog("Reset all data?", isPresented: $showResetConfirm, titleVisibility: .visible) {
            Button("Reset everything", role: .destructive) {
                state.resetAllData()
                NotificationManager.shared.cancelAll()
                name = ""
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(auth.isSignedIn
                 ? "Logs, XP, streak and badges will be erased from this phone, your account's backup and your iCloud photos. This cannot be undone."
                 : "Logs, XP, streak, and badges will be erased. This cannot be undone.")
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("Settings")
                .font(Theme.sans(30, .bold))
                .foregroundStyle(Theme.inkDeep)
            Image(systemName: "moon.stars.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.green.opacity(0.55))
                .offset(y: -6)
            Spacer()
        }
        .padding(.top, 16)
    }

    // MARK: - Root list (v5 mockup)

    /// Signed out: a banner that sells the circle. Signed in: your profile row.
    /// Either way the profile page is one tap away.
    @ViewBuilder
    private var topRow: some View {
        if !auth.isSignedIn {
            VStack(alignment: .leading, spacing: 10) {
                Text("🌷 🌸 🎨").font(.system(size: 22))
                Text("Pray with real friends")
                    .font(Theme.sans(18, .heavy))
                    .foregroundStyle(Theme.inkDeep)
                Text("Sign in to start your own circle and keep your streak on any phone.")
                    .font(Theme.sans(13, .semibold))
                    .foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Button { showSignIn = true } label: {
                    Text("Sign in")
                        .font(Theme.sans(15, .heavy))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.green))
                }
                .buttonStyle(.pressable)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle()
        }
        NavigationLink(value: Page.profile) {
            HStack(spacing: 14) {
                avatarView
                    .frame(width: 52, height: 52)
                    .clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.profile.name.isEmpty ? "Your profile" : state.profile.name)
                        .font(Theme.sans(18, .heavy))
                        .foregroundStyle(Theme.inkDeep)
                    Text(auth.isSignedIn ? "Signed in" : "Not signed in")
                        .font(Theme.sans(13, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                }
                Spacer(minLength: 4)
                chevron
            }
            .padding(14)
            .cardStyle()
        }
        .buttonStyle(.pressable)
    }

    /// Everything you choose rather than flip: tap through, like iOS.
    private var navGroup: some View {
        VStack(spacing: 0) {
            navRow(.prayerTimes, icon: "🕰", tint: Color(hex: 0xFDEFC7),
                   title: "Prayer times", value: state.activeLocationName)
            Divider().padding(.leading, 58)
            navRow(.circleAndWidget, icon: "👥", tint: Color(hex: 0xDCE7FB),
                   title: "Circle & widget",
                   value: state.settings.circleMode == .real ? "Your circle" : "Demo circle")
            Divider().padding(.leading, 58)
            navRow(.help, icon: "💬", tint: Color(hex: 0xF1EAFB), title: "Help", value: "")
            if BuildEnv.showsDeveloperTools {
                Divider().padding(.leading, 58)
                navRow(.developer, icon: "🛠", tint: Theme.mist.opacity(0.5),
                       title: "Developer", value: "")
            }
        }
        .cardStyle()
    }

    private func navRow(_ page: Page, icon: String, tint: Color,
                        title: String, value: String) -> some View {
        NavigationLink(value: page) {
            HStack(spacing: 12) {
                Text(icon)
                    .font(.system(size: 17))
                    .frame(width: 32, height: 32)
                    .background(RoundedRectangle(cornerRadius: 8).fill(tint))
                Text(title)
                    .font(Theme.sans(16, .semibold))
                    .foregroundStyle(Theme.inkDeep)
                Spacer(minLength: 8)
                Text(value)
                    .font(Theme.sans(14, .semibold))
                    .foregroundStyle(Theme.inkMuted)
                    .lineLimit(1)
                chevron
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(Theme.inkMuted)
    }

    /// The pages behind the rows — the same cards as before, one page each.
    @ViewBuilder
    private func detail(_ page: Page) -> some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 16) {
                    switch page {
                    case .profile:
                        profileCard
                        accountCard
                    case .prayerTimes:
                        locationCard
                        calculationCard
                    case .circleAndWidget:
                        widgetCard
                    case .help:
                        aboutCard
                        NavigationLink {
                            ZStack {
                                Theme.bg.ignoresSafeArea()
                                ScrollView { ScoringExplainerContent().padding(16) }
                            }
                            .navigationTitle("How scoring works")
                        } label: {
                            HStack {
                                Text("How scoring works ⚡")
                                    .font(Theme.sans(16, .semibold))
                                    .foregroundStyle(Theme.inkDeep)
                                Spacer()
                                chevron
                            }
                            .padding(16)
                            .cardStyle()
                        }
                        .buttonStyle(.pressable)
                    case .developer:
                        developerCard
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 16)
            }
        }
        .navigationTitle(title(of: page))
        .navigationBarTitleDisplayMode(.large)
        .toolbar(.visible, for: .navigationBar)
    }

    private func title(of page: Page) -> String {
        switch page {
        case .profile: return "Profile"
        case .prayerTimes: return "Prayer times"
        case .circleAndWidget: return "Circle & widget"
        case .help: return "Help"
        case .developer: return "Developer"
        }
    }

    // MARK: - Profile (v3.6: photo + name, more customizable)

    @State private var pickingEmoji = false

    private var profileCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle("Profile", symbol: "person.fill", color: Theme.green)

            HStack(spacing: 14) {
                // Tap the circle → the emoji keyboard (2026-11-27). Your
                // emoji is your avatar everywhere; there is no photo.
                Button { pickingEmoji = true } label: { avatarView }
                    .buttonStyle(.pressable)
                    .background(
                        EmojiField(emoji: Binding(
                            get: { state.profile.avatarEmoji ?? "😄" },
                            set: { state.setAvatarEmoji($0) }),
                                   isEditing: $pickingEmoji)
                            .frame(width: 1, height: 1)
                            .opacity(0.01)
                    )
                    .accessibilityLabel("Change your emoji")

                VStack(alignment: .leading, spacing: 6) {
                    Text("Your name")
                        .font(Theme.sans(12, .bold))
                        .foregroundStyle(Theme.inkMuted)
                    TextField("Your name", text: $name)
                        .font(Theme.sans(17, .semibold))
                        .foregroundStyle(Theme.inkDeep)
                        .textInputAutocapitalization(.words)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Theme.bg)
                        )
                        .onSubmit { commitName() }
                        .onChange(of: name) { _, _ in commitName() }
                }
            }

            // v3.9: solo users have no circle to be seen by yet.
            Text(state.isSoloMode
                 ? (pickingEmoji ? "Pick any emoji from the keyboard." : "Tap the circle to pick your emoji. It's what your circle will see beside your name once you add friends.")
                 : (pickingEmoji ? "Pick any emoji from the keyboard." : "Tap the circle to pick your emoji. Your circle sees it beside your name."))
                .font(Theme.sans(11.5, .semibold))
                .foregroundStyle(Theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            // v3.8: onboarding answers are editable here (design session).
            VStack(alignment: .leading, spacing: 8) {
                Text("You are")
                    .font(Theme.sans(12, .bold))
                    .foregroundStyle(Theme.inkMuted)
                HStack(spacing: 8) {
                    // Same order as onboarding: the answers first, the
                    // opt-out last.
                    genderChip("brother", "Brother", "🧔🏽‍♂️")
                    genderChip("sister", "Sister", "🧕")
                    genderChip(nil, "Prefer not to say", "🌙")
                }
            }

            HStack {
                Text("Hardest prayer")
                    .font(Theme.sans(12, .bold))
                    .foregroundStyle(Theme.inkMuted)
                Spacer()
                Picker("Hardest prayer", selection: hardestBinding) {
                    Text("None").tag(Prayer?.none)
                    ForEach(Prayer.allCases) { p in
                        Text("\(p.emoji) \(p.displayName)").tag(Prayer?.some(p))
                    }
                }
                .pickerStyle(.menu)
                .tint(Theme.green)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .cardStyle()
    }

    /// Gender chip — updates `settings.memberKind` (tailors break copy, Jumma).
    private func genderChip(_ value: String?, _ label: String, _ emoji: String) -> some View {
        let selected = state.settings.memberKind == value
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            var s = state.settings
            s.memberKind = value
            state.settings = s
        } label: {
            VStack(spacing: 3) {
                Text(emoji).font(.system(size: 20))
                Text(label)
                    .font(Theme.sans(10.5, selected ? .bold : .semibold))
                    .foregroundStyle(selected ? Theme.inkDeep : Theme.inkMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(selected ? Theme.greenSoft : Theme.bg,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(selected ? Theme.green : .clear, lineWidth: 1.5)
            )
        }
        .buttonStyle(.pressable)
    }

    private var hardestBinding: Binding<Prayer?> {
        Binding(
            get: { state.settings.hardestPrayer },
            set: { newValue in
                var s = state.settings
                s.hardestPrayer = newValue
                state.settings = s
            }
        )
    }

    /// 72-pt avatar: the chosen photo, or a soft placeholder. A little pencil
    /// badge signals it's editable.
    private var avatarView: some View {
        ZStack(alignment: .bottomTrailing) {
            Text(state.profile.avatarEmoji ?? "😄")
                .font(.system(size: 40))
                .frame(width: 72, height: 72)
                .background(Circle().fill(Theme.greenSoft))
                .overlay(Circle().strokeBorder(pickingEmoji ? Theme.green : Theme.green.opacity(0.4),
                                               lineWidth: pickingEmoji ? 2.5 : 1.5))

            Image(systemName: "pencil.circle.fill")
                .font(.system(size: 22))
                .foregroundStyle(Theme.green)
                .background(Circle().fill(Theme.surface).padding(2))
        }
    }

    private func commitName() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != state.profile.name else { return }
        state.setName(trimmed)
    }

    // MARK: - Calculation

    private var calculationCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle("Calculation", symbol: "clock.fill", color: Theme.qadaBlue)

            // One line: the system menu picker drew its selection at body
            // size and wrapped "North America (ISNA)" onto two lines beside
            // the label, colliding with the caption below. A Menu with our own
            // single-line label keeps the row the height of every other row.
            HStack(spacing: 10) {
                Text("Method")
                    .font(Theme.sans(15, .semibold))
                    .foregroundStyle(Theme.inkDeep)
                Spacer(minLength: 8)
                Menu {
                    Picker("Method", selection: $state.settings.calcMethod) {
                        ForEach(CalcMethod.allCases, id: \.self) { method in
                            Text(method.displayName).tag(method)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(state.settings.calcMethod.displayName)
                            .font(Theme.sans(14, .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .foregroundStyle(Theme.green)
                }
            }
            Text("Method only moves Fajr and Isha — Dhuhr, Asr and Maghrib are the same for every method.")
                .font(Theme.sans(11.5, .semibold))
                .foregroundStyle(Theme.inkMuted)

            VStack(alignment: .leading, spacing: 8) {
                Text("Asr madhab")
                    .font(Theme.sans(15, .semibold))
                    .foregroundStyle(Theme.inkDeep)
                SegmentedChoice(options: [.init(AsrMadhab.shafi, "Shafi (standard)"),
                                          .init(AsrMadhab.hanafi, "Hanafi (later)")],
                                selection: $state.settings.madhab)
                Text("Madhab only moves Asr — Hanafi puts it about an hour later. Today's times above update as you switch.")
                    .font(Theme.sans(11.5, .semibold))
                    .foregroundStyle(Theme.inkMuted)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .cardStyle()
    }

    // MARK: - Location

    private var locationCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Location", symbol: "location.fill", color: Theme.amber)

            Toggle(isOn: locationBinding) {
                Text("Use my location")
                    .font(Theme.sans(15, .semibold))
                    .foregroundStyle(Theme.inkDeep)
            }
            .tint(Theme.green)

            HStack(spacing: 6) {
                Image(systemName: state.isUsingDeviceLocation ? "location.fill" : "mappin.circle.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.inkMuted)
                Text(state.isUsingDeviceLocation
                     ? "Using device location — \(state.activeLocationName)"
                     : "Using fixed location — \(state.activeLocationName)")
                    .font(Theme.sans(13, .semibold))
                    .foregroundStyle(Theme.inkMuted)
            }

            // v3.6: the fixed location is finally editable (it was hard-coded).
            // v4.1: and it is now PICKED rather than typed. Accepting free text
            // and keeping the geocoder's first guess meant "Springfield" chose
            // one of dozens without saying which — and a wrong fix here is
            // wrong prayer times every day, with nothing on screen to notice.
            if !state.settings.useDeviceLocation {
                CitySearchField { state.chooseCity($0) }
            }

            // Always shown (2026-11-26): it is also where you ADD a place by
            // hand now, so hiding it until one existed hid the way in.
            do {
                Divider()
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Saved places")
                            .font(Theme.sans(15, .semibold))
                            .foregroundStyle(Theme.inkDeep)
                        // v4.1: names, not just tags — once you have two
                        // masjids "🕌 Masjid" twice says nothing.
                        Text(state.settings.savedPlaces.isEmpty
                             ? "Home, work, your masjid"
                             : state.settings.savedPlaces
                                .map { "\($0.tag.emoji) \($0.displayName)" }
                                .joined(separator: "  "))
                            .font(Theme.sans(12, .semibold))
                            .foregroundStyle(Theme.inkMuted)
                            .lineLimit(2)
                    }
                    Spacer()
                    Button(state.settings.savedPlaces.isEmpty ? "Add" : "Manage") {
                        showSavedPlaces = true
                    }
                    .font(Theme.sans(13, .bold))
                    .foregroundStyle(Theme.green)
                    .buttonStyle(.pressable)
                }
                Text("Added by hand, or remembered when you tag a prayer somewhere new. Used to suggest the tag when you post nearby.")
                    .font(Theme.sans(11.5, .semibold))
                    .foregroundStyle(Theme.inkMuted)
            }

            // 2026-11-28: the home AREA switch. The first Home post asks once
            // (HomeAreaPrompt); this is where you change your mind. Off also
            // takes the area back off posts already sent.
            Toggle(isOn: Binding(get: { state.settings.shareHomeArea == true },
                                 set: { state.setShareHomeArea($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Show my home area to my circle")
                        .font(Theme.sans(15, .semibold))
                        .foregroundStyle(Theme.inkDeep)
                    Text(state.settings.homeAreaName.map {
                        "Friends see \"Home · \($0)\" — your neighbourhood, never your address."
                    } ?? "Friends see your neighbourhood when you pray at home, never your address.")
                        .font(Theme.sans(12.5, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(Theme.green)

            Divider()

            Text("Today's times")
                .font(Theme.sans(14, .heavy))
                .foregroundStyle(Theme.inkMuted)
                .tracking(0.5)

            if let schedule = state.todaySchedule {
                VStack(spacing: 8) {
                    ForEach(schedule.windows, id: \.prayer) { window in
                        HStack {
                            Image(systemName: window.prayer.symbolName)
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(Theme.color(for: window.prayer))
                                .frame(width: 24)
                            Text(window.prayer.displayName)
                                .font(Theme.sans(15, .semibold))
                                .foregroundStyle(Theme.inkDeep)
                            Spacer()
                            Text(window.start, format: .dateTime.hour().minute())
                                .font(Theme.sans(15, .bold))
                                .foregroundStyle(Theme.inkDeep)
                        }
                    }
                }
            } else {
                Text("Couldn't compute prayer times for this location.")
                    .font(Theme.sans(13, .semibold))
                    .foregroundStyle(Theme.amber)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .cardStyle()
    }

    private var locationBinding: Binding<Bool> {
        Binding(
            get: { state.settings.useDeviceLocation },
            set: { newValue in
                state.settings.useDeviceLocation = newValue
                if newValue, state.location.authorizationStatus == .notDetermined {
                    state.location.requestPermission()
                }
            }
        )
    }

    // MARK: - Notifications

    private var notificationsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Reminders", symbol: "bell.fill", color: Theme.gold)

            // 2026-11-28: the Lock Screen countdown, and its one caveat.
            Toggle(isOn: subToggle(\.liveActivity)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Lock Screen countdown")
                        .font(Theme.sans(15, .semibold))
                        .foregroundStyle(Theme.inkDeep)
                    Text(liveActivityNote)
                        .font(Theme.sans(12.5, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(Theme.green)
            if state.settings.liveActivity && !ActivityAuthorizationInfo().areActivitiesEnabled {
                Button { openSystemSettings() } label: {
                    Label("Live Activities are off for SalahBuddy in iOS Settings — tap to fix",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(Theme.sans(13, .bold))
                        .foregroundStyle(Theme.amber)
                        .multilineTextAlignment(.leading)
                }
                .buttonStyle(.pressable)
            }
            Divider()

            if notificationStatus == .denied {
                Button {
                    openSystemSettings()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 13, weight: .bold))
                        Text("Notifications are disabled in system Settings — tap to fix")
                            .font(Theme.sans(13, .bold))
                            .multilineTextAlignment(.leading)
                    }
                    .foregroundStyle(Theme.amber)
                }
                .buttonStyle(.pressable)
            } else {
                // 2026-11-29: no master switch above these — it only ever
                // repeated them. Each row is on only while notifications are
                // allowed at all (`notifToggle`), and turning one on asks iOS.
                notifOption(title: "When a prayer comes in",
                            subtitle: NotificationManager.liveActivityReplacesStart(
                                settingOn: state.settings.liveActivity,
                                systemAllows: ActivityAuthorizationInfo().areActivitiesEnabled,
                                signedIn: CircleService.sessionUserID() != nil)
                                ? "Covered by the Lock Screen countdown"
                                : "The moment each window opens",
                            isOn: notifToggle(\.notifyPrayerStart))
                notifOption(title: "Last call",
                            subtitle: "15 minutes before a window closes",
                            isOn: notifToggle(\.notifyLastCall))
                // v3.9: nothing to ping about with an empty circle — hide the
                // row rather than offer a toggle that can never fire.
                if !state.isSoloMode {
                    notifOption(title: "Friend activity",
                                subtitle: "When someone in your circle posts first",
                                isOn: notifToggle(\.notifyFriendActivity))
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .cardStyle()
    }

    /// What the countdown does — and the caveat: while it can reach you, it
    /// takes the place of the "prayer comes in" notification, never both.
    private var liveActivityNote: String {
        guard state.settings.liveActivity else {
            return "Shows each prayer's time left on your Lock Screen. Off — you'll get the regular notification instead."
        }
        return CircleService.sessionUserID() != nil
            ? "Shows each prayer's time left on your Lock Screen, even with the app closed. It replaces the \"prayer comes in\" notification, so you won't get both."
            : "Shows each prayer's time left on your Lock Screen while you use the app. Sign in to have it appear with the app closed."
    }

    /// One notification sub-option, on its own surface.
    ///
    /// These used to be bare `Toggle`s stacked under a divider, and they did
    /// not read as controls. "Use my location" looks identical in code and
    /// reads fine only because it defaults ON, so its track is green;
    /// "Friend activity" defaults OFF, and an off Toggle is a pale grey track
    /// on a white card — indistinguishable from a disabled one, sitting below
    /// a divider where it scans as secondary text rather than something you
    /// can act on. SwiftUI gives no hook to tint the OFF track, so the row
    /// itself carries the affordance: a filled, bordered surface, the same
    /// treatment the good-deed rows use, which reads as interactive in either
    /// state.
    private func notifOption(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(Theme.sans(14, .semibold))
                    .foregroundStyle(Theme.inkDeep)
                Text(subtitle)
                    .font(Theme.sans(11.5, .semibold))
                    .foregroundStyle(Theme.inkMuted)
            }
        }
        .tint(Theme.green)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(isOn.wrappedValue ? Theme.greenSoft.opacity(0.45) : Theme.bg,
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(isOn.wrappedValue ? Theme.green.opacity(0.35)
                                                : Theme.mist.opacity(0.45),
                              lineWidth: 1)
        )
    }

    /// Binding into one of the notification sub-flags (didSet reschedules).
    /// One reminder kind, with the old master switch folded in (2026-11-29):
    /// shown on only while notifications are enabled; turning one on enables
    /// them (asking iOS the first time); turning the LAST one off disables them.
    private func notifToggle(_ keyPath: WritableKeyPath<AppSettings, Bool>) -> Binding<Bool> {
        Binding(
            get: { state.settings.notificationsEnabled && state.settings[keyPath: keyPath] },
            set: { newValue in
                var s = state.settings
                s[keyPath: keyPath] = newValue
                state.settings = s
                if newValue {
                    if !state.settings.notificationsEnabled { enableNotifications() }
                    else { NotificationManager.shared.reschedule() }
                } else if !s.notifyPrayerStart && !s.notifyLastCall && !s.notifyFriendActivity {
                    state.settings.notificationsEnabled = false
                    NotificationManager.shared.cancelAll()
                } else {
                    NotificationManager.shared.reschedule()
                }
            }
        )
    }

    private func subToggle(_ keyPath: WritableKeyPath<AppSettings, Bool>) -> Binding<Bool> {
        Binding(
            get: { state.settings[keyPath: keyPath] },
            set: { newValue in
                var s = state.settings
                s[keyPath: keyPath] = newValue
                state.settings = s
            }
        )
    }

    // MARK: - The home screen (v5 §7/§9-02)

    /// What the widget may show of a friend's photo.
    ///
    /// §9-02 settled the default — photos ON — and settled that the choice
    /// ships in the same phase the photos do, which is why this row is here
    /// rather than owed. It is a CONSENT question, not a preference: a friend's
    /// face inside the app is seen by the person who opened the app, and the
    /// same face on a home screen is seen by whoever is standing next to them,
    /// without anybody unlocking anything.
    ///
    /// The copy under it names the surface rather than the setting, because
    /// "Blurred" means nothing until you know the tile is what is being talked
    /// about — and somebody who has never added a widget should be able to read
    /// this row and close it again.
    private var widgetCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Home screen", symbol: "square.grid.2x2.fill", color: Theme.green)

            Text("What your widget shows of your circle's photos.")
                .font(Theme.sans(13, .semibold))
                .foregroundStyle(Theme.inkMuted)

            SegmentedChoice(options: WidgetPhotoStyle.allCases.map { .init($0, $0.label) },
                            selection: widgetPhotoStyleBinding)

            Text(widgetPhotoStyleDetail)
                .font(Theme.sans(12, .semibold))
                .foregroundStyle(Theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .cardStyle()
    }

    private var widgetPhotoStyleDetail: String {
        switch state.settings.widgetPhotoStyle {
        case .photos:
            return "Their photo, on the tile. The counts and names show either way."
        case .blurred:
            return "The photo is there but softened — colour and shape, no faces."
        case .namesAndTier:
            return "No pictures at all: emoji, names and how early they prayed."
        }
    }

    /// Writing `settings` is enough: `didSet` persists it and republishes
    /// `widget.json`, and the builder refuses to write a photo's name at all
    /// under "Names only" — so the extension never learns the name of a picture
    /// it may not draw, rather than being trusted not to draw it.
    private var widgetPhotoStyleBinding: Binding<WidgetPhotoStyle> {
        Binding(
            get: { state.settings.widgetPhotoStyle },
            set: { newValue in
                var s = state.settings
                s.widgetPhotoStyle = newValue
                state.settings = s
            }
        )
    }

    private func enableNotifications() {
        Task {
            let status = await NotificationManager.shared.authorizationStatus()
            switch status {
            case .denied:
                showDeniedAlert = true
            case .notDetermined:
                let granted = await NotificationManager.shared.requestPermission()
                if granted {
                    state.settings.notificationsEnabled = true
                    NotificationManager.shared.reschedule()
                } else {
                    showDeniedAlert = true
                }
            default:
                state.settings.notificationsEnabled = true
                NotificationManager.shared.reschedule()
            }
            refreshNotificationStatus()
        }
    }

    private func refreshNotificationStatus() {
        Task {
            notificationStatus = await NotificationManager.shared.authorizationStatus()
            // Keep the toggle honest if permission was revoked behind our back.
            if notificationStatus == .denied, state.settings.notificationsEnabled {
                state.settings.notificationsEnabled = false
                NotificationManager.shared.cancelAll()
            }
        }
    }

    private func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    // MARK: - About

    private var aboutCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("About", symbol: "moon.stars.fill", color: Theme.lilac)

            aboutRow(label: "App", value: "SalahBuddy")
            aboutRow(label: "Version", value: appVersion)
                .contentShape(Rectangle())
                .onTapGesture { tappedVersion() }
            aboutRow(label: "Daily XP goal", value: "\(state.settings.dailyGoal) XP")
            aboutRow(label: "Praying since", value: state.profile.joinedAt
                .formatted(.dateTime.month(.abbreviated).day().year()))

            Divider()

            // v4: no account is required to track on your own, which means the
            // journey lives on this phone and nowhere else. That is worth
            // stating plainly rather than leaving people to discover it the
            // hard way — an invisible risk becomes an informed one, and it is
            // also the honest version of "we don't make you sign up".
            Text("Your prayers, streak and photos are stored on this phone — no account needed. They're included in your iCloud device backup, so a restore brings them with it.")
                .font(Theme.sans(12, .semibold))
                .foregroundStyle(Theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            // v3.7: the guided first-run tour, replayable any time.
            Button {
                state.startTutorial()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.counterclockwise.circle.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Theme.green)
                    Text("Replay the tour")
                        .font(Theme.sans(15, .semibold))
                        .foregroundStyle(Theme.inkDeep)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.inkMuted)
                }
            }
            .buttonStyle(.pressable)

        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .cardStyle()
    }

    private var buildNumber: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
    }

    /// Seven taps on the version number unlock the Developer tools on this
    /// phone (TestFlight); seven more lock them again.
    private func tappedVersion() {
        guard BuildEnv.isTestFlight || BuildEnv.isBeta else { return }
        versionTaps += 1
        guard versionTaps >= 7 else { return }
        versionTaps = 0
        developerUnlocked.toggle()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    // MARK: - Beta (TestFlight testers, 2026-11-27)

    static let feedbackEmail = "haashim.ameer@gmail.com"

    private var feedbackURL: URL? {
        let subject = "SalahBuddy beta feedback (\(appVersion) build \(buildNumber))"
        let device = "\(UIDevice.current.model), iOS \(UIDevice.current.systemVersion)"
        let body = "What happened:\n\n\nWhat you expected:\n\n\n—\nBuild \(appVersion) (\(buildNumber)) · \(device)"
        var c = URLComponents()
        c.scheme = "mailto"
        c.path = Self.feedbackEmail
        c.queryItems = [URLQueryItem(name: "subject", value: subject),
                        URLQueryItem(name: "body", value: body)]
        return c.url
    }

    private var betaCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                sectionTitle("Beta", symbol: "testtube.2", color: Theme.qadaBlue)
                Spacer()
                Text("\(appVersion) (\(buildNumber))")
                    .font(Theme.sans(13, .bold))
                    .foregroundStyle(Theme.inkMuted)
            }
            if let notes = remoteConfig.betaNotes() {
                VStack(alignment: .leading, spacing: 3) {
                    Text("What's new")
                        .font(Theme.sans(13, .heavy))
                        .foregroundStyle(Theme.inkDeep)
                    Text(notes)
                        .font(Theme.sans(14, .medium))
                        .foregroundStyle(Theme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let feedbackURL {
                Link(destination: feedbackURL) {
                    Label("Send feedback", systemImage: "envelope.fill")
                        .font(Theme.sans(16, .bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(Capsule().fill(Theme.green))
                }
            }
            Text("Found a bug on a screen? Take a screenshot, tap Share Beta Feedback, and it reaches us with your device details.")
                .font(Theme.sans(12.5, .semibold))
                .foregroundStyle(Theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        return version
    }

    private func aboutRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(Theme.sans(15, .semibold))
                .foregroundStyle(Theme.inkMuted)
            Spacer()
            Text(value)
                .font(Theme.sans(15, .bold))
                .foregroundStyle(Theme.inkDeep)
        }
    }

    // MARK: - Account (v4 §1)

    /// Sign out, and delete the account.
    ///
    /// v4 DECISION: this lives at the TOP LEVEL of Settings, not in the
    /// developer card where sign-out started. Account deletion is an App Store
    /// requirement the moment accounts exist, and `BuildEnv.showsDeveloperTools`
    /// is false in a public release — so the one build that must offer it is
    /// exactly the build that would have hidden it. Sign-out moved with it,
    /// because a screen that offers to delete an account but not to leave it is
    /// a strange screen.
    ///
    /// Absent entirely when nobody is signed in: a solo install never grew an
    /// account, and v3.9's Settings had no such card.
    private var backupSubtitle: String {
        guard state.settings.journeyBackup else {
            return "Off: everything stays on this phone only."
        }
        switch photoBackup.status {
        case .noAccount, .unavailable:
            return "Prayers, progress and settings are backed up to your account. Photos stay on this phone: sign in to iCloud to back them up too."
        default:
            return "Prayers, progress and settings to your account; your photos to your iCloud."
        }
    }

    @ViewBuilder
    private var accountCard: some View {
        if auth.isSignedIn {
            VStack(alignment: .leading, spacing: 12) {
                sectionTitle("Account", symbol: "person.crop.circle.fill", color: Theme.qadaBlue)

                Text(signedInLine)
                    .font(Theme.sans(15, .semibold))
                    .foregroundStyle(Theme.inkDeep)
                // 2026-11-27: the journey backup's switch. Off deletes the
                // server copy and the iCloud photos; on uploads it all again.
                Toggle(isOn: subToggle(\.journeyBackup)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Back up my journey")
                            .font(Theme.sans(15, .semibold))
                            .foregroundStyle(Theme.inkDeep)
                        Text(backupSubtitle)
                            .font(Theme.sans(12.5, .semibold))
                            .foregroundStyle(Theme.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(Theme.green)
                .task { await photoBackup.refreshStatus() }

                Divider()

                Button {
                    Task { await signOut() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "rectangle.portrait.and.arrow.right")
                        Text(auth.isWorking ? "Signing out…" : "Sign out")
                    }
                    .font(Theme.sans(15, .bold))
                    .foregroundStyle(Theme.green)
                }
                .buttonStyle(.pressable)
                .disabled(auth.isWorking || isDeletingAccount)

                Text("Signing out keeps your circle — sign back in on any phone and it's there.")
                    .font(Theme.sans(12, .semibold))
                    .foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)

                Divider()

                Button {
                    showDeleteAccountConfirm = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "person.crop.circle.badge.xmark")
                        Text(isDeletingAccount ? "Deleting…" : "Delete account")
                    }
                    .font(Theme.sans(15, .bold))
                    .foregroundStyle(Theme.amber)
                }
                .buttonStyle(.pressable)
                .disabled(isDeletingAccount)

                Text("Removes your profile, your circle membership and everything you've shared with your circle. What's on this phone stays.")
                    .font(Theme.sans(12, .semibold))
                    .foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle()
            // Attached HERE rather than to the screen: the root already carries
            // two presentation modifiers, and stacking four on one view is how
            // one of them quietly stops presenting. Both belong to this card
            // anyway — neither can be triggered while it is off screen.
            .confirmationDialog("Delete your account?",
                                isPresented: $showDeleteAccountConfirm,
                                titleVisibility: .visible) {
                Button("Delete my account", role: .destructive) {
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                    Task { await deleteAccount() }
                }
                Button("Keep my account", role: .cancel) {}
            } message: {
                Text(SettingsView.deleteAccountMessage)
            }
            .alert("We couldn't finish that", isPresented: $deleteAccountFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                // Says what is CERTAIN. The RPC is one transaction, so a
                // failure means nothing was deleted server-side either — but
                // the phone is the half the person is holding, so that is the
                // half we promise.
                Text("Your account is still here, and nothing on this phone has changed. Try again when you have a better connection.")
            }
        }
    }

    /// The confirm sheet's body. Destructive, and warm about the half that
    /// isn't: it names what leaves the server AND what stays here, because
    /// "delete account" in an app full of your own history reads like "delete
    /// my history" unless it says otherwise.
    private static let deleteAccountMessage: String =
        "This permanently removes your profile, your circle membership, and every prayer "
        + "post and photo you've shared with your circle. Your friends will see those "
        + "posts disappear, and this can't be undone.\n\n"
        + "Everything on this phone stays exactly as it is — your logs, your photos, your "
        + "streak, XP and badges. SalahBuddy goes back to solo mode and carries on."

    /// Delete server-side, then sign out — `CircleService.deleteAccount()` does
    /// both in that order, and cannot reach a log, a photo or an XP point.
    @MainActor
    private func deleteAccount() async {
        isDeletingAccount = true
        do {
            try await circleService.deleteAccount()
        } catch {
            deleteAccountFailed = true
        }
        isDeletingAccount = false
    }

    // MARK: - Developer (DEBUG + TestFlight)

    private var developerCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle("Developer", symbol: "wrench.and.screwdriver.fill", color: Theme.inkMuted)

            Text("Test-build tools — these won't appear in the public App Store release.")
                .font(Theme.sans(11.5, .semibold))
                .foregroundStyle(Theme.inkMuted)

            VStack(alignment: .leading, spacing: 8) {
                Text("Time travel")
                    .font(Theme.sans(14, .heavy))
                    .foregroundStyle(Theme.inkMuted)
                HStack(spacing: 8) {
                    timeTravelButton("+1h", seconds: 3600)
                    timeTravelButton("+6h", seconds: 6 * 3600)
                    timeTravelButton("+1d", seconds: 24 * 3600)
                    Button {
                        AppClock.offset = 0
                        state.refresh()
                        NotificationManager.shared.reschedule()
                    } label: {
                        Text("Reset")
                            .font(Theme.sans(14, .bold))
                            .foregroundStyle(Theme.amber)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Capsule().fill(Theme.amber.opacity(0.12)))
                    }
                    .buttonStyle(.pressable)
                }
                .disabled(!timeTravelEnabled)
                .opacity(timeTravelEnabled ? 1 : 0.4)

                Text(timeTravelEnabled ? offsetDescription : timeTravelPausedNote)
                    .font(Theme.sans(12, .semibold))
                    .foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            circleDeveloperSection

            Divider()

            Button {
                let fill = state.fillDemoHistory()
                NotificationManager.shared.reschedule()
                // The work happens on another screen entirely, so without this
                // the button was indistinguishable from a dead one.
                demoFillReceipt = fill.summary
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                demoFillDismissTask?.cancel()
                demoFillDismissTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 6_000_000_000)
                    guard !Task.isCancelled else { return }
                    withAnimation(Theme.spring) { demoFillReceipt = nil }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "wand.and.stars")
                    Text("Fill 3-week demo history")
                }
                .font(Theme.sans(15, .bold))
                .foregroundStyle(Theme.qadaBlue)
            }
            .buttonStyle(.pressable)

            if let demoFillReceipt {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Theme.green)
                    Text(demoFillReceipt)
                        .font(Theme.sans(13, .semibold))
                        .foregroundStyle(Theme.inkDeep)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Theme.green.opacity(0.12))
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            Button {
                showResetConfirm = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "trash.fill")
                    Text("Reset all data")
                }
                .font(Theme.sans(15, .bold))
                .foregroundStyle(Theme.amber)
            }
            .buttonStyle(.pressable)
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .cardStyle()
    }

    private func timeTravelButton(_ label: String, seconds: TimeInterval) -> some View {
        Button {
            AppClock.offset += seconds
            state.refresh()
            NotificationManager.shared.reschedule()
        } label: {
            Text(label)
                .font(Theme.sans(14, .bold))
                .foregroundStyle(Theme.inkDeep)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Capsule().fill(Theme.bg))
                .overlay(Capsule().strokeBorder(Theme.inkMuted.opacity(0.3), lineWidth: 1))
        }
        .buttonStyle(.pressable)
    }

    /// v4: a real circle pins the clock to real time (SPEC-V4 §3) —
    /// `AppClock.offset` refuses to move anyway; reading the mode here keeps
    /// the row greyed out in step with SwiftUI's invalidation of `settings`.
    private var timeTravelEnabled: Bool { state.settings.circleMode == .demo }

    /// The guard is keyed on the MODE, not on having a circle, and deliberately
    /// so: flipping the row above into real-circle mode pins the clock straight
    /// away, which is what stops the circle you create NEXT from being stamped
    /// with a fictional `joined_at`. The note names whichever of the two is
    /// holding it, instead of claiming a circle that may not exist yet.
    private var timeTravelPausedNote: String {
        if inRealCircle {
            return "Paused while you're in a real circle — your friends see real timestamps."
        }
        return "Paused while real-circle mode is on — a travelled clock would stamp fictional times on the circle you join next."
    }

    private var offsetDescription: String {
        let offset = AppClock.offset
        guard offset != 0 else { return "Clock is real time" }
        let hours = Int(offset) / 3600
        let minutes = (Int(offset) % 3600) / 60
        return "Clock offset: +\(hours)h \(minutes)m → now \(AppClock.now.formatted(.dateTime.month().day().hour().minute()))"
    }

    // MARK: - Developer: circles (v4)

    /// SPEC-V4 §2: the simulator survives here as "Demo circle", and it is
    /// mutually exclusive with a real one — so the row is a switch between two
    /// worlds, disabled while the real one is occupied.
    private var circleDeveloperSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Circle")
                .font(Theme.sans(14, .heavy))
                .foregroundStyle(Theme.inkMuted)

            Toggle(isOn: demoCircleBinding) {
                Text("Demo circle")
                    .font(Theme.sans(15, .semibold))
                    .foregroundStyle(Theme.inkDeep)
            }
            .tint(Theme.green)
            .disabled(inRealCircle)

            Text(demoCircleNote)
                .font(Theme.sans(12, .semibold))
                .foregroundStyle(Theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            accountSection
        }
    }

    private var inRealCircle: Bool { circleService.snapshot.hasCircle }

    private var demoCircleBinding: Binding<Bool> {
        Binding(
            get: { state.settings.circleMode == .demo },
            set: { isOn in
                // Belt and braces: the row is already disabled here, and a
                // circle you are actually in must not be swapped out from
                // under the grid it is drawing.
                guard !circleService.snapshot.hasCircle else { return }
                state.settings.circleMode = isOn ? .demo : .real
            })
    }

    private var demoCircleNote: String {
        if inRealCircle {
            return "Off while you're in a real circle — the two can't run at once. Leave the circle and the simulated friends come back."
        }
        if state.settings.circleMode == .demo {
            return "Simulated friends fill the grid and the leaderboard. Nothing about them leaves this phone."
        }
        return "The simulated friends are put away — your circle is whoever is really in it."
    }

    // MARK: - Developer: account (v4)

    /// v4 §1: sign-out and account deletion moved to the top-level `accountCard`
    /// (which a public App Store build still shows — this card is hidden there).
    /// What is left here is the one line the developer card is actually for:
    /// whether this build is looking at a session at all.
    @ViewBuilder
    private var accountSection: some View {
        if auth.isSignedIn {
            Text("Signed in. Sign out and Delete account are in the Account card above.")
                .font(Theme.sans(12, .semibold))
                .foregroundStyle(Theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text("Not signed in. The Circle tab is where a real circle starts.")
                .font(Theme.sans(12, .semibold))
                .foregroundStyle(Theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var signedInLine: String {
        let name: String = state.profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return "Signed in" }
        return "Signed in as \(name)"
    }

    /// Signing out is not a reset: `signOutAndReset` drops the session and the
    /// circle mirror, and cannot reach a log, a streak or an XP total.
    @MainActor
    private func signOut() async {
        await circleService.signOutAndReset()
    }

    // MARK: - Shared bits

    private func sectionTitle(_ title: String, symbol: String, color: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(color)
            Text(title)
                .font(Theme.sans(18, .bold))
                .foregroundStyle(Theme.inkDeep)
            Spacer()
        }
    }
}

// MARK: - Breaks & travel (v3.6 — moved here from Today)

/// Two simple toggles in one card: "Can't pray right now" (starts/ends a
/// break) and "Traveling" (combine Dhuhr+Asr / Maghrib+Isha). Both are
/// occasional and change how prayers are visualized — same toggle shape, one
/// consistent home. Turning the break OFF asks WHEN you started praying again
/// (ResumeSheet), so a forgotten day still logs correctly.
struct BreakAndTravelCard: View {
    @EnvironmentObject private var state: AppState
    @Environment(ModalHost.self) private var modalHost

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: state.canStartBreak ? "moon.zzz.fill" : "airplane")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(state.canStartBreak ? Theme.lilac : Theme.qadaBlue)
                Text(state.canStartBreak ? "Breaks & travel" : "Travel")
                    .font(Theme.sans(18, .bold))
                    .foregroundStyle(Theme.inkDeep)
                Spacer()
            }

            if state.canStartBreak {
            Toggle(isOn: breakBinding) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(state.isOnBreak ? "On a break — streak safe" : "Can't pray right now")
                        .font(Theme.sans(15, .semibold))
                        .foregroundStyle(Theme.inkDeep)
                    // v3.9: the "resting" reassurance is about what the circle
                    // sees — solo, it's just about your own days.
                    Text(state.isOnBreak
                         ? (state.isSoloMode
                            ? "Your days just show a gentle \"resting\" — no misses. Turn off to resume."
                            : "Your circle just sees a gentle \"resting\". Turn off to resume.")
                         : "Pauses everything — your streak stays safe until you resume.")
                        .font(Theme.sans(11.5, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(Theme.lilac)

            Divider()
            }

            Toggle(isOn: travelBinding) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(state.isTraveling ? "Traveling — prayers combined" : "Traveling")
                        .font(Theme.sans(15, .semibold))
                        .foregroundStyle(Theme.inkDeep)
                    Text("Combine Dhuhr+Asr and Maghrib+Isha (jam').")
                        .font(Theme.sans(11.5, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                }
            }
            .tint(Theme.qadaBlue)
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .cardStyle()
    }

    /// On → start a break immediately (no reason picker). Off → open the
    /// ResumeSheet; `isOnBreak` stays true until they actually resume, so the
    /// toggle correctly snaps back on if they dismiss without resuming.
    private var breakBinding: Binding<Bool> {
        Binding(
            get: { state.isOnBreak },
            set: { newValue in
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                if newValue {
                    // Ask when it started (2026-11-26) — it may have been
                    // yesterday.
                    modalHost.present { BreakStartSheet() }
                } else {
                    modalHost.present { ResumeSheet() }
                }
            }
        )
    }

    private var travelBinding: Binding<Bool> {
        Binding(
            get: { state.isTraveling },
            set: { newValue in
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(Theme.spring) { state.setTraveling(newValue) }
            }
        )
    }
}
