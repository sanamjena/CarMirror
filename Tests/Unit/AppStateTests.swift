//
//  AppStateTests.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  Unit tests for the app's shared state objects:
//  - PlaybackState / PlaybackCenter: the single shared AVPlayer that plays IPTV streams on
//    both the phone and the car screen, and the states (idle, loading, playing, failed) it reports.
//  - FrameChannel: the App Group "mailbox" that carries mirrored screen frames from the
//    ReplayKit broadcast extension to the main app.
//  - CredentialStore: the Keychain wrapper that keeps the Xtream login (and password) on the device.
//  - IPTVModel: the sign-in / sign-out logic behind the IPTV tab, run against the built-in
//    fake Xtream server (MockXtreamURLProtocol, login demo/demo) so no real network is used.
//  These guard the behaviour users see directly: the right title and status on the car screen,
//  frames from an old broadcast never reappearing, the password surviving a restart, and clear
//  error messages when sign-in fails.
//

// XCTest provides XCTestCase, assertions and expectations.
import XCTest
// Combine is needed to subscribe to PlaybackCenter's @Published `state` with `sink`.
import Combine
// @testable gives the tests access to the app's internal types (PlaybackCenter, IPTVModel, ...).
@testable import CarMirror

/// Tests for `PlaybackState` (the value describing what the shared player is doing) and for
/// `PlaybackCenter` (the shared player itself). The car screen and the phone's "now playing"
/// bar both read these, so wrong values would show the wrong title or keep a dead stream on screen.
final class PlaybackStateTests: XCTestCase {
    /// Checks the two computed properties of every `PlaybackState` case:
    /// - `title` is nil when idle and is the stream's name in every other state, so the UI can
    ///   always say which channel is loading, playing or failed.
    /// - `isActive` is true only for loading and playing (sound may be coming out). The car
    ///   screen uses it to tell the driver "Audio keeps playing" while video is blanked.
    func testTitlesAndActivity() {
        // `title` for each case.
        XCTAssertNil(PlaybackState.idle.title)
        XCTAssertEqual(PlaybackState.loading(title: "A").title, "A")
        XCTAssertEqual(PlaybackState.failed(title: "B", message: "x").title, "B")
        // `isActive`: true while loading or playing...
        XCTAssertTrue(PlaybackState.loading(title: "A").isActive)
        XCTAssertTrue(PlaybackState.playing(title: "A").isActive)
        // ...false once playback failed or nothing is playing.
        XCTAssertFalse(PlaybackState.failed(title: "A", message: "x").isActive)
        XCTAssertFalse(PlaybackState.idle.isActive)
    }

    /// Plays a stream that cannot be reached and checks that `PlaybackCenter` goes
    /// loading -> failed (instead of spinning forever), and that `stop()` returns it to idle
    /// and forgets the current stream ID. For a user this means a dead channel shows
    /// "Couldn't play ..." and pressing Stop really clears the player.
    func testUnreachableStreamEndsInFailedStateAndStopResets() {
        // Arrange: use the app's real shared player.
        let center = PlaybackCenter.shared
        // Expectation fulfilled the first time the published state becomes `.failed`.
        let failed = expectation(description: "failed")
        // Subscribe to state changes; keep the subscription alive until the end of the test.
        let subscription = center.$state.sink { if case .failed = $0 { failed.fulfill() } }

        // Act: 127.0.0.1 port 9 (the "discard" port) has nothing listening, so the stream can never load.
        center.play(url: URL(string: "http://127.0.0.1:9/none.m3u8")!, title: "Nowhere", streamID: "1")
        // Assert: play() switches to loading straight away and remembers which stream was picked.
        XCTAssertEqual(center.state, .loading(title: "Nowhere"))
        XCTAssertEqual(center.currentStreamID, "1")
        // AVPlayer reports the failure asynchronously; 20 s gives a slow CI simulator plenty of time.
        wait(for: [failed], timeout: 20)

        // Act: stop the player, as the Stop button does.
        center.stop()
        // Assert: back to idle with no current stream.
        XCTAssertEqual(center.state, .idle)
        XCTAssertNil(center.currentStreamID)
        // Clean up the Combine subscription.
        subscription.cancel()
    }
}

