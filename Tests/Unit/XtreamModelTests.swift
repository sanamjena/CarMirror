import XCTest
@testable import CarMirror

final class XtreamModelTests: XCTestCase {
    // MARK: Server URL normalization

    func testAddsHttpWhenSchemeMissing() {
        XCTAssertEqual(XtreamAccount.normalizedServerURL("example.com:8080")?.absoluteString, "http://example.com:8080")
    }

    func testStripsTrailingSlashesAndPlayerAPI() {
        XCTAssertEqual(XtreamAccount.normalizedServerURL("http://example.com:8080//")?.absoluteString, "http://example.com:8080")
        XCTAssertEqual(XtreamAccount.normalizedServerURL("https://example.com/player_api.php")?.absoluteString, "https://example.com")
    }

    func testTrimsWhitespaceAndKeepsUppercaseScheme() {
        XCTAssertEqual(XtreamAccount.normalizedServerURL("  http://example.com  ")?.absoluteString, "http://example.com")
        XCTAssertEqual(XtreamAccount.normalizedServerURL("HTTPS://example.com")?.host, "example.com")
    }

    func testRejectsEmptyInput() {
        XCTAssertNil(XtreamAccount.normalizedServerURL(""))
        XCTAssertNil(XtreamAccount.normalizedServerURL("   "))
        XCTAssertNil(XtreamAccount.normalizedServerURL("http://"))
    }

    // MARK: Lossy decoding

    func testCategoriesDecodeMixedTypes() throws {
        let json = #"[{"category_id":"1","category_name":"News"},{"category_id":2,"category_name":null}]"#
        let categories = try JSONDecoder().decode([XtreamCategory].self, from: Data(json.utf8))
        XCTAssertEqual(categories.map(\.id), ["1", "2"])
        XCTAssertEqual(categories.map(\.name), ["News", "Untitled"])
    }

    func testStreamsDecodeIntIdsNullAndEmptyIcons() throws {
        let json = #"[{"stream_id":101,"name":"A","stream_icon":""},{"stream_id":"102","name":"B","stream_icon":null},{"stream_id":103.0,"name":"C","stream_icon":"http://x/logo.png","container_extension":"mkv"}]"#
        let streams = try JSONDecoder().decode([XtreamStream].self, from: Data(json.utf8))
        XCTAssertEqual(streams.map(\.id), ["101", "102", "103"])
        XCTAssertNil(streams[0].iconURL)
        XCTAssertNil(streams[1].iconURL)
        XCTAssertEqual(streams[2].iconURL?.absoluteString, "http://x/logo.png")
        XCTAssertEqual(streams[2].containerExtension, "mkv")
    }

    func testNativelyPlayableFormats() throws {
        func stream(_ ext: String?) throws -> XtreamStream {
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

    private func client(password: String = "pass") -> XtreamClient {
        XtreamClient(account: XtreamAccount(serverURL: URL(string: "http://example.com:8080")!,
                                            username: "user", password: password))
    }

    private func decodeStream(_ json: String) throws -> XtreamStream {
        try JSONDecoder().decode(XtreamStream.self, from: Data(json.utf8))
    }

    func testLiveURLUsesHLS() throws {
        let url = client().playbackURL(for: try decodeStream(#"{"stream_id":101,"name":"A"}"#), in: .live)
        XCTAssertEqual(url.absoluteString, "http://example.com:8080/live/user/pass/101.m3u8")
    }

    func testMovieURLUsesContainerExtensionOrMP4() throws {
        let mkv = try decodeStream(#"{"stream_id":"201","name":"M","container_extension":"mkv"}"#)
        let none = try decodeStream(#"{"stream_id":"202","name":"N"}"#)
        XCTAssertEqual(client().playbackURL(for: mkv, in: .vod).absoluteString, "http://example.com:8080/movie/user/pass/201.mkv")
        XCTAssertEqual(client().playbackURL(for: none, in: .vod).absoluteString, "http://example.com:8080/movie/user/pass/202.mp4")
    }

    func testPasswordSpecialCharactersAreEncoded() throws {
        let url = client(password: "a/b?c#d").playbackURL(for: try decodeStream(#"{"stream_id":1,"name":"A"}"#), in: .live)
        XCTAssertEqual(url.absoluteString, "http://example.com:8080/live/user/a%2Fb%3Fc%23d/1.m3u8")
    }

    // MARK: Errors

    func testFriendlyErrorMessages() {
        XCTAssertEqual(XtreamError.network(.notConnectedToInternet).errorDescription, "You're offline. Check your internet connection.")
        XCTAssertEqual(XtreamError.network(.cannotFindHost).errorDescription, "Can't reach the server. Check the URL and port.")
        XCTAssertEqual(XtreamError.http(401).errorDescription, "The server rejected your username or password.")
    }

    // MARK: Frame scaling (shared with the broadcast extension)

    func testFrameScaleFitsLongEdgeWithoutUpscaling() {
        XCTAssertEqual(MirrorConfig.frameScale(width: 1179, height: 2556), 1280 / 2556, accuracy: 0.0001)
        XCTAssertEqual(MirrorConfig.frameScale(width: 640, height: 480), 1)
        XCTAssertEqual(MirrorConfig.frameScale(width: 0, height: 0), 1)
    }
}
