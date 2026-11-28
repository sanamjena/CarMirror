//
//  MockTraktServer.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  A fake Trakt API for unit and UI tests (debug builds only), enabled in the app with the
//  `-mockTrakt` launch argument. Sign-in shows the code "ABCD1234"; the first poll says
//  "not approved yet" and the second returns tokens, so the waiting screen is exercised.
//  Its suggestions line up with the fake Xtream server's catalog:
//  - recommended "Demo Movie" (TMDB 550) and "Demo Show" (TMDB 1399) are on the provider,
//  - recommended "Not On IPTV" isn't, and must be filtered out,
//  - watchlisted "Demo MKV Movie" has no TMDB ID and must match by title.
//

#if DEBUG
import Foundation

/// URLProtocol that answers Trakt requests from fixtures.
final class MockTraktURLProtocol: URLProtocol {
    /// Tests can override responses; nil uses `fixtures`.
    static var handler: ((URLRequest) throws -> (Int, Data))?
    /// Counts token polls since the last device-code request.
    static var pollCount = 0

    /// A session whose requests all go to this mock.
    static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockTraktURLProtocol.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    /// Answers the request with the handler's or the fixtures' status and body.
    override func startLoading() {
        do {
            let (status, data) = try (Self.handler ?? Self.fixtures)(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    /// Fixture responses by path.
    static func fixtures(_ request: URLRequest) throws -> (Int, Data) {
        let body: String
        switch request.url?.path ?? "" {
        case "/oauth/device/code":
            pollCount = 0
            body = #"{"device_code":"dev-123","user_code":"ABCD1234","verification_url":"https://trakt.tv/activate","expires_in":600,"interval":1}"#
        case "/oauth/device/token":
            pollCount += 1
            // First poll: not approved yet (HTTP 400). Then: tokens valid for 3 months.
            guard pollCount >= 2 else { return (400, Data()) }
            let now = Int(Date().timeIntervalSince1970)
            body = #"{"access_token":"access-1","refresh_token":"refresh-1","expires_in":7776000,"created_at":\#(now),"token_type":"bearer","scope":"public"}"#
        case "/oauth/token":
            let now = Int(Date().timeIntervalSince1970)
            body = #"{"access_token":"access-2","refresh_token":"refresh-2","expires_in":7776000,"created_at":\#(now)}"#
        case "/oauth/revoke":
            body = "{}"
        case "/users/settings":
            body = #"{"user":{"username":"demo_user"}}"#
        case "/recommendations/movies":
            body = #"[{"title":"Demo Movie","year":2023,"ids":{"trakt":1,"tmdb":550}},{"title":"Not On IPTV","year":2020,"ids":{"trakt":2,"tmdb":1}}]"#
        case "/recommendations/shows":
            body = #"[{"title":"Demo Show","year":2021,"ids":{"trakt":3,"tmdb":1399}}]"#
        case "/sync/watchlist/movies":
            body = #"[{"type":"movie","movie":{"title":"Demo MKV Movie","year":null,"ids":{"trakt":4}}}]"#
        case "/sync/watchlist/shows":
            body = "[]"
        default:
            return (404, Data())
        }
        return (200, Data(body.utf8))
    }
}
#endif
