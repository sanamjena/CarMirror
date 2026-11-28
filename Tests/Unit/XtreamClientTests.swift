import XCTest
@testable import CarMirror

final class XtreamClientTests: XCTestCase {
    private func client(username: String = "demo", password: String = "demo") -> XtreamClient {
        XtreamClient(account: XtreamAccount(serverURL: URL(string: "http://mock.test")!,
                                            username: username, password: password),
                     session: MockXtreamURLProtocol.makeSession())
    }

    override func tearDown() {
        MockXtreamURLProtocol.handler = nil
        super.tearDown()
    }

    private func assertThrows(_ expected: XtreamError, _ body: () async throws -> Void,
                              file: StaticString = #filePath, line: UInt = #line) async {
        do {
            try await body()
            XCTFail("expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? XtreamError, expected, file: file, line: line)
        }
    }

    func testAuthenticateSucceeds() async throws {
        try await client().authenticate()
    }

    func testWrongPasswordFails() async {
        await assertThrows(.authFailed("Wrong username or password.")) { try await self.client(password: "nope").authenticate() }
    }

    func testServerMessageIsShown() async {
        MockXtreamURLProtocol.handler = { _ in (200, Data(#"{"user_info":{"auth":0,"message":"Account banned"}}"#.utf8)) }
        await assertThrows(.authFailed("Account banned")) { try await self.client().authenticate() }
    }

    func testExpiredAccountFails() async {
        MockXtreamURLProtocol.handler = { _ in (200, Data(#"{"user_info":{"auth":"1","status":"Expired"}}"#.utf8)) }
        await assertThrows(.authFailed("Account status: Expired.")) { try await self.client().authenticate() }
    }

    func testNonJSONResponseFails() async {
        MockXtreamURLProtocol.handler = { _ in (200, Data("<html>nginx</html>".utf8)) }
        await assertThrows(.authFailed("Wrong server, username or password.")) { try await self.client().authenticate() }
    }

    func testHTTPErrorIsReported() async {
        MockXtreamURLProtocol.handler = { _ in (500, Data()) }
        await assertThrows(.http(500)) { try await self.client().authenticate() }
    }

    func testNetworkErrorIsMapped() async {
        MockXtreamURLProtocol.handler = { _ in throw URLError(.notConnectedToInternet) }
        await assertThrows(.network(.notConnectedToInternet)) { try await self.client().authenticate() }
    }

    func testSendsCredentialsActionAndCategory() async throws {
        var captured: URLRequest?
        MockXtreamURLProtocol.handler = { request in captured = request; return (200, Data("[]".utf8)) }
        _ = try await client().streams(.live, categoryID: "7")
        let items = URLComponents(url: try XCTUnwrap(captured?.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        let dict = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(captured?.url?.path, "/player_api.php")
        XCTAssertEqual(dict, ["username": "demo", "password": "demo", "action": "get_live_streams", "category_id": "7"])
    }

    func testCategoriesAndStreamsFromFixtures() async throws {
        let live = try await client().categories(.live)
        XCTAssertEqual(live.map(\.name), ["News", "Sports"])
        let sports = try await client().streams(.live, categoryID: "2")
        XCTAssertEqual(sports.map(\.name), ["Demo Sports"])
        let movies = try await client().streams(.vod, categoryID: nil)
        XCTAssertEqual(movies.map(\.isNativelyPlayable), [true, false])
    }

    func testMalformedListFails() async {
        MockXtreamURLProtocol.handler = { _ in (200, Data(#"{"not":"a list"}"#.utf8)) }
        await assertThrows(.badResponse) { _ = try await self.client().categories(.vod) }
    }
}
