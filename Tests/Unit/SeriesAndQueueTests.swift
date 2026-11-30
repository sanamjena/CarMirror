//
//  SeriesAndQueueTests.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  Tests TV series support (series list, seasons, episodes, episode URLs) against the
//  fake Xtream server, and the player's queue (next / previous / pause), which powers the
//  car screen's playback buttons.
//

import XCTest
@testable import CarMirror

final class SeriesTests: XCTestCase {
    /// Client pointed at the fake server, logged in as demo/demo.
    private let client = XtreamClient(account: XtreamAccount(serverURL: URL(string: "http://mock.test")!,
                                                             username: "demo", password: "demo"),
                                      session: MockXtreamURLProtocol.makeSession())

    override func tearDown() {
        MockXtreamURLProtocol.handler = nil
        super.tearDown()
    }

    /// Series use `series_id`, `cover`, `tmdb` and `releaseDate`; all are read.
    func testSeriesListDecodesSeriesFields() async throws {
        let series = try await client.streams(.series, categoryID: nil)
        XCTAssertEqual(series.map(\.id), ["301"])
        XCTAssertEqual(series.first?.name, "Demo Show (2021)")
        XCTAssertEqual(series.first?.tmdbID, "1399")
        XCTAssertEqual(series.first?.year, 2021)
        XCTAssertNil(series.first?.iconURL, "empty cover means no artwork")
    }

    /// Movies get their TMDB ID and year too; "0" means unknown.
    func testMovieMetadataAndUnknownTMDB() throws {
        let json = #"[{"stream_id":1,"name":"A","tmdb":"550","year":"2023"},{"stream_id":2,"name":"B","tmdb_id":0}]"#
        let streams = try JSONDecoder().decode([XtreamStream].self, from: Data(json.utf8))
        XCTAssertEqual(streams[0].tmdbID, "550")
        XCTAssertEqual(streams[0].year, 2023)
        XCTAssertNil(streams[1].tmdbID)
        XCTAssertNil(streams[1].year)
    }

    /// Episodes keyed by season are grouped and sorted by episode number.
    func testSeriesInfoGroupsAndSortsEpisodes() async throws {
        let seasons = try await client.seriesInfo(seriesID: "301")
        XCTAssertEqual(seasons.map(\.number), [1])
        XCTAssertEqual(seasons[0].episodes.map(\.title), ["Pilot", "Second"])
        XCTAssertEqual(seasons[0].episodes.map(\.isNativelyPlayable), [true, false])
    }

    /// Some providers send episodes as a list of lists instead; seasons come back in order.
    func testSeriesInfoAcceptsNestedListFormat() async throws {
        MockXtreamURLProtocol.handler = { _ in
            (200, Data(#"{"episodes":[[{"id":"b","episode_num":1,"season":2}],[{"id":"a","episode_num":1,"season":1,"title":""}]]}"#.utf8))
        }
        let seasons = try await client.seriesInfo(seriesID: "x")
        XCTAssertEqual(seasons.map(\.number), [1, 2])
        XCTAssertEqual(seasons[0].episodes.first?.title, "Episode 1", "missing title falls back")
    }

    /// A series with no episodes yet is an empty list, not an error.
    func testSeriesWithoutEpisodes() async throws {
        MockXtreamURLProtocol.handler = { _ in (200, Data(#"{"info":{},"episodes":[]}"#.utf8)) }
        let seasons = try await client.seriesInfo(seriesID: "x")
        XCTAssertTrue(seasons.isEmpty)
    }

    /// Episode URLs use the /series/ path and the episode's container.
    func testEpisodeURLAndPlayableTitle() async throws {
        let episode = try await client.seriesInfo(seriesID: "301")[0].episodes[1]
        XCTAssertEqual(client.playbackURL(for: episode).absoluteString, "http://mock.test/series/demo/demo/3012.mkv")
        XCTAssertEqual(client.playable(episode, seriesName: "Demo Show").title, "Demo Show · Second")
    }
}

final class PlaybackQueueTests: XCTestCase {
    /// Three unplayable items: the queue logic is what's under test, not the streams.
    /// Local files that don't exist: no networking involved.
    private let items = (1...3).map { PlayableItem(id: "\($0)", title: "Item \($0)", url: URL(fileURLWithPath: "/nonexistent/\($0).m3u8")) }

    override func tearDown() {
        PlaybackCenter.shared.stop()
        super.tearDown()
    }

    func testStartsAtChosenItemAndKnowsNeighbours() {
        let center = PlaybackCenter.shared
        center.play(items, startAt: 1)
        XCTAssertEqual(center.currentStreamID, "2")
        XCTAssertEqual(center.state, .loading(title: "Item 2"))
        XCTAssertTrue(center.hasPrevious)
        XCTAssertTrue(center.hasNext)
    }

    func testNextAndPreviousStopAtTheEnds() {
        let center = PlaybackCenter.shared
        center.play(items, startAt: 0)
        XCTAssertFalse(center.hasPrevious)
        center.previous()
        XCTAssertEqual(center.currentStreamID, "1", "previous at the start does nothing")
        center.next()
        center.next()
        XCTAssertEqual(center.currentStreamID, "3")
        XCTAssertFalse(center.hasNext)
        center.next()
        XCTAssertEqual(center.currentStreamID, "3", "next at the end does nothing")
        center.previous()
        XCTAssertEqual(center.currentStreamID, "2")
    }

    func testOutOfRangeStartIsIgnored() {
        PlaybackCenter.shared.play(items, startAt: 5)
        XCTAssertEqual(PlaybackCenter.shared.state, .idle)
    }

    func testTogglePauseAndStopClearsQueue() {
        let center = PlaybackCenter.shared
        center.play(items, startAt: 0)
        center.togglePause()
        XCTAssertTrue(center.isPaused)
        center.togglePause()
        XCTAssertFalse(center.isPaused)
        center.stop()
        XCTAssertTrue(center.queue.isEmpty)
        XCTAssertNil(center.queueIndex)
        XCTAssertFalse(center.hasNext)
    }

    func testSinglePlayHasNoNeighbours() {
        PlaybackCenter.shared.play(url: items[0].url, title: "Solo", streamID: "s")
        XCTAssertEqual(PlaybackCenter.shared.currentStreamID, "s")
        XCTAssertFalse(PlaybackCenter.shared.hasNext)
        XCTAssertFalse(PlaybackCenter.shared.hasPrevious)
    }
}
