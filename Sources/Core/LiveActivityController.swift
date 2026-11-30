import ActivityKit
import Foundation

/// v5 §6 (P4) — the app's one line of contact with ActivityKit.
///
/// Same split as `WidgetBridge`/`WidgetSnapshotBuilder`, and for the same
/// reason: `LiveActivityPlanner` decides and this performs. Every ActivityKit
/// call in the app is in this file, so what the app can ask a Lock Screen to do
/// is one file long — and the decision behind each call is a pure function a
/// test can drive without a device that can show an activity.
///
/// **Who starts an activity.** This side does. The server cannot: a
/// push-to-start payload must carry the activity's attributes, attributes carry
/// the window's `endsAt`, and prayer times are derived on-device from
/// coordinates the backend deliberately does not hold. Any client that could
/// tell the server when the window ends is a client that is running — and a
/// running client starts its own activity without a push. The full argument,
/// with the two rejected alternatives, is in `backend/README.md` under "Who
/// starts a Live Activity". What the SERVER does is the half it can do
/// honestly: move a running activity as the circle posts, with the app closed,
/// which is what §6 wanted push for.
///
/// **The push-to-start token is still registered.** It is the input that has to
/// exist before that decision could ever be revisited, and it is the half that
/// only a real device can prove works.
///
/// **The same gap closes the activity as opens it, and it is worth stating
/// plainly because §6's wording ("ending itself when the window closes") reads
/// like a promise this file cannot keep.** `end()` is reachable from `apply()`
/// and from `endAll()`, and `apply()` runs from `AppState.publishWidgetSnapshot`
/// — so the app has to be RUNNING. Nothing schedules an end: ActivityKit takes
/// no dismissal date at request time, and `ActivityContent(state:staleDate:)`
/// only tells iOS to dim the card. So Fajr closes at 06:40, the phone is not
/// touched, nobody in the circle posts afterwards, and the Lock Screen sits on
/// "Fajr · window closed" until iOS's own ~8h/12h limits retire it. Two things
/// soften it and both are the same two that soften the START gap: the app runs
/// on every §5 quiet reload push and on every foreground, and either one ends
/// the activity through `apply()`. The server's `end` push covers the case where
/// somebody else posts after the window closed. Written up at both ends in
/// `backend/README.md` under "Who starts a Live Activity".
@MainActor
final class LiveActivityController {

    /// One controller, for the reason `PushRegistrar` is one: the call sites
    /// are scattered (every publish, sign-out, reset) and none of them should
    /// have to be handed a dependency to move a Lock Screen.
    static let shared: LiveActivityController = LiveActivityController()

    private let registrar: PushRegistrar

    init(registrar: PushRegistrar = PushRegistrar.shared) {
        self.registrar = registrar
    }

    // MARK: State

    /// The activity this process believes is on screen. Recovered from
    /// ActivityKit on first use rather than assumed — the app is relaunched all
    /// the time and an activity outlives the process that started it.
    private var activity: Activity<PrayerWindowAttributes>?

    /// The per-activity token stream, and the app-wide push-to-start stream.
    /// Cancelled and replaced with the activity they belong to; a leaked one
    /// would keep re-registering a token for an activity that is gone.
    private var updateTokenTask: Task<Void, Never>?
    private var startTokenTask: Task<Void, Never>?
    private var newActivitiesTask: Task<Void, Never>?

    /// The last plan this controller acted on. Nothing renders it; it is here
    /// so a developer card can, and so a test can see the decision without
    /// ActivityKit having to be real.
    private(set) var lastPlan: LiveActivityPlanner.Plan = .none

    /// The effect currently in flight, if any — every plan chains onto it.
    ///
    /// `apply` is called from five places (`persist`, `persistProfile`,
    /// `applyCircleSnapshot`, `refresh`, `sendNudge`) and each effect is a
    /// `Task`, so without this two publishes landing in the same runloop turn
    /// BOTH read `activity == nil`, both plan `.start`, and the Lock Screen
    /// ends up with two identical countdowns for one window — the second of
    /// which owns the token the server pushes to, orphaning the first.
    /// Observed on device 2026-08-29. Serialising is the whole fix: the second
    /// plan is computed after the first has stored its activity.
    private var effect: Task<Void, Never>?

