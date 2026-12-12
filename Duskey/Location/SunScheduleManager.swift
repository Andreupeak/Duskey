import AppKit
import CoreLocation
import Combine

@MainActor
// CLLocationManager is created on the main actor and delivers callbacks on that
// run loop. Older SDKs do not express that isolation in the delegate protocol.
final class SunScheduleManager: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    static let shared = SunScheduleManager()

    private var locationManager: CLLocationManager?
    private var locationTimeoutTimer: Timer?
    private var waitingForAuthorization = false
    private var requestedAt: Date?
    private var displayedCoordinate: LocationCoordinate?
    private var countryCode: String?
    @Published private(set) var timeZoneID = TimeZone.current.identifier
    @Published private(set) var clockMismatch = false
    private var approximateTask: Task<Void, Never>?
    private var approximateRequestID: UUID?
    private var solarRefreshStart = Date.distantPast
    private(set) var nextSolarRefresh = Date.distantPast
    private var events: SolarEvents?

    private var isAuthorized = false
    @Published private(set) var lastError: String?
    @Published private(set) var isLocating = false
    @Published private(set) var isFetchingApproximateLocation = false
    @Published private(set) var sunrise: Date?
    @Published private(set) var sunset: Date?
    @Published private(set) var solarCondition: SolarEvents.Condition?
    @Published private(set) var needsSettings = false
    @Published private(set) var sunriseLabel = "—"
    @Published private(set) var sunsetLabel = "—"

    func isNighttime(at date: Date) -> Bool? { events?.isNight(at: date) }
    func nextTransition(after date: Date) -> Date? { events?.nextTransition(after: date) }

    var activeWindowLabel: String {
        if isLocating { return "Finding Mac location…" }
        if isFetchingApproximateLocation { return "Looking up IP location…" }
        switch solarCondition {
        case .polarDay: return "Daylight all day"
        case .polarNight: return "Night all day"
        case .normal: return "\(sunsetLabel) – \(sunriseLabel)"
        case nil: return "Choose a location"
        }
    }

    var regionLabel: String? {
        guard let displayedCoordinate else { return nil }
        return countryCode.flatMap { Locale.current.localizedString(forRegionCode: $0) }
            ?? displayedCoordinate.displayCoordinates
    }

    var coordinateLabel: String? { displayedCoordinate?.displayCoordinates }

    var locationLabel: String {
        guard Preferences.shared.hasSavedLocation else { return "No saved location" }
        switch Preferences.shared.solarLocationSource {
        case .precise: return "Mac location"
        case .approximate: return "IP estimate (saved)"
        case .manual: return "Manual location"
        }
    }

    override private init() {
        super.init()
        refreshSolarTimes()
    }

    func refreshLocationOnceAtStartup() {
        let prefs = Preferences.shared
        guard prefs.hasCompletedOnboarding, prefs.solarLocationSource == .precise else { return }
        updateAuthorization(using: prepareLocationManager())
        let action = LocationStartupAction.resolve(source: prefs.solarLocationSource,
                                                    isAuthorized: isAuthorized)
        if action == .refreshAuthorizedMacLocation {
            beginMacLocationRequest()
        } else {
            cancelPendingRequests()
        }
    }

    func requestMacLocation() {
        cancelPendingRequests()
        lastError = nil
        guard !AppRuntime.isUITesting || AppRuntime.testsRealMacLocation else {
            saveLocation(latitude: 12.97, longitude: 77.59, source: .precise)
            return
        }
        beginMacLocationRequest()
    }

    private func beginMacLocationRequest() {
        let locationManager = prepareLocationManager()
        updateAuthorization(using: locationManager)
        // Read the delegate-backed authorization status. Synchronous
        // locationServicesEnabled() queries can block the UI's main thread.
        switch locationManager.authorizationStatus {
        case .authorizedAlways:
            isLocating = true
            // A refresh should actually request a fix. Ignore stale initial
            // updates and stop on the first recent one or the 15-second deadline.
            requestedAt = Date()
            beginLocationTimeout()
            locationManager.startUpdatingLocation()
        case .notDetermined:
            isLocating = true
            beginLocationTimeout(waitingForAuthorization: true)
            // A menu-bar app may be inactive when its button is pressed. Bring
            // it forward so macOS can present the authorization request.
            NSApp.activate()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isLocating, self.waitingForAuthorization else { return }
                self.locationManager?.requestWhenInUseAuthorization()
            }
        case .denied, .restricted:
            cancelPendingRequests()
            needsSettings = true
            lastError = "Location access is denied. Open System Settings or enter coordinates manually."
        @unknown default:
            cancelPendingRequests()
            lastError = "Mac location is unavailable. Enter coordinates manually."
        }
    }

    @discardableResult
    func useManualCoordinates(latitude: Double, longitude: Double) -> Bool {
        saveLocation(latitude: latitude, longitude: longitude, source: .manual)
    }

    @discardableResult
    private func saveLocation(latitude: Double, longitude: Double, source: SolarLocationSource) -> Bool {
        // Commit the source only with a usable result. A cancelled editor or
        // failed lookup must leave the previous schedule and its label intact.
        guard Preferences.shared.setCoordinates(latitude: latitude, longitude: longitude,
                                                source: source) else {
            lastError = "Latitude must be −90 to 90 and longitude −180 to 180."
            return false
        }
        cancelPendingRequests()
        lastError = nil
        refreshSolarTimes()
        AutoBacklightController.shared.evaluateAndApply()
        return true
    }

    func beginManualEntry() {
        cancelPendingRequests()
        lastError = nil
    }

    // Called only by the user's explicit IP lookup confirmation. Never a fallback.
    func requestApproximateLocationFromInternet() {
        cancelPendingRequests()
        isFetchingApproximateLocation = true
        lastError = nil
        if AppRuntime.isUITesting {
            saveLocation(latitude: 52.5, longitude: 13.4, source: .approximate)
            return
        }
        let requestID = UUID()
        approximateRequestID = requestID
        approximateTask = Task { [weak self] in
            do {
                let coordinate = try await LocationLookupClient.fetchCoordinates()
                guard let self, !Task.isCancelled, self.approximateRequestID == requestID else { return }
                self.approximateTask = nil
                self.saveLocation(latitude: coordinate.latitude, longitude: coordinate.longitude, source: .approximate)
            } catch {
                guard let self, !Task.isCancelled, self.approximateRequestID == requestID else { return }
                self.isFetchingApproximateLocation = false
                self.approximateRequestID = nil
                self.approximateTask = nil
                self.lastError = (error as? LocationLookupError)?.errorDescription
                    ?? "IP lookup failed. Check your connection or enter coordinates manually."
            }
        }
    }

    func clearSavedLocation() {
        cancelPendingRequests()
        Preferences.shared.clearLocation()
        lastError = nil
        refreshSolarTimes()
        AutoBacklightController.shared.evaluateAndApply()
    }

    func cancelPendingRequests() {
        approximateRequestID = nil
        approximateTask?.cancel()
        approximateTask = nil
        locationTimeoutTimer?.invalidate()
        locationTimeoutTimer = nil
        waitingForAuthorization = false
        requestedAt = nil
        locationManager?.stopUpdatingLocation()
        locationManager?.delegate = nil
        locationManager = nil
        if needsSettings { needsSettings = false }
        if isLocating { isLocating = false }
        if isFetchingApproximateLocation { isFetchingApproximateLocation = false }
    }

    func openLocationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_LocationServices") {
            NSWorkspace.shared.open(url)
        }
    }

    func refreshSolarTimes(at now: Date = Date()) {
        let prefs = Preferences.shared
        let coordinate = prefs.hasSavedLocation
            ? LocationCoordinate(latitude: prefs.latitude, longitude: prefs.longitude) : nil
        if displayedCoordinate != coordinate {
            displayedCoordinate = coordinate
            countryCode = coordinate?.countryCode
        }
        let zone = TimeZone.current
        if timeZoneID != zone.identifier { timeZoneID = zone.identifier }
        let mismatch = coordinate?.differsFromClock(in: zone, at: now) ?? false
        if clockMismatch != mismatch { clockMismatch = mismatch }
        events = prefs.hasSavedLocation
            ? SolarCalculator.calculateSunriseSunset(latitude: prefs.latitude, longitude: prefs.longitude, date: now) : nil
        if sunrise != events?.sunrise { sunrise = events?.sunrise }
        if sunset != events?.sunset { sunset = events?.sunset }
        if solarCondition != events?.condition { solarCondition = events?.condition }
        // Labels can change with locale or time-zone offsets even when the
        // absolute solar instants are unchanged. Format once per refresh.
        let riseLabel = formatTime(events?.sunrise)
        let setLabel = formatTime(events?.sunset)
        if sunriseLabel != riseLabel { sunriseLabel = riseLabel }
        if sunsetLabel != setLabel { sunsetLabel = setLabel }
        let calendar = Calendar.current
        solarRefreshStart = calendar.startOfDay(for: now)
        nextSolarRefresh = calendar.date(byAdding: .day, value: 1, to: solarRefreshStart)
            ?? now.addingTimeInterval(60)
        if let transition = calendar.timeZone.nextDaylightSavingTimeTransition(after: now) {
            nextSolarRefresh = min(nextSolarRefresh, transition)
        }
    }

    func refreshSolarTimesIfNeeded(at now: Date = Date(), force: Bool = false) {
        // Clock/time-zone notifications force a refresh. Between those and the
        // cached day/DST boundary, the hot path needs only two Date comparisons.
        if force || now < solarRefreshStart || now >= nextSolarRefresh { refreshSolarTimes(at: now) }
    }

    private func beginLocationTimeout(waitingForAuthorization: Bool = false) {
        locationTimeoutTimer?.invalidate()
        self.waitingForAuthorization = waitingForAuthorization
        let timer = Timer(timeInterval: waitingForAuthorization ? 60 : 15, target: self,
                          selector: #selector(locationRequestTimedOut), userInfo: nil, repeats: false)
        timer.tolerance = 0.5
        locationTimeoutTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc private func locationRequestTimedOut() {
        guard isLocating else { return }
        let wasWaitingForAuthorization = waitingForAuthorization
        cancelPendingRequests()
        lastError = wasWaitingForAuthorization
            ? "Location permission is still pending. Bring Duskey to the front and try Mac Location again, or enter coordinates manually."
            : "Your Mac did not return a location. Try again or enter coordinates manually."
    }

    private func formatTime(_ date: Date?) -> String {
        guard let date else { return "—" }
        return date.formatted(date: .omitted, time: .shortened)
    }

    private func prepareLocationManager() -> CLLocationManager {
        if let locationManager { return locationManager }
        // Manual/IP users do not need Core Location's manager and XPC lifecycle.
        let manager = CLLocationManager()
        locationManager = manager
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        return manager
    }

    private func updateAuthorization(using manager: CLLocationManager) {
        let authorized = LocationAuthorization.isAuthorized(manager.authorizationStatus)
        let denied = manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted
        if isAuthorized != authorized { isAuthorized = authorized }
        if needsSettings != denied { needsSettings = denied }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard manager === locationManager, isLocating else { return }
        updateAuthorization(using: manager)
        if isAuthorized && waitingForAuthorization {
            beginMacLocationRequest()
        } else if needsSettings {
            cancelPendingRequests()
            needsSettings = true
            lastError = "Location access is denied. Use System Settings or manual coordinates."
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard manager === locationManager, isLocating, let requestedAt,
              let location = locations.last, location.horizontalAccuracy >= 0,
              LocationAuthorization.acceptsFix(at: location.timestamp, requestedAt: requestedAt) else { return }
        saveLocation(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
                     source: .precise)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard manager === locationManager, isLocating else { return }
        if (error as? CLError)?.code == .locationUnknown { return }
        cancelPendingRequests()
        needsSettings = (error as? CLError)?.code == .denied
        lastError = "Mac location could not be determined. Try again or enter coordinates manually."
    }
}
