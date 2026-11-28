//
//  TraktTests.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  Tests Trakt support against the fake Trakt server: the API client (sign-in codes,
//  polling, tokens, recommendations, watchlist, headers), the sign-in flow in
//  TraktAccount, the title matching in CatalogMatcher, and the For You results, which
//  must contain only titles the fake IPTV provider has.
//

import XCTest
@testable import CarMirror

final class TraktClientTests: XCTestCase {
    private let client = TraktClient(clientID: "id-1", clientSecret: "secret-1", session: MockTraktURLProtocol.makeSession())
    private let token = TraktToken(accessToken: "tok", refreshToken: "ref", expiresAt: Date().addingTimeInterval(9e6))

    override func tearDown() {
        MockTraktURLProtocol.handler = nil
        super.tearDown()
    }

    func testDeviceCodeThenPendingThenToken() async throws {
        let code = try await client.deviceCode()
        XCTAssertEqual(code.userCode, "ABCD1234")
        XCTAssertEqual(code.verificationURL.absoluteString, "https://trakt.tv/activate")
        let first = try await client.pollToken(deviceCode: code.deviceCode)
        XCTAssertNil(first, "HTTP 400 means not approved yet")
        let second = try await client.pollToken(deviceCode: code.deviceCode)
        XCTAssertEqual(second?.accessToken, "access-1")
        XCTAssertGreaterThan(second?.expiresAt.timeIntervalSinceNow ?? 0, 80 * 24 * 3600)
        XCTAssertFalse(second?.needsRefresh ?? true)
    }

    func testPollErrors() async {
        for (status, expected) in [(410, TraktError.codeExpired), (418, .denied), (500, .http(500))] {
            MockTraktURLProtocol.handler = { _ in (status, Data()) }
            do {
                _ = try await client.pollToken(deviceCode: "x")
                XCTFail("expected \(expected)")
            } catch {
                XCTAssertEqual(error as? TraktError, expected)
            }
        }
    }

    func testRecommendationsAndWatchlistParse() async throws {
        let movies = try await client.recommendations(.movie, token: token)
        XCTAssertEqual(movies, [TraktItem(kind: .movie, title: "Demo Movie", year: 2023, tmdbID: 550),
                                TraktItem(kind: .movie, title: "Not On IPTV", year: 2020, tmdbID: 1)])
        let watch = try await client.watchlist(.movie, token: token)
        XCTAssertEqual(watch, [TraktItem(kind: .movie, title: "Demo MKV Movie", year: nil, tmdbID: nil)])
        let username = try await client.username(token: token)
        XCTAssertEqual(username, "demo_user")
    }

    func testSendsTraktHeadersAndQuery() async throws {
        var captured: URLRequest?
        MockTraktURLProtocol.handler = { request in captured = request; return (200, Data("[]".utf8)) }
        _ = try await client.recommendations(.show, token: token)
        XCTAssertEqual(captured?.url?.path, "/recommendations/shows")
        XCTAssertEqual(captured?.value(forHTTPHeaderField: "trakt-api-key"), "id-1")
        XCTAssertEqual(captured?.value(forHTTPHeaderField: "trakt-api-version"), "2")
        XCTAssertEqual(captured?.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
        XCTAssertTrue(captured?.url?.query?.contains("ignore_watchlisted=true") ?? false)
    }

    func testExpiredSignInMessage() async {
        MockTraktURLProtocol.handler = { _ in (401, Data()) }
        do {
            _ = try await client.username(token: token)
            XCTFail("expected 401")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Trakt rejected the sign-in. Sign in again in Settings.")
        }
    }
}

final class CatalogMatcherTests: XCTestCase {
    private func stream(_ json: String) throws -> XtreamStream {
        try JSONDecoder().decode(XtreamStream.self, from: Data(json.utf8))
    }

    func testNormalizedTitleStripsProviderNoise() {
        XCTAssertEqual(CatalogMatcher.normalizedTitle("EN - The Matrix (1999) [4K]"), "matrix")
        XCTAssertEqual(CatalogMatcher.normalizedTitle("|UK| Amélie HD"), "amelie")
        XCTAssertEqual(CatalogMatcher.normalizedTitle("Fast & Furious"), "fast and furious")
        XCTAssertEqual(CatalogMatcher.normalizedTitle("Spider-Man: No Way Home"), "spider man no way home")
        XCTAssertEqual(CatalogMatcher.normalizedTitle("Up"), "up", "short real titles survive")
    }

    func testYearInTitle() {
        XCTAssertEqual(CatalogMatcher.year(in: "Dune (2021)"), 2021)
        XCTAssertEqual(CatalogMatcher.year(in: "Dune - 2021"), 2021)
        XCTAssertNil(CatalogMatcher.year(in: "Blade Runner 2049"), "a number in the title isn't a year")
        XCTAssertNil(CatalogMatcher.year(in: "Dune"))
    }

