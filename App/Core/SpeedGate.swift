//
//  SpeedGate.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  Turns a stream of raw GPS speed readings into a stable "moving" / "parked" answer.
//  It uses two thresholds plus a settle timer (hysteresis) so GPS jitter at low speed
//  doesn't make the car screen flicker between video and the "Paused while driving" message.
//  `DrivingMonitor` owns one of these; it is a plain struct so it can be unit-tested.
//

// Foundation supplies `Date` and `TimeInterval`.
import Foundation

/// Decides "moving" vs "parked" from GPS speed readings, with hysteresis.
/// Starts as moving (fail safe) and only reports parked after `settleTime` of being stopped.
///
/// Speeds are in metres per second, the unit `CLLocation.speed` uses.
struct SpeedGate {
    /// Above this speed (m/s) the car is definitely moving. Defaults to the shared
    /// app setting `MirrorConfig.movingSpeed` (2.2 m/s, about 8 km/h).
    var movingThreshold: Double = MirrorConfig.movingSpeed
    /// Below this speed (m/s) the car counts as stopped. 0.5 m/s absorbs the small
    /// non-zero speeds GPS reports even when standing still.
    var stoppedThreshold: Double = 0.5
    /// How many seconds the car must stay below `stoppedThreshold` before we call it
    /// parked. Prevents video flashing back on at a brief stop in traffic.
    var settleTime: TimeInterval = 3

    /// The current verdict. Starts `true` so video stays hidden until we have proof
    /// the car is parked. Only this struct may change it (`private(set)`).
    private(set) var isMoving = true
    /// When the current run of "stopped" readings began, or `nil` if the latest
    /// reading wasn't a stopped one. Used to measure `settleTime`.
    private var stoppedSince: Date?

    /// Feeds one reading. Negative speeds (invalid GPS) are ignored. Returns true if `isMoving` changed.
    ///
    /// - Parameters:
    ///   - speed: GPS speed in m/s. Core Location reports a negative value when the
    ///     speed is unknown.
    ///   - date: the reading's timestamp, used to time the settle period.
    /// - Returns: `true` if this reading flipped `isMoving`; callers may ignore it.
    @discardableResult
    mutating func update(speed: Double, at date: Date) -> Bool {
        // A negative speed means "no valid speed" (e.g. a Wi-Fi or cell fix), so it
        // tells us nothing. Ignore it rather than treating it as stopped.
        guard speed >= 0 else { return false }
        // Remember the old verdict so we can report whether it changed.
        let wasMoving = isMoving
        if speed > movingThreshold {
            // Clearly driving: switch to moving immediately and cancel any stop timer.
            stoppedSince = nil
            isMoving = true
        } else if speed < stoppedThreshold {
            // Stopped: start the settle timer on the first stopped reading, or keep
            // the existing start time if we were already stopped.
            let since = stoppedSince ?? date
            stoppedSince = since
            // Only report parked once we've been stopped for the whole settle time.
            if date.timeIntervalSince(since) >= settleTime { isMoving = false }
        } else {
            // Creeping: keep the current state, but don't count it toward being stopped.
            // (Resetting the timer means rolling slowly in a queue never adds up to
            // "parked"; the car must be truly still for `settleTime` in a row.)
            stoppedSince = nil
        }
        return wasMoving != isMoving
    }

    /// Returns the gate to its fail-safe starting state (moving, no stop timer).
    /// Called when location permission is lost, so video can't show without fresh proof.
    mutating func reset() {
        isMoving = true
        stoppedSince = nil
    }
}
