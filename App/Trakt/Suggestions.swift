//
//  Suggestions.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  Turns Trakt's recommendations and watchlist into "For You" suggestions the user can
//  actually play: each Trakt title is looked up in the IPTV provider's Movies and Series,
//  and only matches are kept. Matching uses the TMDB ID when the provider sends one,
//  otherwise a cleaned-up title plus the year.
//

import Foundation

/// A Trakt title that the IPTV provider has.
struct Suggestion: Identifiable, Equatable {
    /// What Trakt suggested.
    let item: TraktItem
    /// The provider's matching movie or series.
    let stream: XtreamStream
    /// `.vod` for movies, `.series` for shows.
    var section: XtreamSection { item.kind == .movie ? .vod : .series }
    /// Unique per provider item, so the same title isn't listed twice.
    var id: String { "\(section.rawValue)-\(stream.id)" }
}

/// Finds Trakt titles in the provider's catalog.
enum CatalogMatcher {
    /// Simplifies a title so provider and Trakt spellings compare equal, e.g.
    /// "EN - The Matrix (1999) [4K]" → "matrix". Removes language/quality prefixes,
    /// anything in brackets, quality tags, accents, punctuation and a leading "the".
    static func normalizedTitle(_ raw: String) -> String {
        // Provider prefixes are short upper-case tags before a separator: "EN - ", "4K | ", "|UK| ".
        var s = raw.replacingOccurrences(of: #"^\s*(\|[^|]{1,6}\|\s*|[A-Z0-9]{2,3}\s*[-:|]\s+)"#,
                                         with: "", options: .regularExpression)
        s = s.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil).lowercased()
        s = s.replacingOccurrences(of: #"\([^)]*\)|\[[^\]]*\]"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "&", with: " and ")
        s = s.replacingOccurrences(of: #"\b(4k|uhd|fhd|hd|sd|hdr|multi\s*sub)\b"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[^a-z0-9]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("the ") { s.removeFirst(4) }
        return s
    }

    /// A year written in the provider's title, like "Movie (2021)" or "Movie - 2021".
    /// A bare trailing number isn't treated as a year ("Blade Runner 2049" is a title).
    static func year(in raw: String) -> Int? {
        let patterns = [#"\((19|20)\d{2}\)"#, #"\s-\s*(19|20)\d{2}\s*$"#]
        for pattern in patterns {
            if let range = raw.range(of: pattern, options: .regularExpression) {
                let digits = raw[range].filter(\.isNumber)
                return Int(digits)
            }
        }
        return nil
    }

    /// Keeps the Trakt titles found in the catalog, in Trakt's order, without duplicates.
    static func match(_ items: [TraktItem], movies: [XtreamStream], series: [XtreamStream]) -> [Suggestion] {
        let movieIndex = Index(movies)
        let seriesIndex = Index(series)
        var seen = Set<String>()
        var results: [Suggestion] = []
        for item in items {
            let index = item.kind == .movie ? movieIndex : seriesIndex
            guard let stream = index.find(item) else { continue }
            let suggestion = Suggestion(item: item, stream: stream)
            if seen.insert(suggestion.id).inserted { results.append(suggestion) }
        }
        return results
    }

    /// Lookup tables over one catalog, by TMDB ID and by normalized title.
    private struct Index {
        let byTMDB: [String: XtreamStream]
        let byTitle: [String: [XtreamStream]]

        init(_ streams: [XtreamStream]) {
            var tmdb: [String: XtreamStream] = [:]
            var title: [String: [XtreamStream]] = [:]
            for stream in streams {
                if let id = stream.tmdbID, tmdb[id] == nil { tmdb[id] = stream }
                title[CatalogMatcher.normalizedTitle(stream.name), default: []].append(stream)
            }
            byTMDB = tmdb
            byTitle = title
        }

        /// TMDB match first; otherwise same title, and same year when both sides know it.
        func find(_ item: TraktItem) -> XtreamStream? {
            if let id = item.tmdbID, let stream = byTMDB[String(id)] { return stream }
            let candidates = byTitle[CatalogMatcher.normalizedTitle(item.title)] ?? []
            return candidates.first { stream in
                guard let wanted = item.year,
                      let have = stream.year ?? CatalogMatcher.year(in: stream.name) else { return true }
                return wanted == have
            }
        }
    }
}

/// Loads and caches "For You" for the phone and the car.
@MainActor
final class SuggestionsStore: ObservableObject {
    /// Shared by the For You screen and the car menu.
    static let shared = SuggestionsStore()

    /// Loading state.
    enum State: Equatable {
        case idle, loading
        case loaded(recommended: [Suggestion], watchlist: [Suggestion])
        case failed(String)
    }

    /// Current state.
    @Published private(set) var state: State = .idle

    /// Loads Trakt suggestions and the provider's movies and series, then matches them.
    /// Reuses the last result unless `force` is set (pull to refresh).
    func load(account: XtreamAccount, force: Bool = false) async {
        if !force, case .loaded = state { return }
        guard let trakt = TraktClient.configured() else { state = .failed(TraktError.notConfigured.localizedDescription); return }
        state = .loading
        do {
            let token = try await TraktAccount.shared.validToken()
            let xtream = XtreamClient(account: account)
            // Everything is independent, so fetch it all at once.
            async let recMovies = trakt.recommendations(.movie, token: token)
            async let recShows = trakt.recommendations(.show, token: token)
            async let listMovies = trakt.watchlist(.movie, token: token)
            async let listShows = trakt.watchlist(.show, token: token)
            async let movies = xtream.streams(.vod, categoryID: nil)
            async let series = xtream.streams(.series, categoryID: nil)
            let (m, s) = try await (movies, series)
            let recommended = (try await recMovies) + (try await recShows)
            let watchlist = (try await listMovies) + (try await listShows)
            state = .loaded(recommended: CatalogMatcher.match(recommended, movies: m, series: s),
                            watchlist: CatalogMatcher.match(watchlist, movies: m, series: s))
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// Forgets cached suggestions (after signing out of Trakt or IPTV).
    func clear() { state = .idle }
}
