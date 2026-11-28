import Foundation

/// Decides "moving" vs "parked" from GPS speed readings, with hysteresis.
/// Starts as moving (fail safe) and only reports parked after `settleTime` of being stopped.
struct SpeedGate {
    var movingThreshold: Double = MirrorConfig.movingSpeed
    var stoppedThreshold: Double = 0.5
    var settleTime: TimeInterval = 3

    private(set) var isMoving = true
    private var stoppedSince: Date?

    /// Feeds one reading. Negative speeds (invalid GPS) are ignored. Returns true if `isMoving` changed.
    @discardableResult
    mutating func update(speed: Double, at date: Date) -> Bool {
        guard speed >= 0 else { return false }
        let wasMoving = isMoving
        if speed > movingThreshold {
            stoppedSince = nil
            isMoving = true
        } else if speed < stoppedThreshold {
            let since = stoppedSince ?? date
            stoppedSince = since
            if date.timeIntervalSince(since) >= settleTime { isMoving = false }
        } else {
            // Creeping: keep the current state, but don't count it toward being stopped.
            stoppedSince = nil
        }
        return wasMoving != isMoving
    }

    mutating func reset() {
        isMoving = true
        stoppedSince = nil
    }
}
