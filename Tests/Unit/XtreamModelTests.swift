//
//  XtreamModelTests.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  Unit tests for the Xtream data types and helpers that need no network:
//  - cleaning up the server URL the user types (`XtreamAccount.normalizedServerURL`),
//  - "lossy" JSON decoding of categories and streams (real servers mix strings, numbers and nulls),
//  - which movie formats AVPlayer can play,
//  - building playback URLs for live channels and movies, with special characters encoded,
//  - friendly error messages,
//  - the frame scale used by the broadcast extension (`MirrorConfig.frameScale`).
//  These keep sign-in forgiving of how people type URLs and keep streams playable on many servers.
//

// XCTest provides XCTestCase and the assertions.
import XCTest
// @testable exposes the app's internal Xtream types and MirrorConfig.
@testable import CarMirror

/// Pure tests of Xtream models, URL building, error text and frame scaling.
final class XtreamModelTests: XCTestCase {
    // MARK: Server URL normalization

    /// "example.com:8080" (no scheme) becomes "http://example.com:8080", so users can just type host and port.
    func testAddsHttpWhenSchemeMissing() {
        XCTAssertEqual(XtreamAccount.normalizedServerURL("example.com:8080")?.absoluteString, "http://example.com:8080")
    }

    /// Trailing slashes and a pasted "/player_api.php" are removed, because the client adds
    /// "/player_api.php" itself and a doubled path would break every request.
    func testStripsTrailingSlashesAndPlayerAPI() {
        XCTAssertEqual(XtreamAccount.normalizedServerURL("http://example.com:8080//")?.absoluteString, "http://example.com:8080")
        XCTAssertEqual(XtreamAccount.normalizedServerURL("https://example.com/player_api.php")?.absoluteString, "https://example.com")
    }

    /// Spaces around the URL are trimmed, and an uppercase "HTTPS://" is recognised as a
    /// scheme (not prefixed with another "http://"), so the host is still "example.com".
    func testTrimsWhitespaceAndKeepsUppercaseScheme() {
        XCTAssertEqual(XtreamAccount.normalizedServerURL("  http://example.com  ")?.absoluteString, "http://example.com")
        XCTAssertEqual(XtreamAccount.normalizedServerURL("HTTPS://example.com")?.host, "example.com")
    }

    /// Empty input, only spaces, or a scheme with no host are rejected (nil), so the form shows
    /// "That server URL doesn't look right." instead of sending a broken request.
    func testRejectsEmptyInput() {
        XCTAssertNil(XtreamAccount.normalizedServerURL(""))
        XCTAssertNil(XtreamAccount.normalizedServerURL("   "))
        XCTAssertNil(XtreamAccount.normalizedServerURL("http://"))
    }

    // MARK: Lossy decoding

    /// Category IDs may come as a string or a number, and names may be null. Both decode:
    /// IDs become strings and a null name becomes "Untitled".
    func testCategoriesDecodeMixedTypes() throws {
        let json = #"[{"category_id":"1","category_name":"News"},{"category_id":2,"category_name":null}]"#
        let categories = try JSONDecoder().decode([XtreamCategory].self, from: Data(json.utf8))
        XCTAssertEqual(categories.map(\.id), ["1", "2"])
        XCTAssertEqual(categories.map(\.name), ["News", "Untitled"])
    }

    /// Stream IDs as an int, a string or a float (103.0) all become plain strings; an empty or
    /// null icon becomes no icon (nil), a real icon becomes a URL, and the container extension is kept.
    func testStreamsDecodeIntIdsNullAndEmptyIcons() throws {
        let json = #"[{"stream_id":101,"name":"A","stream_icon":""},{"stream_id":"102","name":"B","stream_icon":null},{"stream_id":103.0,"name":"C","stream_icon":"http://x/logo.png","container_extension":"mkv"}]"#
        let streams = try JSONDecoder().decode([XtreamStream].self, from: Data(json.utf8))
        XCTAssertEqual(streams.map(\.id), ["101", "102", "103"])
        // Empty string and null icon -> nil.
        XCTAssertNil(streams[0].iconURL)
        XCTAssertNil(streams[1].iconURL)
        // A real icon URL is kept.
        XCTAssertEqual(streams[2].iconURL?.absoluteString, "http://x/logo.png")
        XCTAssertEqual(streams[2].containerExtension, "mkv")
    }

