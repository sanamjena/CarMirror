//
//  CarMenuTests.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  Tests the CarPlay TV menu's rows and actions (CarMenu). CarPlay itself can't run in
//  automated tests, so this checks every decision the car screen relies on: what's
//  listed at each level, what tapping does, and how long lists are cut down.
//

import XCTest
@testable import CarMirror

final class CarMenuTests: XCTestCase {
    private let client = XtreamClient(account: XtreamAccount(serverURL: URL(string: "http://example.com")!,
                                                             username: "u", password: "p"))

    private func stream(_ json: String) throws -> XtreamStream {
        try JSONDecoder().decode(XtreamStream.self, from: Data(json.utf8))
    }

    func testRootWithoutIPTVSaysWhereToSignIn() {
        let rows = CarMenu.root(signedInToIPTV: false, signedInToTrakt: true)
        XCTAssertEqual(rows.map(\.title), ["Sign in to IPTV on your iPhone"])
        XCTAssertEqual(rows.first?.action, CarMenuAction.none)
    }

    func testRootListsSectionsAndForYouFirstWithTrakt() {
        XCTAssertEqual(CarMenu.root(signedInToIPTV: true, signedInToTrakt: false).map(\.title),
                       ["Live TV", "Movies", "Series"])
        let withTrakt = CarMenu.root(signedInToIPTV: true, signedInToTrakt: true)
        XCTAssertEqual(withTrakt.map(\.title), ["For You", "Live TV", "Movies", "Series"])
        XCTAssertEqual(withTrakt[0].action, .openForYou)
        XCTAssertEqual(withTrakt[3].action, .openSection(.series))
    }

    func testCategoriesStartWithAll() {
        let news = XtreamCategory(id: "1", name: "News")
        let rows = CarMenu.categories([news], in: .live)
        XCTAssertEqual(rows.map(\.title), ["All Live TV", "News"])
        XCTAssertEqual(rows[0].action, .openCategory(.live, nil))
        XCTAssertEqual(rows[1].action, .openCategory(.live, news))
    }

    func testChannelsPlayWithWholeListQueued() throws {
        let a = try stream(#"{"stream_id":1,"name":"A"}"#)
        let b = try stream(#"{"stream_id":2,"name":"B"}"#)
        let rows = CarMenu.streams([a, b], in: .live, client: client)
        guard case .play(let queue, let index) = rows[1].action else { return XCTFail("expected play") }
        XCTAssertEqual(queue.map(\.id), ["1", "2"])
        XCTAssertEqual(index, 1)
        XCTAssertEqual(queue[1].url.absoluteString, "http://example.com/live/u/p/2.m3u8")
    }

    func testUnplayableMovieIsFlagged() throws {
        let mkv = try stream(#"{"stream_id":1,"name":"M","container_extension":"mkv"}"#)
        XCTAssertEqual(CarMenu.streams([mkv], in: .vod, client: client).first?.detail, "May not play")
    }

    func testSeriesOpenEpisodes() throws {
        let show = try stream(#"{"series_id":301,"name":"Show"}"#)
        XCTAssertEqual(CarMenu.streams([show], in: .series, client: client).first?.action, .openSeries(show))
    }

    func testEmptyListsSayso() {
        XCTAssertEqual(CarMenu.streams([], in: .vod, client: client).map(\.title), ["Nothing here"])
    }

    func testEpisodesQueueAcrossSeasons() throws {
        let decode = { (json: String) in try JSONDecoder().decode(XtreamEpisode.self, from: Data(json.utf8)) }
        let s1 = XtreamSeason(number: 1, episodes: [try decode(#"{"id":"a","episode_num":1,"season":1,"title":"One"}"#)])
        let s2 = XtreamSeason(number: 2, episodes: [try decode(#"{"id":"b","episode_num":1,"season":2,"title":"Two"}"#)])
        let show = try stream(#"{"series_id":9,"name":"Show"}"#)
        let rows = CarMenu.episodes([s1, s2], of: show, client: client)
        XCTAssertEqual(rows.map(\.title), ["1. One", "1. Two"])
        XCTAssertEqual(rows.map(\.detail), ["Season 1", "Season 2"])
        guard case .play(let queue, 0) = rows[0].action else { return XCTFail("expected play at 0") }
        XCTAssertEqual(queue.map(\.title), ["Show · One", "Show · Two"])
    }

    func testSuggestionsPlayMoviesAndOpenSeries() throws {
        let movie = Suggestion(item: TraktItem(kind: .movie, title: "M", year: nil, tmdbID: nil),
                               stream: try stream(#"{"stream_id":5,"name":"M"}"#))
        let show = Suggestion(item: TraktItem(kind: .show, title: "S", year: nil, tmdbID: nil),
                              stream: try stream(#"{"series_id":6,"name":"S"}"#))
        let rows = CarMenu.suggestions(recommended: [show, movie], watchlist: [], client: client)
        XCTAssertEqual(rows.map(\.detail), ["Series · Recommended", "Movie · Recommended"])
        XCTAssertEqual(rows[0].action, .openSeries(show.stream))
        guard case .play(let queue, 0) = rows[1].action else { return XCTFail("expected play") }
        XCTAssertEqual(queue.map(\.id), ["5"])
        XCTAssertEqual(CarMenu.suggestions(recommended: [], watchlist: [], client: client).first?.title,
                       "No matches on your IPTV")
    }

    func testLongListsAreCutWithACountRow() {
        let rows = (1...10).map { CarMenuRow(title: "\($0)", action: .none) }
        let limited = CarMenu.limited(rows, to: 4)
        XCTAssertEqual(limited.map(\.title), ["1", "2", "3", "7 more on your iPhone"])
        XCTAssertEqual(CarMenu.limited(rows, to: 20).count, 10)
    }
}
