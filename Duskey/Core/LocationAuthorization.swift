import CoreLocation
import Foundation

enum LocationAuthorization {
    static func isAuthorized(_ status: CLAuthorizationStatus) -> Bool {
        // Native macOS has one granted state. The old .authorized spelling is
        // an alias of .authorizedAlways; .authorizedWhenInUse is iOS-only.
        status == .authorizedAlways
    }

    // Core Location may deliver an old fix before the new one. Allow a few
    // seconds of acquisition/clock skew within the bounded refresh window.
    static func acceptsFix(at timestamp: Date, requestedAt: Date, now: Date = Date()) -> Bool {
        timestamp >= requestedAt.addingTimeInterval(-5)
            && (-20...5).contains(timestamp.timeIntervalSince(now))
    }
}
