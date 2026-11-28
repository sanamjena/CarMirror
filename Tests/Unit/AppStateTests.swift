import XCTest
import Combine
@testable import CarMirror

final class PlaybackStateTests: XCTestCase {
    func testTitlesAndActivity() {
        XCTAssertNil(PlaybackState.idle.title)
        XCTAssertEqual(PlaybackState.loading(title: "A").title, "A")
        XCTAssertEqual(PlaybackState.failed(title: "B", message: "x").title, "B")
        XCTAssertTrue(PlaybackState.loading(title: "A").isActive)
        XCTAssertTrue(PlaybackState.playing(title: "A").isActive)
        XCTAssertFalse(PlaybackState.failed(title: "A", message: "x").isActive)
        XCTAssertFalse(PlaybackState.idle.isActive)
    }

    func testUnreachableStreamEndsInFailedStateAndStopResets() {
        let center = PlaybackCenter.shared
        let failed = expectation(description: "failed")
        let subscription = center.$state.sink { if case .failed = $0 { failed.fulfill() } }

        center.play(url: URL(string: "http://127.0.0.1:9/none.m3u8")!, title: "Nowhere", streamID: "1")
        XCTAssertEqual(center.state, .loading(title: "Nowhere"))
        XCTAssertEqual(center.currentStreamID, "1")
        wait(for: [failed], timeout: 20)

        center.stop()
        XCTAssertEqual(center.state, .idle)
        XCTAssertNil(center.currentStreamID)
        subscription.cancel()
    }
}

final class StorageTests: XCTestCase {
    func testFrameChannelPublishAndReset() {
        let channel = FrameChannel.shared
        let data = Data([0xFF, 0xD8, 0xFF])
        channel.publish(frame: data)
        XCTAssertEqual(channel.latestFrame(), data)
        XCTAssertLessThan(channel.latestFrameAge ?? .infinity, 5)

        channel.setBroadcastActive(true)
        XCTAssertTrue(channel.isBroadcastActive)
        XCTAssertNil(channel.latestFrame(), "starting a broadcast drops old frames")

        channel.reset()
        XCTAssertFalse(channel.isBroadcastActive)
        XCTAssertNil(channel.latestFrameAge)
    }

    func testCredentialStoreRoundTrip() throws {
        let account = XtreamAccount(serverURL: URL(string: "http://example.com:8080")!, username: "u", password: "p/ä#1")
        let status = CredentialStore.save(account)
        if status == errSecMissingEntitlement { throw XCTSkip("Keychain unavailable in this unsigned build") }
        XCTAssertEqual(status, errSecSuccess)
        XCTAssertEqual(CredentialStore.load(), account)
        CredentialStore.delete()
        XCTAssertNil(CredentialStore.load())
    }
}

@MainActor
final class IPTVModelTests: XCTestCase {
    private var previousSession: URLSession!

    override func setUp() async throws {
        previousSession = XtreamClient.defaultSession
        XtreamClient.defaultSession = MockXtreamURLProtocol.makeSession()
        CredentialStore.delete()
    }

    override func tearDown() async throws {
        XtreamClient.defaultSession = previousSession
        CredentialStore.delete()
    }

    func testInvalidServerShowsError() async {
        let model = IPTVModel()
        await model.signIn(server: "   ", username: "demo", password: "demo")
        XCTAssertNil(model.account)
        XCTAssertEqual(model.errorMessage, "That server URL doesn't look right.")
    }

    func testWrongPasswordShowsErrorAndKeepsSignedOut() async {
        let model = IPTVModel()
        await model.signIn(server: "mock.test", username: "demo", password: "nope")
        XCTAssertNil(model.account)
        XCTAssertEqual(model.errorMessage, "Wrong username or password.")
        XCTAssertFalse(model.isSigningIn)
    }

    func testSignInTrimsUsernameAndSignOutClears() async {
        let model = IPTVModel()
        await model.signIn(server: "mock.test:8080/", username: " demo ", password: "demo")
        XCTAssertEqual(model.account?.username, "demo")
        XCTAssertEqual(model.account?.serverURL.absoluteString, "http://mock.test:8080")
        XCTAssertNil(model.errorMessage)
        model.signOut()
        XCTAssertNil(model.account)
        XCTAssertNil(CredentialStore.load())
    }
}
