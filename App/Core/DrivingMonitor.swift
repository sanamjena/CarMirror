import CoreLocation

/// Uses GPS speed to decide whether the car is moving. Fails safe: no permission = treated as moving.
final class DrivingMonitor: NSObject, CLLocationManagerDelegate {
    static let shared = DrivingMonitor()

    var onChange: (() -> Void)?
    private(set) var isMoving = true { didSet { if oldValue != isMoving { onChange?() } } }
    var isAuthorized: Bool {
        let s = manager.authorizationStatus
        return s == .authorizedWhenInUse || s == .authorizedAlways
    }

    private let manager = CLLocationManager()
    private var slowSince: Date?

    private override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.allowsBackgroundLocationUpdates = true
        manager.pausesLocationUpdatesAutomatically = false
    }

    func requestAuthorization() { manager.requestWhenInUseAuthorization() }

    func start() {
        if manager.authorizationStatus == .notDetermined { requestAuthorization() }
        manager.startUpdatingLocation()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if isAuthorized { manager.startUpdatingLocation() } else { isMoving = true }
        onChange?()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let speed = locations.last?.speed, speed >= 0 else { return } // negative = invalid
        if speed > MirrorConfig.movingSpeed {
            slowSince = nil
            isMoving = true
        } else if speed < 0.5 {
            // Require 3 s of being stopped before un-blanking.
            let since = slowSince ?? Date()
            slowSince = since
            if Date().timeIntervalSince(since) >= 3 { isMoving = false }
        }
    }
}
