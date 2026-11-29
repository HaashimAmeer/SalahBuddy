import Foundation
import CoreLocation

/// Thin CoreLocation wrapper. If permission is denied/unavailable the app
/// falls back to the fixed coordinates in `AppSettings` — a schedule is
/// ALWAYS computable.
final class LocationProvider: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = LocationProvider()

    @Published private(set) var deviceCoordinate: CLLocationCoordinate2D?
    @Published private(set) var placeName: String?
    /// 2026-11-28: the NEIGHBOURHOOD here ("Capitol Hill", "Education Hill"),
    /// falling back to the city where Apple has no neighbourhood name. What an
    /// On-the-go post is labelled with; `placeName` stays the city, which is
    /// what "prayer times for Seattle" wants.
    @Published private(set) var neighborhoodName: String?
    @Published private(set) var authorizationStatus: CLAuthorizationStatus = .notDetermined

    /// True when we actually have a device fix to use.
    var hasDeviceFix: Bool { deviceCoordinate != nil }

    private let manager = CLLocationManager()
    private let geocoder = CLGeocoder()
    var onUpdate: (() -> Void)?

    // Request bookkeeping. Monotonic uptime, not a clock read: this is about
    // real seconds between CoreLocation calls, which time travel must not move.
    private var requestInFlight = false
    private var lastFixUptime: TimeInterval?
    private var consecutiveFailures = 0
    private var retryWork: DispatchWorkItem?

    /// Neighbourhood first, then city — Apple's own place names, the ones Maps
    /// shows.
    static func areaName(of mark: CLPlacemark?) -> String? {
        let n = mark?.subLocality?.trimmingCharacters(in: .whitespaces)
        if let n, !n.isEmpty { return n }
        return mark?.locality
    }

    /// The neighbourhood of an arbitrary point (a home square's centre).
    /// Its own geocoder, so it never cancels the one tracking the device.
    static func areaName(latitude: Double, longitude: Double) async -> String? {
        let marks = try? await CLGeocoder().reverseGeocodeLocation(
            CLLocation(latitude: latitude, longitude: longitude))
        return areaName(of: marks?.first)
    }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        authorizationStatus = manager.authorizationStatus
    }

    func requestPermission() {
        manager.requestWhenInUseAuthorization()
    }

    private var isAuthorized: Bool {
        authorizationStatus == .authorizedWhenInUse || authorizationStatus == .authorizedAlways
    }

    /// Ask CoreLocation for a fix — at most once per `minRefreshInterval`.
    ///
    /// `AppState.refresh()` calls this at its end, and a fix calls `onUpdate`,
    /// which is `refresh()`. Unthrottled, that was a loop: every fix asked for
    /// the next one, and the app sat at 100% CPU with the screen idle (measured
    /// on the Simulator, 2026-11-26). Prayer times move with the city, not the
    /// street, so a fix a few minutes old is as good as a new one.
    func refreshLocation(force: Bool = false) {
        guard isAuthorized, !requestInFlight else { return }
        if !force, let last = lastFixUptime,
           ProcessInfo.processInfo.systemUptime - last < Self.minRefreshInterval {
            return
        }
        requestInFlight = true
        manager.requestLocation()
    }

    static let minRefreshInterval: TimeInterval = 5 * 60

    /// Movement below this is the same place for prayer times (a minute of
    /// solar time is roughly 20 km of longitude), so it neither re-runs the
    /// day nor re-geocodes.
    static let significantMoveMeters: CLLocationDistance = 500

    /// Pure: does `new` differ enough from `old` to be worth acting on?
    static func isSignificantMove(from old: CLLocationCoordinate2D?,
                                  to new: CLLocationCoordinate2D,
                                  threshold: CLLocationDistance = significantMoveMeters) -> Bool {
        guard let old else { return true }
        let a = CLLocation(latitude: old.latitude, longitude: old.longitude)
        let b = CLLocation(latitude: new.latitude, longitude: new.longitude)
        return a.distance(from: b) >= threshold
    }

    /// Backoff for a failed fix: a cold GPS indoors routinely fails the first
    /// one-shot request, and before this the app simply stayed on the fallback
    /// city until the next launch.
    static func retryDelay(afterFailures failures: Int) -> TimeInterval? {
        let delays: [TimeInterval] = [5, 20, 60]
        return failures >= 1 && failures <= delays.count ? delays[failures - 1] : nil
    }

    // MARK: CLLocationManagerDelegate

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let wasAuthorized = isAuthorized
        authorizationStatus = manager.authorizationStatus
        if isAuthorized && !wasAuthorized {
            consecutiveFailures = 0
            refreshLocation(force: true)
        }
        onUpdate?()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        requestInFlight = false
        guard let loc = locations.last else { return }
        lastFixUptime = ProcessInfo.processInfo.systemUptime
        consecutiveFailures = 0
        retryWork?.cancel()

        let moved = Self.isSignificantMove(from: deviceCoordinate, to: loc.coordinate)
        guard moved || placeName == nil else { return }
        // The old city's name is wrong for the new fix until the geocoder says
        // otherwise.
        if moved && deviceCoordinate != nil { placeName = nil }
        deviceCoordinate = loc.coordinate
        onUpdate?()
        geocoder.reverseGeocodeLocation(loc) { [weak self] placemarks, _ in
            DispatchQueue.main.async {
                let mark = placemarks?.first
                if let name = mark?.locality ?? mark?.name {
                    self?.placeName = name
                    self?.neighborhoodName = Self.areaName(of: mark) ?? name
                    self?.onUpdate?()
                }
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        requestInFlight = false
        // Denied is not a failure to retry — authorization changes come back
        // through the delegate above.
        if (error as? CLError)?.code == .denied { return }
        consecutiveFailures += 1
        guard let delay = Self.retryDelay(afterFailures: consecutiveFailures) else { return }
        retryWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refreshLocation(force: true) }
        retryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // MARK: - Test seam (v4.1)

    #if DEBUG
    /// Stand in for a CoreLocation fix. TESTS ONLY — compiled out of Release.
    ///
    /// `deviceCoordinate` is `private(set)` on purpose: inside the app only the
    /// delegate callback above may write it, and that stays true. But
    /// `AppState.reanchorPlace` is *defined* by "where is the device right
    /// now" — a saved place moves to the fix or the call fails — and there is
    /// no way to unit-test either half without one. Deliberately not
    /// `onUpdate`-firing: a test wants to set the world, not restart a refresh.
    func simulateDeviceFix(_ coordinate: CLLocationCoordinate2D?) {
        deviceCoordinate = coordinate
    }
    #endif
}
