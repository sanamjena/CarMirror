import XCTest
@testable import CarMirror

final class CarScreenStateTests: XCTestCase {
    private func inputs(authorized: Bool = true, moving: Bool = false, playback: PlaybackState = .idle,
                        broadcast: Bool = true, frameAge: TimeInterval = 0) -> CarScreenInputs {
        CarScreenInputs(locationAuthorized: authorized, isMoving: moving, playback: playback,
                        broadcastActive: broadcast, secondsSinceLastFrame: frameAge)
    }

    private func title(_ content: CarScreenContent) -> String? {
        if case .message(_, let title, _) = content { return title }
        return nil
    }

    func testMirrorWhenParkedAndFramesFresh() {
        XCTAssertEqual(CarScreenState.resolve(inputs()), .mirror)
    }

    func testNoLocationPermissionBlanksEverything() {
        let content = CarScreenState.resolve(inputs(authorized: false, playback: .playing(title: "News")))
        XCTAssertEqual(title(content), "Location access needed")
    }

    func testMovingBlanksMirrorAndIPTV() {
        XCTAssertEqual(title(CarScreenState.resolve(inputs(moving: true))), "Paused while driving")
        XCTAssertEqual(title(CarScreenState.resolve(inputs(moving: true, playback: .playing(title: "News")))),
                       "Paused while driving")
    }

    func testMovingWithIPTVSaysAudioContinues() {
        guard case .message(_, _, let detail) = CarScreenState.resolve(inputs(moving: true, playback: .playing(title: "News")))
        else { return XCTFail("expected message") }
        XCTAssertEqual(detail, "Audio keeps playing. Video returns when you park.")
    }

    func testIPTVTakesPriorityOverMirror() {
        XCTAssertEqual(CarScreenState.resolve(inputs(playback: .playing(title: "News"))), .iptv(title: "News"))
    }

    func testLoadingAndFailedIPTVShowMessages() {
        XCTAssertEqual(title(CarScreenState.resolve(inputs(playback: .loading(title: "News")))), "Loading News…")
        XCTAssertEqual(title(CarScreenState.resolve(inputs(playback: .failed(title: "News", message: "offline")))),
                       "Couldn't play News")
    }

    func testNoBroadcastShowsHowToStart() {
        XCTAssertEqual(title(CarScreenState.resolve(inputs(broadcast: false))), "Nothing to show yet")
    }

    func testStaleFramesShowWaiting() {
        XCTAssertEqual(CarScreenState.resolve(inputs(frameAge: 3)), .mirror)
        XCTAssertEqual(title(CarScreenState.resolve(inputs(frameAge: 3.1))), "Waiting for your iPhone screen…")
    }
}
