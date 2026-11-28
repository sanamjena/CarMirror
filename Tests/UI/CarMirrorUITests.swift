//
//  CarMirrorUITests.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  UI tests that launch the real CarMirror app on an iPhone simulator and tap through it like
//  a user would: the Mirror tab's status and share button, the IPTV sign-in form, a wrong
//  password, browsing Live TV and playing a channel, the "may not play" movie label, and
//  signing out. The app is launched with `-mockXtream`, so all IPTV requests go to the built-in
//  fake Xtream server (login demo/demo) and the tests never need a real IPTV provider.
//  Elements are found by their accessibility identifiers (e.g. "serverField", "nowPlayingBar").
//

// XCTest provides XCUIApplication and the UI-testing APIs. UI tests run in a separate
// process, so the app module is not imported.
import XCTest

/// Drives the real app on a simulator against the built-in fake Xtream server (login demo/demo).
final class CarMirrorUITests: XCTestCase {
    /// The app under test, launched fresh before every test.
    private var app: XCUIApplication!

    /// Launches a clean app before each test.
    override func setUp() {
        // Stop a test at its first failed check; later steps would only fail confusingly.
        continueAfterFailure = false
        app = XCUIApplication()
        // `-resetState` (Debug builds only) deletes the saved IPTV login and any old mirror
        // frame, so each test starts signed out no matter what the previous test did.
        // `-mockXtream` makes the app use the fake Xtream server instead of the real network.
        app.launchArguments = ["-resetState", "-mockXtream"]
        app.launch()
    }

    /// Helper: finds the first element of any type with this accessibility identifier.
    /// Searching all types means the test doesn't depend on whether SwiftUI renders an item
    /// as a button, cell or other element.
    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// Helper: waits (up to `timeout` seconds, default 10) until `element` no longer exists,
    /// and fails the test if it is still there.
    private func waitUntilGone(_ element: XCUIElement, timeout: TimeInterval = 10) {
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: element)
        wait(for: [gone], timeout: timeout)
    }

    /// Helper: opens the IPTV tab and fills in the sign-in form with the fake server, user
    /// "demo" and the given password (correct "demo" by default), then submits it.
    private func signIn(password: String = "demo") {
        app.tabBars.buttons["IPTV"].tap()
        let server = app.textFields["serverField"]
        // Give the tab up to 5 s to appear before typing.
        XCTAssertTrue(server.waitForExistence(timeout: 5))
        server.tap()
        // Any host works: the mock session answers every request.
        server.typeText("http://mock.carmirror.test")
        let username = app.textFields["usernameField"]
        username.tap()
        username.typeText("demo")
        let passwordField = app.secureTextFields["passwordField"]
        passwordField.tap()
        // Typing "\n" presses the keyboard's Go key; the password field's onSubmit then
        // submits the form, just as a user would without tapping Sign In.
        passwordField.typeText(password + "\n")  // Go submits the form
    }

    /// On launch the Mirror tab shows both tabs, the share (start broadcast) button, CarPlay
    /// "Not connected" and screen sharing "Off" (no car on the simulator and no broadcast
    /// running), and the "How to use" section.
    func testMirrorTabShowsStatusAndShareButton() {
        XCTAssertTrue(app.tabBars.buttons["Mirror"].exists)
        XCTAssertTrue(app.tabBars.buttons["IPTV"].exists)
        XCTAssertTrue(element("shareButton").waitForExistence(timeout: 5))
        XCTAssertTrue(element("status-carplay").label.contains("Not connected"))
        XCTAssertTrue(element("status-sharing").label.contains("Off"))
        // Section headers may be shown in upper case depending on the iOS version, so accept both.
        XCTAssertTrue(app.staticTexts["How to use"].exists || app.staticTexts["HOW TO USE"].exists)
    }

    /// The Sign In button stays disabled until server, username and password are all filled,
    /// so a user can't send a half-completed form.
    func testSignInDisabledUntilFormComplete() {
        app.tabBars.buttons["IPTV"].tap()
        let signInButton = app.buttons["signInButton"]
        XCTAssertTrue(signInButton.waitForExistence(timeout: 5))
        // Empty form: disabled.
        XCTAssertFalse(signInButton.isEnabled)

        // Server and username filled, password still empty: still disabled.
        app.textFields["serverField"].tap()
        app.textFields["serverField"].typeText("mock.carmirror.test")
        app.textFields["usernameField"].tap()
        app.textFields["usernameField"].typeText("demo")
        XCTAssertFalse(signInButton.isEnabled)
        // Any password makes the form complete: enabled.
        app.secureTextFields["passwordField"].tap()
        app.secureTextFields["passwordField"].typeText("x")
        XCTAssertTrue(signInButton.isEnabled)
    }

    /// Signing in with a wrong password shows the "Wrong username or password" error on the form.
    func testWrongPasswordShowsError() {
        signIn(password: "wrong")
        let error = element("loginError")
        // Up to 10 s for the (fake) server round trip and the UI update.
        XCTAssertTrue(error.waitForExistence(timeout: 10))
        XCTAssertTrue(error.label.contains("Wrong username or password"))
    }

    /// Full browse-and-play flow: sign in, open Live TV, pick the News category, tap the
    /// "Demo News HD" channel (stream 101), check the now-playing bar shows it, then press Stop
    /// and check the bar goes away.
    func testBrowseAndPlayShowsNowPlayingBarThenStop() {
        signIn()
        // Live TV section appears once sign-in finished.
        let live = element("section-live")
        XCTAssertTrue(live.waitForExistence(timeout: 10))
        live.tap()

        // The fake server's "News" category.
        let news = app.buttons["News"]
        XCTAssertTrue(news.waitForExistence(timeout: 10))
        news.tap()

        // Channel row for stream ID 101 ("Demo News HD").
        let channel = element("stream-101")
        XCTAssertTrue(channel.waitForExistence(timeout: 10))
        channel.tap()

        // Tapping a channel starts playback and shows the now-playing bar with its name.
        let bar = element("nowPlayingBar")
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        XCTAssertTrue(bar.staticTexts["Demo News HD"].exists)

        // Stop clears playback, so the bar disappears.
        bar.buttons["stopButton"].tap()
        waitUntilGone(bar)
    }

    /// In Movies -> "All Movies", the fake server's MKV movie is labelled "MKV · may not play",
    /// warning the user before they tap a format AVPlayer can't handle.
    func testUnsupportedMovieFormatIsLabelled() {
        signIn()
        element("section-vod").tap()
        let all = app.buttons["All Movies"]
        XCTAssertTrue(all.waitForExistence(timeout: 10))
        all.tap()
        XCTAssertTrue(app.staticTexts["MKV · may not play"].waitForExistence(timeout: 10))
    }

    /// Sign Out first asks for confirmation; after confirming, the sign-in form (server field)
    /// is shown again.
    func testSignOutAsksForConfirmation() {
        signIn()
        let signOut = element("signOutButton")
        XCTAssertTrue(signOut.waitForExistence(timeout: 10))
        signOut.tap()

        // Confirmation dialog button.
        let confirm = element("confirmSignOutButton")
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        // Back on the signed-out form.
        XCTAssertTrue(app.textFields["serverField"].waitForExistence(timeout: 5))
    }
}