    /// AVPlayer plays streams with no extension, mp4 (any case) and m3u8, but not mkv or avi.
    /// The app uses this to label movies that "may not play".
    func testNativelyPlayableFormats() throws {
        // Local helper: decodes a stream with the given container extension (or none if nil).
        func stream(_ ext: String?) throws -> XtreamStream {
            // Builds `,"container_extension":"<ext>"` for the JSON, or nothing.
            let extJSON = ext.map { #","container_extension":"\#($0)""# } ?? ""
            return try JSONDecoder().decode(XtreamStream.self, from: Data(#"{"stream_id":1,"name":"x"\#(extJSON)}"#.utf8))
        }
        XCTAssertTrue(try stream(nil).isNativelyPlayable)
        XCTAssertTrue(try stream("MP4").isNativelyPlayable)
        XCTAssertTrue(try stream("m3u8").isNativelyPlayable)
        XCTAssertFalse(try stream("mkv").isNativelyPlayable)
        XCTAssertFalse(try stream("avi").isNativelyPlayable)
    }

    // MARK: Playback URLs

    /// Helper: a client for "http://example.com:8080" with user "user". No session is needed
    /// because building playback URLs sends no request.
    private func client(password: String = "pass") -> XtreamClient {
        XtreamClient(account: XtreamAccount(serverURL: URL(string: "http://example.com:8080")!,
                                            username: "user", password: password))
    }

    /// Helper: decodes one `XtreamStream` from a JSON string.
    private func decodeStream(_ json: String) throws -> XtreamStream {
        try JSONDecoder().decode(XtreamStream.self, from: Data(json.utf8))
    }

    /// Live channels are always requested as HLS: /live/<user>/<password>/<id>.m3u8, which AVPlayer can play.
    func testLiveURLUsesHLS() throws {
        let url = client().playbackURL(for: try decodeStream(#"{"stream_id":101,"name":"A"}"#), in: .live)
        XCTAssertEqual(url.absoluteString, "http://example.com:8080/live/user/pass/101.m3u8")
    }

    /// Movies use /movie/... with the file's own container extension, or .mp4 when the server gives none.
    func testMovieURLUsesContainerExtensionOrMP4() throws {
        let mkv = try decodeStream(#"{"stream_id":"201","name":"M","container_extension":"mkv"}"#)
        let none = try decodeStream(#"{"stream_id":"202","name":"N"}"#)
        XCTAssertEqual(client().playbackURL(for: mkv, in: .vod).absoluteString, "http://example.com:8080/movie/user/pass/201.mkv")
        XCTAssertEqual(client().playbackURL(for: none, in: .vod).absoluteString, "http://example.com:8080/movie/user/pass/202.mp4")
    }

    /// A password containing "/", "?" or "#" is percent-encoded in the URL path. Unencoded,
    /// those characters would split the path or start a query/fragment and the stream would not load.
    func testPasswordSpecialCharactersAreEncoded() throws {
        let url = client(password: "a/b?c#d").playbackURL(for: try decodeStream(#"{"stream_id":1,"name":"A"}"#), in: .live)
        XCTAssertEqual(url.absoluteString, "http://example.com:8080/live/user/a%2Fb%3Fc%23d/1.m3u8")
    }

    // MARK: Errors

    /// Network and HTTP errors are shown as plain-language messages (offline, can't reach the
    /// server, rejected login) instead of raw error codes.
    func testFriendlyErrorMessages() {
        XCTAssertEqual(XtreamError.network(.notConnectedToInternet).errorDescription, "You're offline. Check your internet connection.")
        XCTAssertEqual(XtreamError.network(.cannotFindHost).errorDescription, "Can't reach the server. Check the URL and port.")
        XCTAssertEqual(XtreamError.http(401).errorDescription, "The server rejected your username or password.")
    }

    // MARK: Frame scaling (shared with the broadcast extension)

    /// The broadcast extension shrinks each frame so its long edge is at most 1280 px:
    /// an iPhone-sized 1179 x 2556 frame is scaled by 1280/2556; a smaller 640 x 480 frame is
    /// never enlarged (scale 1); and a 0 x 0 size safely returns 1 instead of dividing by zero.
    func testFrameScaleFitsLongEdgeWithoutUpscaling() {
        XCTAssertEqual(MirrorConfig.frameScale(width: 1179, height: 2556), 1280 / 2556, accuracy: 0.0001)
        XCTAssertEqual(MirrorConfig.frameScale(width: 640, height: 480), 1)
        XCTAssertEqual(MirrorConfig.frameScale(width: 0, height: 0), 1)
    }
}
