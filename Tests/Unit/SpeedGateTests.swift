//
//  SpeedGateTests.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  Unit tests for `SpeedGate`, which turns GPS speed readings into a "moving" or "parked"
//  decision. It starts as moving (fail safe), reports parked only after the speed has stayed
//  below 0.5 m/s for 3 seconds, switches back to moving at once above 2.2 m/s (~8 km/h), and
//  treats speeds in between ("creeping") as "keep the current state". Video on the car screen
//  depends on this, so these tests make sure it never shows video while the car is driving.
//

// XCTest provides XCTestCase and the assertions.
import XCTest
// @testable exposes the app's internal SpeedGate type.
@testable import CarMirror

/// Checks SpeedGate's start state, settle timer, thresholds and reset.
final class SpeedGateTests: XCTestCase {
    /// A fixed start time. Passing explicit dates to `update` keeps the tests fast and
    /// repeatable (no real waiting, no dependence on the clock).
    private let t0 = Date(timeIntervalSince1970: 1_000)

    /// A new gate says "moving", so the car screen stays blank until the app has proof the car is parked.
    func testStartsAsMovingSoTheScreenIsBlankUntilProvenParked() {
        XCTAssertTrue(SpeedGate().isMoving)
    }

    /// Being stopped for 2.9 s is not enough; at exactly 3 s the gate switches to parked and
    /// `update` returns true to say the state changed. Stops a brief halt at traffic lights
    /// from flashing video on the screen too early.
    func testReportsParkedOnlyAfterSettleTime() {
        var gate = SpeedGate()
        // Stopped since t0...
        gate.update(speed: 0, at: t0)
        // ...but only 2.9 s so far: still moving.
        gate.update(speed: 0, at: t0.addingTimeInterval(2.9))
        XCTAssertTrue(gate.isMoving)
        // At 3 s the settle time is reached: the state changes (returns true) to parked.
        XCTAssertTrue(gate.update(speed: 0, at: t0.addingTimeInterval(3)))
        XCTAssertFalse(gate.isMoving)
    }

    /// Once parked, a single reading above the 2.2 m/s threshold flips back to moving straight
    /// away (no delay), so video disappears as soon as the car drives off.
    func testMovingAgainAboveThresholdIsImmediate() {
        var gate = parkedGate()
        // 2.3 m/s is just above the threshold.
        XCTAssertTrue(gate.update(speed: 2.3, at: t0.addingTimeInterval(10)))
        XCTAssertTrue(gate.isMoving)
    }

    /// Creeping (between 0.5 and 2.2 m/s) restarts the "stopped" timer, so slow stop-and-go
    /// traffic doesn't add up to 3 s of being parked.
    func testCreepingDoesNotCountTowardParked() {
        var gate = SpeedGate()
        gate.update(speed: 0, at: t0)
        gate.update(speed: 1.0, at: t0.addingTimeInterval(1))   // creeping resets the timer
        // Stopped again from t0 + 2 s.
        gate.update(speed: 0, at: t0.addingTimeInterval(2))
        gate.update(speed: 0, at: t0.addingTimeInterval(4.5))   // only 2.5 s stopped
        XCTAssertTrue(gate.isMoving)
        // t0 + 5 s is 3 s after the new stop began, so now it counts as parked.
        gate.update(speed: 0, at: t0.addingTimeInterval(5))
        XCTAssertFalse(gate.isMoving)
    }

    /// When already parked, creeping (1.5 m/s, below the 2.2 m/s threshold, e.g. GPS drift or
    /// rolling in a car park) doesn't flip back to moving; `update` returns false (no change).
    func testCreepingWhileParkedStaysParked() {
        var gate = parkedGate()
        XCTAssertFalse(gate.update(speed: 1.5, at: t0.addingTimeInterval(10)))
        XCTAssertFalse(gate.isMoving)
    }

    /// Core Location reports a negative speed when it has no valid reading. Such readings are
    /// ignored entirely, so they neither change the state nor count as a stop.
    func testInvalidNegativeSpeedIsIgnored() {
        var gate = parkedGate()
        XCTAssertFalse(gate.update(speed: -1, at: t0.addingTimeInterval(10)))
        XCTAssertFalse(gate.isMoving)
    }

    /// `reset()` puts the gate back in its fail-safe start state (moving).
    func testResetGoesBackToMoving() {
        var gate = parkedGate()
        gate.reset()
        XCTAssertTrue(gate.isMoving)
    }

    /// Helper: returns a gate that is already parked (stopped from t0 to t0 + 3 s), and checks
    /// that it really is parked so the tests that use it start from a known state.
    private func parkedGate() -> SpeedGate {
        var gate = SpeedGate()
        gate.update(speed: 0, at: t0)
        gate.update(speed: 0, at: t0.addingTimeInterval(3))
        XCTAssertFalse(gate.isMoving)
        return gate
    }
}