    /// Whether the person has Live Activities turned on for this app. iOS lets
    /// them off in Settings, and `Activity.request` throws when they are —
    /// asking first turns a thrown error on every publish into one check.
    var isAvailable: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    // MARK: - The launch hook

    /// Adopt whatever is already running and start listening for a
    /// push-to-start token. Called once, from `CircleStack.start`.
    ///
    /// Adoption is the half that matters on a cold launch: an activity survives
    /// the app being killed, so a controller that assumed `nil` would start a
    /// SECOND activity for the same window — two countdowns on one Lock Screen,
    /// and the first one orphaned with a token the server still pushes to.
    func adoptRunningActivity() {
        reconcile()
        observePushToStartToken()
        observeNewActivities()
    }

    /// 2026-11-29 — ONE card, always. Adopt the newest activity on the phone if
    /// this process holds none (one the server pushed while the app slept), and
    /// end every other one at once. Run before every plan, so whatever stacked
    /// up while the app was not running is gone the moment it next runs.
    private func reconcile() {
        let all = Activity<PrayerWindowAttributes>.activities
            .filter { $0.activityState == .active || $0.activityState == .stale }
        if let held = activity, !all.contains(where: { $0.id == held.id }) {
            // Swiped away or retired by iOS while we were not looking.
            forget(held)
        }
        if activity == nil, let newest = all.last {
            adopt(newest)
        }
        for stray in all where stray.id != activity?.id {
            Task { await stray.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// A push-to-start activity appearing while this process is alive. The
    /// server only pushes one when it knows of no running card, so the newcomer
    /// wins and anything older goes — never two on the Lock Screen.
    private func observeNewActivities() {
        guard newActivitiesTask == nil else { return }
        newActivitiesTask = Task { [weak self] in
            for await started in Activity<PrayerWindowAttributes>.activityUpdates {
                guard let self else { return }
                let previous: Task<Void, Never>? = self.effect
                self.effect = Task { [weak self] in
                    await previous?.value
                    guard let self, self.activity?.id != started.id else { return }
                    if self.activity != nil { await self.end(immediately: true) }
                    self.adopt(started)
                    self.reconcile()
                }
            }
        }
    }

    private func adopt(_ existing: Activity<PrayerWindowAttributes>) {
        activity = existing
        observeUpdateToken(of: existing)
    }

    /// The card went away without us ending it (swiped, or iOS's own limit):
    /// drop it and its address, so the server starts a fresh card next window
    /// instead of moving one nobody can see.
    private func forget(_ gone: Activity<PrayerWindowAttributes>) {
        guard activity?.id == gone.id else { return }
        activity = nil
        updateTokenTask?.cancel()
        updateTokenTask = nil
        if let token: String = lastRegisteredUpdateToken {
            lastRegisteredUpdateToken = nil
            Task { await registrar.forgetLiveActivityToken(token) }
        }
    }

    // MARK: - The one entry point

    /// Bring the Lock Screen in line with the file the home screen reads.
    ///
    /// Called from `AppState.publishWidgetSnapshot` — the same moment, from the
    /// same snapshot, so the two surfaces cannot disagree about a window.
    ///
    /// Fire-and-forget: nothing waits on a Lock Screen, and every path inside
    /// swallows its own failures. An activity that fails to start is a surface
    /// that is not there, which is exactly what the person had a second ago.
    func apply(snapshot: WidgetSnapshot?, now: Date) {
        // Remote off-switch: no snapshot plans an `.end` for anything running
        // and starts nothing new.
        let snapshot = RemoteConfig.shared.isEnabled(.liveActivities) ? snapshot : nil
        // The plan is computed INSIDE the chained task, not here: computing it
        // now would read an `activity` that a still-running effect is about to
        // set, which is exactly the race that put two Maghribs on one Lock
        // Screen.
        let previous: Task<Void, Never>? = effect
        effect = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            self.reconcile()
            let running: LiveActivityPlanner.Running? = self.activity.map {
                LiveActivityPlanner.Running(attributes: $0.attributes, state: $0.content.state)
            }
            let plan: LiveActivityPlanner.Plan =
                LiveActivityPlanner.plan(snapshot: snapshot, running: running, now: now)
            self.lastPlan = plan
            switch plan {
            case .none:
                return
            case .start(let attributes, let state):
                await self.start(attributes: attributes, state: state)
            case .update(let state):
                await self.update(to: state)
            case .end:
                await self.end()
            case .finish(let state):
                await self.finish(with: state)
            case .restart(let attributes, let state):
                // Immediately, not with the window-closed grace: the old
                // activity is being REPLACED, and the grace left it on the Lock
                // Screen for five minutes, still counting down, stacked over
                // the new one (seen 2026-11-26 when the schedule moved city).
                await self.end(immediately: true)
                await self.start(attributes: attributes, state: state)
            }
        }
    }

    /// Everything down, and the tokens with it. Sign-out, "leave the circle",
    /// and `resetAllData` — the three moments the surface would otherwise keep
    /// showing a circle that is no longer yours.
    func endAll() async {
        await end()
        // Belt and braces: `activity` is only ever ONE, but an activity
        // orphaned by a crash mid-restart would not be in it.
        for stray in Activity<PrayerWindowAttributes>.activities {
            await stray.end(nil, dismissalPolicy: .immediate)
        }
        startTokenTask?.cancel()
        startTokenTask = nil
    }

    // MARK: - Effects

    private func start(attributes: PrayerWindowAttributes,
                       state: PrayerWindowAttributes.ContentState) async {
        guard isAvailable, activity == nil else { return }
        let content = ActivityContent(state: state, staleDate: Self.staleDate(attributes, state))
        do {
            // `.token` is what asks ActivityKit for a per-activity push token —
            // without it the server has no address for this activity and §6's
            // "fills in as the circle posts, with the app closed" is a sentence
            // about nothing.
            let started = try Activity.request(attributes: attributes,
                                               content: content,
                                               pushType: .token)
            activity = started
            observeUpdateToken(of: started)
            // Started here, so the server's every-minute job must not push a
            // second one for the same window.
            UpcomingWindows.markStarted(dayKey: attributes.dayKey, prayer: attributes.prayerRaw)
        } catch {
            // Throws for reasons that are all ordinary: the person turned Live
            // Activities off between the check above and here, the app is in a
            // state iOS will not start one from, or the system's per-app limit
            // is reached. None of them is worth surfacing.
            activity = nil
        }
    }

    private func update(to state: PrayerWindowAttributes.ContentState) async {
        guard let activity else { return }
        let before = activity.attributes.current(activity.content.state)
        let after = activity.attributes.current(state)
        await activity.update(
            ActivityContent(state: state, staleDate: Self.staleDate(after, state)))
        // Moved into the next window: the server's row has to follow, or a
        // friend's Maghrib post would look for a Maghrib card and find an Asr
        // one — and the every-minute job must not start a second card.
        if !LiveActivityPlanner.isSameWindow(before, after) {
            if let token = lastRegisteredUpdateToken {
                await registerUpdateToken(token, activityID: activity.id, window: after)
            }
            UpcomingWindows.markStarted(dayKey: after.dayKey, prayer: after.prayerRaw)
        }
    }

    /// The card names the current XP tier, so it goes stale when that drops —
    /// or at 15:00 / 5:00 left, when it changes colour (`ClosingStage`).
    private static func staleDate(_ a: PrayerWindowAttributes,
                                  _ s: PrayerWindowAttributes.ContentState) -> Date {
        LiveActivityPlanner.staleDate(after: Date(timeIntervalSince1970: s.updatedAt),
                                         opensAt: Date(timeIntervalSince1970: a.opensAt),
                                         endsAt: a.endsAtDate)
    }

    /// You posted: gone at once (2026-11-28) — the app is where the moment is
    /// celebrated; the Lock Screen has nothing left to ask.
    ///
    /// (Dismissal dates elsewhere are the SYSTEM's, so they use the real
    /// clock — never `AppClock`, whose developer offset would park a card.)
    private func finish(with state: PrayerWindowAttributes.ContentState) async {
        updateTokenTask?.cancel()
        updateTokenTask = nil
        guard let activity else { return }
        self.activity = nil
        await activity.end(ActivityContent(state: state, staleDate: nil),
                           dismissalPolicy: .immediate)
        if let token: String = lastRegisteredUpdateToken {
            lastRegisteredUpdateToken = nil
            await registrar.forgetLiveActivityToken(token)
        }
    }

    private func end(immediately: Bool = false) async {
        updateTokenTask?.cancel()
        updateTokenTask = nil
        guard let activity else { return }
        self.activity = nil
        // `.after` rather than `.immediate`: the window closing is the moment
        // somebody might glance down and want to see how the circle finished.
        // Five minutes, matching `LIVE_ACTIVITY_DISMISSAL_SECONDS` on the
        // server so a locally-ended and a push-ended activity behave the same.
        await activity.end(nil, dismissalPolicy: immediately
            ? .immediate
            : .after(Date().addingTimeInterval(LiveActivityController.dismissalDelay)))
        // The row is dead the moment the activity is. Not owed and not retried
        // — the sweep collects a missed one within twelve hours.
        if let token: String = lastRegisteredUpdateToken {
            lastRegisteredUpdateToken = nil
            await registrar.forgetLiveActivityToken(token)
        }
    }

    /// Matches `LIVE_ACTIVITY_DISMISSAL_SECONDS` in
    /// `backend/supabase/functions/notify/handlers.ts`.
    static let dismissalDelay: TimeInterval = 5 * 60

    // MARK: - Tokens

    private var lastRegisteredUpdateToken: String?

    /// The per-activity token. ActivityKit hands it over ASYNCHRONOUSLY, some
    /// time after `request` returns, and re-emits it whenever it rotates — so
    /// this is a stream and not a property, and the registrar de-duplicates by
    /// fingerprint rather than this file trying to.
    private func observeUpdateToken(of activity: Activity<PrayerWindowAttributes>) {
        updateTokenTask?.cancel()
        let activityID: String = activity.id
        updateTokenTask = Task { [weak self] in
            await withTaskGroup(of: Void.self) { group in
                group.addTask { @MainActor [weak self] in
                    for await tokenData in activity.pushTokenUpdates {
                        guard let self else { return }
                        let token: String = PushRegistrar.hexToken(from: tokenData)
                        self.lastRegisteredUpdateToken = token
                        // The window the card is about NOW, which after a move
                        // is not the one it was started for.
                        let window = (self.activity?.id == activityID ? self.activity : activity)
                            .map { $0.attributes.current($0.content.state) } ?? activity.attributes
                        await self.registerUpdateToken(token, activityID: activityID, window: window)
                    }
                }
                group.addTask { @MainActor [weak self] in
                    for await state in activity.activityStateUpdates {
                        guard let self else { return }
                        if state == .dismissed || state == .ended {
                            self.forget(activity)
                            return
                        }
                    }
                }
            }
        }
    }

    private func registerUpdateToken(_ token: String, activityID: String,
                                     window: PrayerWindowAttributes) async {
        await registrar.registerLiveActivityToken(
            LiveActivityRegistration(
                token: token,
                kind: .update,
                activityID: activityID,
                dayKey: window.dayKey,
                prayer: window.prayer,
                endsAt: window.endsAtDate,
                opensAt: window.opensAt > 0 ? Date(timeIntervalSince1970: window.opensAt) : nil,
                combinedWith: window.combinedWithRaw.flatMap(Prayer.init(rawValue:)),
                environment: APNsEnvironment.current,
                // Read here rather than cached, exactly as `writeDeviceRow`
                // does: this is a moment the phone may have moved, and the
                // server filters on it.
                utcOffset: AppClock.utcOffsetSeconds))
    }

    /// The app-wide push-to-start token (§6).
    ///
    /// Registered, and — today — never spent: see the type comment and
    /// `backend/README.md`. It is stored because it is the one input a
    /// server-side start would need that a client cannot supply later, and
    /// because the registration path is the half only a real device proves.
    private func observePushToStartToken() {
        guard startTokenTask == nil else { return }
        startTokenTask = Task { [weak self] in
            for await tokenData in Activity<PrayerWindowAttributes>.pushToStartTokenUpdates {
                guard let self else { return }
                await self.registrar.registerLiveActivityToken(
                    LiveActivityRegistration(
                        token: PushRegistrar.hexToken(from: tokenData),
                        kind: .start,
                        activityID: nil,
                        dayKey: nil,
                        prayer: nil,
                        endsAt: nil,
                        environment: APNsEnvironment.current,
                        utcOffset: AppClock.utcOffsetSeconds))
            }
        }
    }
}
