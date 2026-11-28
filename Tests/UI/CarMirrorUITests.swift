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
        app.launchArguments = ["-resetState", "-mockXtream", "-mockTrakt"]
        app.launch()
    }

    /// Called by XCTest for every failure. Before recording it, prints the app's current
    /// element tree (up to 150 lines, each prefixed "UITREE| "). The CI script turns those
    /// lines into an annotation, so a failure can be diagnosed from the run page without
    /// downloading screenshots.
    override func record(_ issue: XCTIssue) {
        // `app` may still be nil if setUp itself failed.
        if let app {
            // SpringBoard (the system layer above the app, where banners and system sheets
            // live) first, then the app. Only lines with a label or identifier are kept, and
            // memory addresses are dropped, so the dump fits in one CI annotation.
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            for (name, target) in [("SPRINGBOARD", springboard), ("APP", app)] {
                print("UITREE| ---- \(name)")
                let lines = target.debugDescription.split(separator: "\n")
                    .filter { $0.contains("label:") || $0.contains("identifier:") || $0.contains("Alert") || $0.contains("Sheet") }
                    .map { $0.replacingOccurrences(of: #"0x[0-9a-f]+, "#, with: "", options: .regularExpression)
                              .replacingOccurrences(of: #"^\s+"#, with: "", options: .regularExpression) }
                for line in lines.prefix(70) { print("UITREE| \(line)") }
            }
        }
        super.record(issue)
    }

    /// After a successful login, iOS may offer to save the password. That sheet covers the
    /// app and makes its buttons "not hittable", so tap "Not Now" if it appears within 3 s.
    /// The sheet can belong to the app or to SpringBoard (the home screen process), so both
    /// are checked. If it never appears, this simply returns.
    private func dismissSavePasswordPrompt() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        // Wait once for the usual "Not Now", then try the other wordings iOS versions use.
        let labels = ["Not Now", "Not now", "Never for This Website", "Never for This App"]
        _ = app.buttons["Not Now"].waitForExistence(timeout: 3) || springboard.buttons["Not Now"].exists
        for label in labels {
            for candidate in [app.buttons[label], springboard.buttons[label]] where candidate.exists {
                candidate.tap()
                return
            }
        }
    }

    /// Helper: waits up to `timeout` seconds until `element` can actually receive a tap, then
    /// taps it. An element can exist but be covered for a moment (for example by a system
    /// banner sliding over the top of the screen after login), and a plain `tap()` would fail.
    private func tapWhenHittable(_ element: XCUIElement, timeout: TimeInterval = 15) {
        // Poll instead of a single wait: iOS's "Save Password?" sheet can appear several
        // seconds after login (later than dismissSavePasswordPrompt waits on a slow first
        // run), so it's dismissed here whenever it shows up while we wait.
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let notNow = app.buttons["Not Now"]
            if notNow.exists && notNow.isHittable { notNow.tap() }
            if element.exists && element.isHittable {
                element.tap()
                return
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTFail("\(element) never became tappable")
    }

    /// Helper: finds the first static text whose label contains `text`. Matching on part of
    /// the label avoids depending on extra words iOS adds, such as an icon's name.
    private func staticText(containing text: String) -> XCUIElement {
        app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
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
        // The error row appears once the (fake) server round trip and UI update finish (up to 10 s).
        XCTAssertTrue(element("loginError").waitForExistence(timeout: 10))
        // Check the error's text, not the row itself: the identifier can land on the icon.
        XCTAssertTrue(staticText(containing: "Wrong username or password").waitForExistence(timeout: 5))
    }

    /// Full browse-and-play flow: sign in, open Live TV, pick the News category, tap the
    /// "Demo News HD" channel (stream 101), check the now-playing bar shows it, then press Stop
    /// and check the bar goes away.
    func testBrowseAndPlayShowsNowPlayingBarThenStop() {
        signIn()
        // Close iOS's "Save Password?" sheet if it appears, so it doesn't cover the app.
        dismissSavePasswordPrompt()
        // Live TV section appears once sign-in finished.
        let live = element("section-live")
        XCTAssertTrue(live.waitForExistence(timeout: 10))
        // The Live TV row is the top row, right under the area a system banner can cover.
        tapWhenHittable(live)

        // The fake server's "News" category.
        let news = app.buttons["News"]
        XCTAssertTrue(news.waitForExistence(timeout: 10))
        tapWhenHittable(news)

        // Channel row for stream ID 101 ("Demo News HD").
        let channel = element("stream-101")
        XCTAssertTrue(channel.waitForExistence(timeout: 10))
        tapWhenHittable(channel)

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
        // Close iOS's "Save Password?" sheet if it appears, so it doesn't cover the app.
        dismissSavePasswordPrompt()
        tapWhenHittable(element("section-vod"))
        // Match on part of the label: the row's label also includes its icon.
        let all = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "All Movies")).firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 10))
        tapWhenHittable(all)
        // The MKV movie row shows "MKV · may not play".
        XCTAssertTrue(staticText(containing: "may not play").waitForExistence(timeout: 10))
    }

    /// Sign Out first asks for confirmation; after confirming, the sign-in form (server field)
    /// is shown again.
    func testSignOutAsksForConfirmation() {
        signIn()
        // Close iOS's "Save Password?" sheet if it appears, so it doesn't cover the app.
        dismissSavePasswordPrompt()
        // Signing out lives in the Settings tab.
        XCTAssertTrue(element("section-live").waitForExistence(timeout: 10))
        app.tabBars.buttons["Settings"].tap()
        let signOut = element("signOutButton")
        XCTAssertTrue(signOut.waitForExistence(timeout: 10))
        tapWhenHittable(signOut)

        // Confirmation dialog button.
        let confirm = element("confirmSignOutButton")
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        // Back on the signed-out form in the IPTV tab.
        app.tabBars.buttons["IPTV"].tap()
        XCTAssertTrue(app.textFields["serverField"].waitForExistence(timeout: 5))
    }

    /// Series open to their episodes; playing an episode shows it in the Now Playing bar
    /// as "<series> · <episode>".
    func testSeriesEpisodePlays() {
        signIn()
        // Close iOS's "Save Password?" sheet if it appears, so it doesn't cover the app.
        dismissSavePasswordPrompt()
        let series = element("section-series")
        XCTAssertTrue(series.waitForExistence(timeout: 10))
        tapWhenHittable(series)
        let all = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "All Series")).firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 10))
        tapWhenHittable(all)
        let show = element("stream-301")
        XCTAssertTrue(show.waitForExistence(timeout: 10))
        tapWhenHittable(show)

        // Episodes are sorted: Pilot (1) before Second (2), which is MKV and labelled.
        let pilot = element("episode-3011")
        XCTAssertTrue(pilot.waitForExistence(timeout: 10))
        XCTAssertTrue(staticText(containing: "may not play").exists)
        tapWhenHittable(pilot)

        let bar = element("nowPlayingBar")
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        XCTAssertTrue(bar.staticTexts["Demo Show (2021) · Pilot"].exists)
    }

    /// Trakt sign-in from Settings: the code appears, the fake Trakt approves it on the
    /// second poll, and the username shows. Then IPTV → For You lists only the matched
    /// titles (the fake Trakt also recommends "Not On IPTV", which must not appear).
    func testTraktSignInAndForYou() {
        signIn()
        // Close iOS's "Save Password?" sheet if it appears, so it doesn't cover the app.
        dismissSavePasswordPrompt()
        XCTAssertTrue(element("section-live").waitForExistence(timeout: 10))

        app.tabBars.buttons["Settings"].tap()
        let signInButton = element("traktSignInButton")
        XCTAssertTrue(signInButton.waitForExistence(timeout: 5))
        tapWhenHittable(signInButton)
        // The activation sheet shows the code while the app polls (interval 1 s).
        XCTAssertTrue(staticText(containing: "ABCD1234").waitForExistence(timeout: 10))
        // Approved on the second poll; the sheet closes and the username appears.
        XCTAssertTrue(staticText(containing: "demo_user").waitForExistence(timeout: 15))

        app.tabBars.buttons["IPTV"].tap()
        let forYou = element("forYouLink")
        XCTAssertTrue(forYou.waitForExistence(timeout: 5))
        tapWhenHittable(forYou)
        XCTAssertTrue(staticText(containing: "Demo Movie").waitForExistence(timeout: 15))
        XCTAssertTrue(staticText(containing: "Demo Show").exists)
        XCTAssertTrue(staticText(containing: "Demo MKV Movie").exists, "watchlist title matched by name")
        XCTAssertFalse(staticText(containing: "Not On IPTV").exists)
    }
}