    func testMatchesByTMDBThenTitleAndYear() throws {
        let movies = [try stream(#"{"stream_id":1,"name":"Whatever Name","tmdb":"550"}"#),
                      try stream(#"{"stream_id":2,"name":"EN - Dune (2021)"}"#),
                      try stream(#"{"stream_id":3,"name":"Dune (1984)"}"#)]
        let items = [TraktItem(kind: .movie, title: "Fight Club", year: 1999, tmdbID: 550),
                     TraktItem(kind: .movie, title: "Dune", year: 1984, tmdbID: nil),
                     TraktItem(kind: .movie, title: "Missing", year: nil, tmdbID: 9)]
        let matched = CatalogMatcher.match(items, movies: movies, series: [])
        XCTAssertEqual(matched.map(\.stream.id), ["1", "3"], "year picks the right Dune; Missing is dropped")
    }

    func testMoviesAndShowsSearchTheirOwnCatalogAndDeduplicate() throws {
        let show = try stream(#"{"series_id":7,"name":"Dark"}"#)
        let items = [TraktItem(kind: .movie, title: "Dark", year: nil, tmdbID: nil),
                     TraktItem(kind: .show, title: "Dark", year: nil, tmdbID: nil),
                     TraktItem(kind: .show, title: "dark", year: nil, tmdbID: nil)]
        let matched = CatalogMatcher.match(items, movies: [], series: [show])
        XCTAssertEqual(matched.map(\.id), ["series-7"])
    }
}

@MainActor
final class TraktAccountTests: XCTestCase {
    private var previousSession: URLSession!

    override func setUp() async throws {
        previousSession = TraktClient.defaultSession
        TraktClient.defaultSession = MockTraktURLProtocol.makeSession()
        TraktConfig.override = (clientID: "mock", clientSecret: "mock")
        KeychainStore.delete(service: TraktAccount.keychainService)
    }

    override func tearDown() async throws {
        TraktClient.defaultSession = previousSession
        TraktConfig.override = nil
        KeychainStore.delete(service: TraktAccount.keychainService)
    }

    func testNotConfiguredWithoutKeys() {
        TraktConfig.override = (clientID: "", clientSecret: "")
        XCTAssertEqual(TraktAccount().status, .notConfigured)
    }

    func testSignInWaitsForApprovalThenSignsIn() async throws {
        let account = TraktAccount()
        XCTAssertEqual(account.status, .signedOut)
        await account.signIn()   // fake Trakt approves on the second poll (~2 s)
        XCTAssertEqual(account.status, .signedIn(username: "demo_user"))
        XCTAssertTrue(account.isSignedIn)
        let token = try await account.validToken()
        XCTAssertEqual(token.accessToken, "access-1")
    }

    func testCancelStopsWaiting() async {
        let account = TraktAccount()
        let task = Task { await account.signIn() }
        // Wait until the code is showing, then cancel.
        for _ in 0..<50 {
            if case .awaitingActivation = account.status { break }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        account.cancelSignIn()
        await task.value
        XCTAssertEqual(account.status, .signedOut)
    }

    func testSignOutForgetsSession() async throws {
        let account = TraktAccount()
        await account.signIn()
        await account.signOut()
        XCTAssertEqual(account.status, .signedOut)
        do {
            _ = try await account.validToken()
            XCTFail("expected signed out")
        } catch {
            XCTAssertEqual(error as? TraktError, .signedOut)
        }
    }
}

@MainActor
final class SuggestionsStoreTests: XCTestCase {
    func testForYouKeepsOnlyTitlesOnTheProvider() async {
        // Fake Trakt + fake Xtream, signed in through the shared account the store uses.
        let previousTrakt = TraktClient.defaultSession
        let previousXtream = XtreamClient.defaultSession
        TraktClient.defaultSession = MockTraktURLProtocol.makeSession()
        XtreamClient.defaultSession = MockXtreamURLProtocol.makeSession()
        TraktConfig.override = (clientID: "mock", clientSecret: "mock")
        defer {
            TraktClient.defaultSession = previousTrakt
            XtreamClient.defaultSession = previousXtream
            TraktConfig.override = nil
        }
        await TraktAccount.shared.signIn()

        let store = SuggestionsStore()
        await store.load(account: XtreamAccount(serverURL: URL(string: "http://mock.test")!, username: "demo", password: "demo"))
        guard case .loaded(let recommended, let watchlist) = store.state else { return XCTFail("\(store.state)") }
        XCTAssertEqual(recommended.map(\.stream.name), ["Demo Movie", "Demo Show (2021)"])
        XCTAssertEqual(watchlist.map(\.stream.name), ["Demo MKV Movie"])

        await TraktAccount.shared.signOut()
    }
}
