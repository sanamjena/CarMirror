import CoreLocation
import Combine

/// Uses GPS speed to decide whether the car is moving. Fails safe: no permission = treated as moving.
final class DrivingMonitor: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = DrivingMonitor()

    @Published private(set) var isMoving = true
    @Published private(set) var authorization: CLAuthorizationStatus

    var isAuthorized: Bool { authorization == .authorizedWhenInUse || authorization == .authorizedAlways }
    var isDenied: Bool { authorization == .denied || authorization == .restricted }

    private let manager: CLLocationManager
    private var gate = SpeedGate()
    private var isStarted = false

    private override init() {
        let manager = CLLocationManager()
        self.manager = manager
        authorization = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.allowsBackgroundLocationUpdates = true
        manager.pausesLocationUpdatesAutomatically = false
    }

    func requestAuthorization() { manager.requestWhenInUseAuthorization() }

    func start() {
        guard !isStarted else { return }
        isStarted = true
        if authorization == .notDetermined { requestAuthorization() }
        manager.startUpdatingLocation()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorization = manager.authorizationStatus
        if isAuthorized {
            if isStarted { manager.startUpdatingLocation() }
        } else {
            gate.reset()
            isMoving = true
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        for location in locations { gate.update(speed: location.speed, at: location.timestamp) }
        if isMoving != gate.isMoving { isMoving = gate.isMoving }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
