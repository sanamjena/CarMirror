//
//  XtreamClientTests.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  Unit tests for `XtreamClient`, the small client for the Xtream Codes `player_api.php` API
//  that signs in and lists IPTV categories and streams. Every request goes to the built-in
//  fake Xtream server (MockXtreamURLProtocol, login demo/demo), and some tests replace its
//  answer with a custom `handler` to imitate broken or unusual real servers. The tests check
//  that each kind of failure becomes the right `XtreamError` (so users see a clear message)
//  and that requests carry the right credentials, action and category.
//

// XCTest provides XCTestCase and the assertions.
import XCTest
// @testable exposes the app's internal XtreamClient, XtreamAccount, XtreamError and the mock server.
@testable import CarMirror

/// Checks sign-in results, error mapping, request contents and list decoding of `XtreamClient`.
final class XtreamClientTests: XCTestCase {
    /// Helper: builds a client for "http://mock.test" with the given login (demo/demo by
    /// default) that uses the fake-server URLSession, so nothing reaches the real network.
    private func client(username: String = "demo", password: String = "demo") -> XtreamClient {
        XtreamClient(account: XtreamAccount(serverURL: URL(string: "http://mock.test")!,
                                            username: username, password: password),
                     session: MockXtreamURLProtocol.makeSession())
    }

    /// After each test, remove any custom response handler so the next test gets the
    /// fake server's normal fixtures again.
    override func tearDown() {
        MockXtreamURLProtocol.handler = nil
        super.tearDown()
    }

    /// Helper: runs `body` and checks that it throws exactly `expected`. Fails if it throws
    /// nothing or a different error. `file`/`line` make a failure point at the calling test.
    private func assertThrows(_ expected: XtreamError, _ body: () async throws -> Void,
                              file: StaticString = #filePath, line: UInt = #line) async {
        do {
            try await body()
            // Reaching here means no error was thrown.
            XCTFail("expected \(expected)", file: file, line: line)
        } catch {
            // Compare the thrown error with the expected one.
            XCTAssertEqual(error as? XtreamError, expected, file: file, line: line)
        }
    }

    /// The correct login (demo/demo) signs in without throwing.
    func testAuthenticateSucceeds() async throws {
        try await client().authenticate()
    }

    /// A wrong password gives "Wrong username or password.", the message the user sees.
    func testWrongPasswordFails() async {
        await assertThrows(.authFailed("Wrong username or password.")) { try await self.client(password: "nope").authenticate() }
    }

    /// When the server rejects a login with its own message (here "Account banned"), that
    /// message is shown to the user instead of a generic one.
    func testServerMessageIsShown() async {
        // Fake server answers with auth 0 plus a message.
        MockXtreamURLProtocol.handler = { _ in (200, Data(#"{"user_info":{"auth":0,"message":"Account banned"}}"#.utf8)) }
        await assertThrows(.authFailed("Account banned")) { try await self.client().authenticate() }
    }

    /// A correct login whose account status isn't "Active" (here "Expired") still fails,
    /// and the message says why. Also shows `auth` given as the string "1" is accepted.
    func testExpiredAccountFails() async {
        MockXtreamURLProtocol.handler = { _ in (200, Data(#"{"user_info":{"auth":"1","status":"Expired"}}"#.utf8)) }
        await assertThrows(.authFailed("Account status: Expired.")) { try await self.client().authenticate() }
    }

    /// If the URL points at something that isn't an Xtream server (an HTML page from nginx),
    /// the user gets "Wrong server, username or password." instead of a decoding error.
    func testNonJSONResponseFails() async {
        MockXtreamURLProtocol.handler = { _ in (200, Data("<html>nginx</html>".utf8)) }
        await assertThrows(.authFailed("Wrong server, username or password.")) { try await self.client().authenticate() }
    }

    /// A non-2xx HTTP status (here 500) is reported as `.http(500)`.
    func testHTTPErrorIsReported() async {
        MockXtreamURLProtocol.handler = { _ in (500, Data()) }
        await assertThrows(.http(500)) { try await self.client().authenticate() }
    }

    /// A network failure (no internet) is turned into `.network(.notConnectedToInternet)`,
    /// which the app shows as "You're offline...".
    func testNetworkErrorIsMapped() async {
        // Throwing from the handler makes the mock fail the request with that error.
        MockXtreamURLProtocol.handler = { _ in throw URLError(.notConnectedToInternet) }
        await assertThrows(.network(.notConnectedToInternet)) { try await self.client().authenticate() }
    }

    /// Checks the exact request sent when listing live streams of one category: path
    /// "/player_api.php" with username, password, action=get_live_streams and category_id=7
    /// as query parameters, which is what Xtream servers expect.
    func testSendsCredentialsActionAndCategory() async throws {
        // Arrange: capture the request and answer with an empty list.
        var captured: URLRequest?
        MockXtreamURLProtocol.handler = { request in captured = request; return (200, Data("[]".utf8)) }
        // Act: ask for live streams in category 7.
        _ = try await client().streams(.live, categoryID: "7")
        // Turn the captured URL's query items into a name -> value dictionary.
        let items = URLComponents(url: try XCTUnwrap(captured?.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        let dict = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        // Assert: right endpoint and exactly these four parameters.
        XCTAssertEqual(captured?.url?.path, "/player_api.php")
        XCTAssertEqual(dict, ["username": "demo", "password": "demo", "action": "get_live_streams", "category_id": "7"])
    }

    /// Uses the fake server's built-in fixtures to check list decoding end to end: two live
    /// categories, filtering streams by category, and that of the two movies the mp4 one is
    /// natively playable and the mkv one isn't (the app labels that "may not play").
    func testCategoriesAndStreamsFromFixtures() async throws {
        let live = try await client().categories(.live)
        XCTAssertEqual(live.map(\.name), ["News", "Sports"])
        // Category "2" only contains the sports channel.
        let sports = try await client().streams(.live, categoryID: "2")
        XCTAssertEqual(sports.map(\.name), ["Demo Sports"])
        // No category = all movies.
        let movies = try await client().streams(.vod, categoryID: nil)
        XCTAssertEqual(movies.map(\.isNativelyPlayable), [true, false])
    }

    /// A list endpoint that returns a JSON object instead of an array fails with
    /// `.badResponse` ("The server sent a response CarMirror couldn't read.") rather than crashing.
    func testMalformedListFails() async {
        MockXtreamURLProtocol.handler = { _ in (200, Data(#"{"not":"a list"}"#.utf8)) }
        await assertThrows(.badResponse) { _ = try await self.client().categories(.vod) }
    }
}