/// Tests for the two on-device storage helpers: `FrameChannel` (frames shared through the App
/// Group between the broadcast extension and the app) and `CredentialStore` (Keychain).
final class StorageTests: XCTestCase {
    /// Checks the frame hand-off used by screen mirroring: a published frame can be read back
    /// and is reported as fresh, starting a new broadcast deletes the previous session's frame,
    /// and `reset()` clears both the frame and the "broadcast active" flag. This stops the car
    /// screen from showing an old, frozen picture of the phone from an earlier session.
    func testFrameChannelPublishAndReset() {
        // Arrange: the shared channel and a tiny fake frame (FF D8 FF is the start of a JPEG file).
        let channel = FrameChannel.shared
        let data = Data([0xFF, 0xD8, 0xFF])
        // Act: publish it the way the broadcast extension does.
        channel.publish(frame: data)
        // Assert: the same bytes come back, and the frame is only a few seconds old.
        XCTAssertEqual(channel.latestFrame(), data)
        XCTAssertLessThan(channel.latestFrameAge ?? .infinity, 5)

        // Act: mark a broadcast as started.
        channel.setBroadcastActive(true)
        // Assert: the flag is set and the earlier frame has been deleted.
        XCTAssertTrue(channel.isBroadcastActive)
        XCTAssertNil(channel.latestFrame(), "starting a broadcast drops old frames")

        // Act: reset everything (the app also does this on launch with `-resetState`).
        channel.reset()
        // Assert: no broadcast and no frame left (age is nil when there is no frame file).
        XCTAssertFalse(channel.isBroadcastActive)
        XCTAssertNil(channel.latestFrameAge)
    }

    /// Saves an Xtream account to the Keychain, loads it back unchanged, then deletes it.
    /// The password contains "/", a non-ASCII "ä" and "#" to prove such characters survive.
    /// This is what lets a user stay signed in to IPTV after closing the app.
    func testCredentialStoreRoundTrip() throws {
        // Arrange: an account with an awkward password.
        let account = XtreamAccount(serverURL: URL(string: "http://example.com:8080")!, username: "u", password: "p/ä#1")
        // Act: save it.
        let status = CredentialStore.save(account)
        // CI builds the tests without a real signing identity, so the simulator may refuse
        // Keychain access with errSecMissingEntitlement. That is an environment limit, not a
        // bug in CredentialStore, so the test is skipped rather than failed.
        if status == errSecMissingEntitlement { throw XCTSkip("Keychain unavailable in this unsigned build") }
        // Assert: the save worked and the loaded account equals the saved one.
        XCTAssertEqual(status, errSecSuccess)
        XCTAssertEqual(CredentialStore.load(), account)
        // Act + Assert: after delete there is nothing to load.
        CredentialStore.delete()
        XCTAssertNil(CredentialStore.load())
    }
}

/// Tests for `IPTVModel`, the object behind the IPTV tab's sign-in form. It runs on the main
/// actor (like the UI does), and every request goes to the fake Xtream server instead of the internet.
@MainActor
final class IPTVModelTests: XCTestCase {
    /// The real default URLSession, saved in setUp so tearDown can put it back.
    private var previousSession: URLSession!

    /// Before each test: route all Xtream traffic to the fake server (MockXtreamURLProtocol)
    /// and remove any saved login so every test starts signed out.
    override func setUp() async throws {
        previousSession = XtreamClient.defaultSession
        XtreamClient.defaultSession = MockXtreamURLProtocol.makeSession()
        CredentialStore.delete()
    }

    /// After each test: restore the original session so other tests are not affected,
    /// and delete any login the test saved.
    override func tearDown() async throws {
        XtreamClient.defaultSession = previousSession
        CredentialStore.delete()
    }

    /// A blank server field (only spaces) must not sign in, and must show the friendly
    /// "That server URL doesn't look right." message instead of a technical error.
    func testInvalidServerShowsError() async {
        let model = IPTVModel()
        // Act: spaces are trimmed to an empty string, which is not a valid URL.
        await model.signIn(server: "   ", username: "demo", password: "demo")
        // Assert: still signed out, with the invalid-URL message.
        XCTAssertNil(model.account)
        XCTAssertEqual(model.errorMessage, "That server URL doesn't look right.")
    }

    /// A wrong password (the fake server only accepts demo/demo) must leave the user signed
    /// out, show "Wrong username or password." and turn the sign-in spinner off again.
    func testWrongPasswordShowsErrorAndKeepsSignedOut() async {
        let model = IPTVModel()
        // Act: any host works because the mock session answers every request.
        await model.signIn(server: "mock.test", username: "demo", password: "nope")
        // Assert: no account, a clear error, and `isSigningIn` back to false so the button works again.
        XCTAssertNil(model.account)
        XCTAssertEqual(model.errorMessage, "Wrong username or password.")
        XCTAssertFalse(model.isSigningIn)
    }

    /// A successful sign-in cleans up what the user typed: spaces around the username are
    /// removed and the server gets "http://" added and its trailing "/" dropped. Signing out
    /// then forgets the account and deletes it from the Keychain.
    func testSignInTrimsUsernameAndSignOutClears() async {
        let model = IPTVModel()
        // Act: sloppy input (no scheme, trailing slash, padded username) with the right password.
        await model.signIn(server: "mock.test:8080/", username: " demo ", password: "demo")
        // Assert: signed in with the cleaned-up username and server URL, and no error shown.
        XCTAssertEqual(model.account?.username, "demo")
        XCTAssertEqual(model.account?.serverURL.absoluteString, "http://mock.test:8080")
        XCTAssertNil(model.errorMessage)
        // Act: sign out.
        model.signOut()
        // Assert: the account is gone from memory and from the Keychain.
        XCTAssertNil(model.account)
        XCTAssertNil(CredentialStore.load())
    }
}
