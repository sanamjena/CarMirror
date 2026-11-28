import XCTest
@testable import CarMirror

final class SpeedGateTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000)

    func testStartsAsMovingSoTheScreenIsBlankUntilProvenParked() {
        XCTAssertTrue(SpeedGate().isMoving)
    }

    func testReportsParkedOnlyAfterSettleTime() {
        var gate = SpeedGate()
        gate.update(speed: 0, at: t0)
        gate.update(speed: 0, at: t0.addingTimeInterval(2.9))
        XCTAssertTrue(gate.isMoving)
        XCTAssertTrue(gate.update(speed: 0, at: t0.addingTimeInterval(3)))
        XCTAssertFalse(gate.isMoving)
    }

    func testMovingAgainAboveThresholdIsImmediate() {
        var gate = parkedGate()
        XCTAssertTrue(gate.update(speed: 2.3, at: t0.addingTimeInterval(10)))
        XCTAssertTrue(gate.isMoving)
    }

    func testCreepingDoesNotCountTowardParked() {
        var gate = SpeedGate()
        gate.update(speed: 0, at: t0)
        gate.update(speed: 1.0, at: t0.addingTimeInterval(1))   // creeping resets the timer
        gate.update(speed: 0, at: t0.addingTimeInterval(2))
        gate.update(speed: 0, at: t0.addingTimeInterval(4.5))   // only 2.5 s stopped
        XCTAssertTrue(gate.isMoving)
        gate.update(speed: 0, at: t0.addingTimeInterval(5))
        XCTAssertFalse(gate.isMoving)
    }

    func testCreepingWhileParkedStaysParked() {
        var gate = parkedGate()
        XCTAssertFalse(gate.update(speed: 1.5, at: t0.addingTimeInterval(10)))
        XCTAssertFalse(gate.isMoving)
    }

    func testInvalidNegativeSpeedIsIgnored() {
        var gate = parkedGate()
        XCTAssertFalse(gate.update(speed: -1, at: t0.addingTimeInterval(10)))
        XCTAssertFalse(gate.isMoving)
    }

    func testResetGoesBackToMoving() {
        var gate = parkedGate()
        gate.reset()
        XCTAssertTrue(gate.isMoving)
    }

    private func parkedGate() -> SpeedGate {
        var gate = SpeedGate()
        gate.update(speed: 0, at: t0)
        gate.update(speed: 0, at: t0.addingTimeInterval(3))
        XCTAssertFalse(gate.isMoving)
        return gate
    }
}
