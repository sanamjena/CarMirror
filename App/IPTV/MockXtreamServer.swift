//
//  MockXtreamServer.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  A fake Xtream Codes IPTV server that lives inside the app, used by unit and UI tests
//  (and by launching the app with `-mockXtream`). It intercepts URLSession requests and
//  answers with canned JSON, so tests never need a real IPTV provider or the internet.
//  Compiled into Debug builds only, so it can never ship in a release build.
//

// Only compile this file in Debug builds.
#if DEBUG
// Foundation supplies URLProtocol, URLSession and URLComponents.
import Foundation

/// Fake Xtream Codes server for tests. Login: demo / demo. Enabled in the app with `-mockXtream`.
///
/// `URLProtocol` is the hook URLSession uses to load a URL. Registering this subclass
/// on a session makes every request from that session come here instead of the network.
final class MockXtreamURLProtocol: URLProtocol {
    /// Tests can override responses; nil uses `fixtures`.
    /// The closure gets the request and returns `(HTTP status code, body bytes)`, or
    /// throws to simulate a network failure.
    static var handler: ((URLRequest) throws -> (Int, Data))?

    /// Builds a URLSession whose requests are all answered by this mock.
    /// `ephemeral` keeps it free of caches and cookies, so tests don't affect each other.
    /// The app assigns the result to `XtreamClient.defaultSession` when `-mockXtream` is passed.
    static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockXtreamURLProtocol.self]
        return URLSession(configuration: config)
    }

    /// Claims every request, since this protocol is only installed on the mock session.
    override class func canInit(with request: URLRequest) -> Bool { true }
    /// Required override; the request is used unchanged.
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    /// Required override; there's nothing to cancel because responses are delivered instantly.
    override func stopLoading() {}

    /// Called by URLSession to load the request. Produces the fake response synchronously.
    override func startLoading() {
        do {
            // Use the test's custom handler if set, otherwise the built-in fixtures.
            let (status, data) = try (Self.handler ?? Self.fixtures)(request)
            // Wrap the status in an HTTP response marked as JSON, like a real server.
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "application/json"])!
            // Tell URLSession: here are the headers, here is the body, and we're done.
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            // The handler threw: report it to URLSession as a failed load.
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    /// The default canned server. Reads the query string the way a real
    /// `player_api.php` does and returns matching JSON.
    /// - Returns: `(status, body)`. Wrong login gives `auth: 0`; unknown actions give 404.
    static func fixtures(_ request: URLRequest) throws -> (Int, Data) {
        // Pull the query items (username, password, action, category_id) out of the URL.
        let items = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems ?? []
        // Small helper: the value of the first query item with this name, if any.
        func query(_ name: String) -> String? { items.first { $0.name == name }?.value }

        // Real Xtream servers answer a bad login with HTTP 200 and `"auth":0`, not 401,
        // so the mock does the same to exercise the client's auth check.
        guard query("username") == "demo", query("password") == "demo" else {
            return (200, Data(#"{"user_info":{"auth":0}}"#.utf8))
        }
        let body: String
        switch query("action") {
        case nil:
            // No action = login check: an active account plus server info.
            body = #"{"user_info":{"auth":1,"status":"Active","username":"demo"},"server_info":{"url":"mock"}}"#
        case "get_live_categories":
            // Live TV categories. Note one `category_id` is a string and one a number:
            // real servers mix types, and this checks the lossy decoder copes.
            body = #"[{"category_id":"1","category_name":"News","parent_id":0},{"category_id":2,"category_name":"Sports","parent_id":0}]"#
        case "get_live_streams":
            // Two channels, again with mixed types (`stream_id` number vs string,
            // empty vs null icon) to exercise lossy decoding.
            let news = #"{"num":1,"name":"Demo News HD","stream_type":"live","stream_id":101,"stream_icon":"","category_id":"1"}"#
            let sports = #"{"num":2,"name":"Demo Sports","stream_type":"live","stream_id":"102","stream_icon":null,"category_id":"2"}"#
            // Filter by category like a real server; no category means "all channels".
            switch query("category_id") {
            case "1": body = "[\(news)]"
            case "2": body = "[\(sports)]"
            default: body = "[\(news),\(sports)]"
            }
        case "get_vod_categories":
            // One movie (VOD = video on demand) category.
            body = #"[{"category_id":"10","category_name":"Movies"}]"#
        case "get_vod_streams":
            // Two movies: an mp4 that AVPlayer can play and an mkv that it can't, so the
            // UI's "may not play" warning can be tested.
            // "Demo Movie" also carries a TMDB ID and year so Trakt suggestions can match it.
            body = #"[{"stream_id":"201","name":"Demo Movie","container_extension":"mp4","stream_icon":null,"tmdb":"550","year":"2023"},{"stream_id":202,"name":"Demo MKV Movie","container_extension":"mkv"}]"#
        // Series: one category, one series (TMDB 1399) with two episodes in season 1.
        // Episodes come keyed by season number, the most common provider format, and
        // deliberately out of order to test sorting.
        case "get_series_categories":
            body = #"[{"category_id":"20","category_name":"Drama"}]"#
        case "get_series":
            body = #"[{"series_id":301,"name":"Demo Show (2021)","cover":"","tmdb":"1399","releaseDate":"2021-04-17","category_id":"20"}]"#
        case "get_series_info" where query("series_id") == "301":
            body = #"{"info":{"name":"Demo Show"},"episodes":{"1":[{"id":"3012","episode_num":2,"title":"Second","container_extension":"mkv","season":1},{"id":"3011","episode_num":1,"title":"Pilot","container_extension":"mp4","season":1}]}}"#
        default:
            // Unknown action: behave like a missing endpoint.
            return (404, Data())
        }
        // Successful action: HTTP 200 with the JSON body as UTF-8 bytes.
        return (200, Data(body.utf8))
    }
}
// End of the Debug-only section.
#endif
