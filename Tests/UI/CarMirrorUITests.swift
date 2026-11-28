import XCTest

/// Drives the real app on a simulator against the built-in fake Xtream server (login demo/demo).
final class CarMirrorUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-resetState", "-mockXtream"]
        app.launch()
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func waitUntilGone(_ element: XCUIElement, timeout: TimeInterval = 10) {
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: element)
        wait(for: [gone], timeout: timeout)
    }

    private func signIn(password: String = "demo") {
        app.tabBars.buttons["IPTV"].tap()
        let server = app.textFields["serverField"]
        XCTAssertTrue(server.waitForExistence(timeout: 5))
        server.tap()
        server.typeText("http://mock.carmirror.test")
        let username = app.textFields["usernameField"]
        username.tap()
        username.typeText("demo")
        let passwordField = app.secureTextFields["passwordField"]
        passwordField.tap()
        passwordField.typeText(password + "\n")  // Go submits the form
    }

    func testMirrorTabShowsStatusAndShareButton() {
        XCTAssertTrue(app.tabBars.buttons["Mirror"].exists)
        XCTAssertTrue(app.tabBars.buttons["IPTV"].exists)
        XCTAssertTrue(element("shareButton").waitForExistence(timeout: 5))
        XCTAssertTrue(element("status-carplay").label.contains("Not connected"))
        XCTAssertTrue(element("status-sharing").label.contains("Off"))
        XCTAssertTrue(app.staticTexts["How to use"].exists || app.staticTexts["HOW TO USE"].exists)
    }

    func testSignInDisabledUntilFormComplete() {
        app.tabBars.buttons["IPTV"].tap()
        let signInButton = app.buttons["signInButton"]
        XCTAssertTrue(signInButton.waitForExistence(timeout: 5))
        XCTAssertFalse(signInButton.isEnabled)

        app.textFields["serverField"].tap()
        app.textFields["serverField"].typeText("mock.carmirror.test")
        app.textFields["usernameField"].tap()
        app.textFields["usernameField"].typeText("demo")
        XCTAssertFalse(signInButton.isEnabled)
        app.secureTextFields["passwordField"].tap()
        app.secureTextFields["passwordField"].typeText("x")
        XCTAssertTrue(signInButton.isEnabled)
    }

    func testWrongPasswordShowsError() {
        signIn(password: "wrong")
        let error = element("loginError")
        XCTAssertTrue(error.waitForExistence(timeout: 10))
        XCTAssertTrue(error.label.contains("Wrong username or password"))
    }

    func testBrowseAndPlayShowsNowPlayingBarThenStop() {
        signIn()
        let live = element("section-live")
        XCTAssertTrue(live.waitForExistence(timeout: 10))
        live.tap()

        let news = app.buttons["News"]
        XCTAssertTrue(news.waitForExistence(timeout: 10))
        news.tap()

        let channel = element("stream-101")
        XCTAssertTrue(channel.waitForExistence(timeout: 10))
        channel.tap()

        let bar = element("nowPlayingBar")
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        XCTAssertTrue(bar.staticTexts["Demo News HD"].exists)

        bar.buttons["stopButton"].tap()
        waitUntilGone(bar)
    }

    func testUnsupportedMovieFormatIsLabelled() {
        signIn()
        element("section-vod").tap()
        let all = app.buttons["All Movies"]
        XCTAssertTrue(all.waitForExistence(timeout: 10))
        all.tap()
        XCTAssertTrue(app.staticTexts["MKV · may not play"].waitForExistence(timeout: 10))
    }

    func testSignOutAsksForConfirmation() {
        signIn()
        let signOut = element("signOutButton")
        XCTAssertTrue(signOut.waitForExistence(timeout: 10))
        signOut.tap()

        let confirm = element("confirmSignOutButton")
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.textFields["serverField"].waitForExistence(timeout: 5))
    }
}
