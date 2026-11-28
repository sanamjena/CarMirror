//
//  CarScreenStateTests.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  Unit tests for `CarScreenState.resolve`, the pure function that decides what the CarPlay
//  display shows: the mirrored iPhone screen, an IPTV stream, or a full-screen message.
//  The rules are checked in their priority order: no location permission blanks everything,
//  moving blanks all video, IPTV beats mirroring, and mirroring needs an active broadcast with
//  fresh frames (no older than 3 seconds). These rules are the app's driving-safety lock,
//  so each one is pinned down here.
//

// XCTest provides XCTestCase and the assertions.
import XCTest
// @testable exposes the app's internal CarScreenState, CarScreenInputs and CarScreenContent.
@testable import CarMirror

/// Checks every branch of the car-screen decision logic, so a driver always sees the right
/// thing (or a blank "Paused while driving" screen) for the current situation.
final class CarScreenStateTests: XCTestCase {
    /// Builds a `CarScreenInputs` value. The defaults describe the "happy" case (location
    /// allowed, parked, nothing playing, broadcast running, brand-new frame), so each test
    /// only has to name the one input it changes.
    private func inputs(authorized: Bool = true, moving: Bool = false, playback: PlaybackState = .idle,
                        broadcast: Bool = true, frameAge: TimeInterval = 0) -> CarScreenInputs {
        CarScreenInputs(locationAuthorized: authorized, isMoving: moving, playback: playback,
                        broadcastActive: broadcast, secondsSinceLastFrame: frameAge)
    }

    /// Returns the headline of a `.message` result, or nil for `.mirror` / `.iptv`.
    /// Lets tests compare just the title without repeating the symbol and detail text.
    private func title(_ content: CarScreenContent) -> String? {
        if case .message(_, let title, _) = content { return title }
        return nil
    }

    /// Parked, broadcasting and with a fresh frame: the car shows the mirrored iPhone screen.
    func testMirrorWhenParkedAndFramesFresh() {
        XCTAssertEqual(CarScreenState.resolve(inputs()), .mirror)
    }

    /// Without location permission the app cannot tell whether the car is moving, so it fails
    /// safe and shows "Location access needed", even if an IPTV channel is playing.
    func testNoLocationPermissionBlanksEverything() {
        let content = CarScreenState.resolve(inputs(authorized: false, playback: .playing(title: "News")))
        XCTAssertEqual(title(content), "Location access needed")
    }

    /// While the car is moving, both the mirror and IPTV video are replaced by "Paused while driving".
    func testMovingBlanksMirrorAndIPTV() {
        // Mirroring while moving.
        XCTAssertEqual(title(CarScreenState.resolve(inputs(moving: true))), "Paused while driving")
        // IPTV playing while moving.
        XCTAssertEqual(title(CarScreenState.resolve(inputs(moving: true, playback: .playing(title: "News")))),
                       "Paused while driving")
    }

    /// When video is blanked for driving but an IPTV stream is active, the detail line tells
    /// the driver the audio keeps playing and the picture comes back once parked.
    func testMovingWithIPTVSaysAudioContinues() {
        // Pull the detail text out of the message; any other result fails the test.
        guard case .message(_, _, let detail) = CarScreenState.resolve(inputs(moving: true, playback: .playing(title: "News")))
        else { return XCTFail("expected message") }
        XCTAssertEqual(detail, "Audio keeps playing. Video returns when you park.")
    }

    /// When parked, a playing IPTV stream is shown instead of the mirror, even though a
    /// broadcast is also running with fresh frames.
    func testIPTVTakesPriorityOverMirror() {
        XCTAssertEqual(CarScreenState.resolve(inputs(playback: .playing(title: "News"))), .iptv(title: "News"))
    }

    /// While a stream is still loading, or after it failed, the car shows a message naming the
    /// channel ("Loading News…" / "Couldn't play News") instead of a black screen.
    func testLoadingAndFailedIPTVShowMessages() {
        XCTAssertEqual(title(CarScreenState.resolve(inputs(playback: .loading(title: "News")))), "Loading News…")
        XCTAssertEqual(title(CarScreenState.resolve(inputs(playback: .failed(title: "News", message: "offline")))),
                       "Couldn't play News")
    }

    /// With no broadcast and nothing playing, the car shows "Nothing to show yet" (its detail
    /// line explains how to start sharing or pick a channel).
    func testNoBroadcastShowsHowToStart() {
        XCTAssertEqual(title(CarScreenState.resolve(inputs(broadcast: false))), "Nothing to show yet")
    }

    /// Checks the 3-second stale-frame limit at its edge: a frame exactly 3 s old still shows
    /// the mirror, but 3.1 s shows "Waiting for your iPhone screen…" (for example when the
    /// phone is locked and the extension stops sending frames).
    func testStaleFramesShowWaiting() {
        XCTAssertEqual(CarScreenState.resolve(inputs(frameAge: 3)), .mirror)
        XCTAssertEqual(title(CarScreenState.resolve(inputs(frameAge: 3.1))), "Waiting for your iPhone screen…")
    }
}
