//
//  DrivingMonitor.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  Wraps Core Location to watch the phone's GPS speed and publish whether the car is
//  moving. The CarPlay screen reads `isMoving` and `isAuthorized` to blank video while
//  driving. It fails safe: until permission is granted and a parked reading arrives,
//  the car is treated as moving.
//

// CoreLocation gives GPS fixes (including speed) and the permission status.
import CoreLocation
// Combine provides `ObservableObject` / `@Published` so SwiftUI and other observers
// are notified when the values change.
import Combine

/// Uses GPS speed to decide whether the car is moving. Fails safe: no permission = treated as moving.
///
/// Subclasses `NSObject` because `CLLocationManagerDelegate` is an Objective-C protocol.
/// Threading: the location manager is created on the main thread, so Core Location
/// calls the delegate methods on the main thread too, which is where `@Published`
/// values should be changed.
final class DrivingMonitor: NSObject, ObservableObject, CLLocationManagerDelegate {
    /// The single app-wide monitor; only one location manager should run.
    static let shared = DrivingMonitor()

    /// `true` while the car is (or might be) moving. Starts `true` so video stays
    /// hidden until GPS proves the car is parked.
    @Published private(set) var isMoving = true
    /// The latest location permission status, published so the UI can prompt the user.
    @Published private(set) var authorization: CLAuthorizationStatus

    /// `true` when the app may read location (either "While Using" or "Always").
    var isAuthorized: Bool { authorization == .authorizedWhenInUse || authorization == .authorizedAlways }
    /// `true` when the user said no, or a device policy (e.g. parental controls)
    /// blocks location. The UI uses this to point the user at Settings.
    var isDenied: Bool { authorization == .denied || authorization == .restricted }

    /// The Core Location object that delivers GPS fixes to this delegate.
    private let manager: CLLocationManager
    /// Hysteresis logic that turns raw speeds into a stable moving/parked verdict.
    private var gate = SpeedGate()
    /// Whether `start()` has been called, so updates are only (re)started when wanted
    /// and repeat calls to `start()` are harmless.
    private var isStarted = false

    /// Private so the only instance is `shared`. Configures the location manager.
    private override init() {
        // Build the manager first: `authorization` must be set before `super.init()`
        // because Swift requires every stored property to have a value by then.
        let manager = CLLocationManager()
        self.manager = manager
        authorization = manager.authorizationStatus
        super.init()
        // Now `self` exists, so it can become the delegate.
        manager.delegate = self
        // Best accuracy gives the most reliable speed values.
        manager.desiredAccuracy = kCLLocationAccuracyBest
        // Keep getting fixes while the app is in the background (the phone is often
        // locked or showing another app while CarPlay is in use). This also needs the
        // "location" background mode in Info.plist.
        manager.allowsBackgroundLocationUpdates = true
        // Don't let iOS pause updates when it thinks we're stationary; we need to know
        // the moment the car starts moving again.
        manager.pausesLocationUpdatesAutomatically = false
    }

    /// Shows the system "Allow location while using the app?" prompt. iOS only shows
    /// it once; after that the user must change it in Settings.
    func requestAuthorization() { manager.requestWhenInUseAuthorization() }

    /// Begins watching GPS speed. Safe to call more than once.
    /// Side effects: may show the permission prompt and turns on location updates.
    func start() {
        // Already running: nothing to do.
        guard !isStarted else { return }
        isStarted = true
        // First launch: the user hasn't been asked yet, so ask now.
        if authorization == .notDetermined { requestAuthorization() }
        // Start updates straight away; if permission isn't granted yet, Core Location
        // simply sends nothing until it is.
        manager.startUpdatingLocation()
    }

    /// Delegate callback: the user (or the system) changed location permission.
    /// Also called once right after the delegate is set.
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        // Publish the new status so the UI can react.
        authorization = manager.authorizationStatus
        if isAuthorized {
            // Permission granted: resume updates if monitoring was requested earlier.
            if isStarted { manager.startUpdatingLocation() }
        } else {
            // Permission lost or refused: forget any "parked" verdict and fail safe
            // to moving, so video is hidden.
            gate.reset()
            isMoving = true
        }
    }

    /// Delegate callback: new GPS fixes arrived (possibly several batched together).
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        // Feed every fix to the gate in order, using each fix's own timestamp so the
        // settle timer measures real elapsed time even for batched fixes.
        for location in locations { gate.update(speed: location.speed, at: location.timestamp) }
        // Only assign when the verdict changes, so observers aren't notified for nothing.
        if isMoving != gate.isMoving { isMoving = gate.isMoving }
    }

    /// Delegate callback: Core Location reported an error (e.g. no fix yet).
    /// Deliberately ignored: `isMoving` simply keeps its last value until the next
    /// valid fix arrives. Permission problems are handled by the authorization callback.
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
