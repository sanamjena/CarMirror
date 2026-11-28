//
//  CarMenu.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  Decides which rows the CarPlay TV menu shows and what each row does, without touching
//  CarPlay itself. CarPlaySceneDelegate turns these rows into CPListItems. Keeping the
//  decisions here makes them unit-testable (CarPlay can't run in automated tests).
//

import Foundation

/// What happens when a car menu row is tapped.
enum CarMenuAction: Equatable {
    /// Open a section's categories (Live TV, Movies or Series).
    case openSection(XtreamSection)
    /// Open a category's items; `nil` means "All".
    case openCategory(XtreamSection, XtreamCategory?)
    /// Open a series' episodes.
    case openSeries(XtreamStream)
    /// Open Trakt suggestions matched to the IPTV catalog.
    case openForYou
    /// Play `queue[index]`, with the whole list as the next/previous queue.
    case play(queue: [PlayableItem], index: Int)
    /// An information row that does nothing when tapped.
    case none
}

/// One row in a car list.
struct CarMenuRow: Equatable {
    /// Main text.
    let title: String
    /// Smaller second line, if any.
    var detail: String? = nil
    /// What tapping does.
    let action: CarMenuAction
}

/// Builds the rows for each level of the car menu.
enum CarMenu {
    /// Top level. Without an IPTV login there's nothing to browse, so it says where to sign in.
    static func root(signedInToIPTV: Bool, signedInToTrakt: Bool) -> [CarMenuRow] {
        guard signedInToIPTV else {
            return [CarMenuRow(title: "Sign in to IPTV on your iPhone", detail: "CarMirror → IPTV tab", action: .none)]
        }
        var rows = XtreamSection.allCases.map { CarMenuRow(title: $0.title, action: .openSection($0)) }
        if signedInToTrakt {
            // Put suggestions first: it's the quickest way to something to watch.
            rows.insert(CarMenuRow(title: "For You", detail: "From Trakt", action: .openForYou), at: 0)
        }
        return rows
    }

    /// A section's categories, with "All" first.
    static func categories(_ categories: [XtreamCategory], in section: XtreamSection) -> [CarMenuRow] {
        [CarMenuRow(title: "All \(section.title)", action: .openCategory(section, nil))]
            + categories.map { CarMenuRow(title: $0.name, action: .openCategory(section, $0)) }
    }

    /// A category's channels, movies or series. Channels and movies play with the whole
    /// list as their queue; series open their episodes.
    static func streams(_ streams: [XtreamStream], in section: XtreamSection, client: XtreamClient) -> [CarMenuRow] {
        guard !streams.isEmpty else { return [CarMenuRow(title: "Nothing here", action: .none)] }
        if section == .series {
            return streams.map { CarMenuRow(title: $0.name, action: .openSeries($0)) }
        }
        let queue = streams.map { client.playable($0, in: section) }
        return streams.indices.map { i in
            CarMenuRow(title: streams[i].name,
                       detail: streams[i].isNativelyPlayable ? nil : "May not play",
                       action: .play(queue: queue, index: i))
        }
    }

    /// Every episode of a series in order, labelled with its season. Playing one queues
    /// the rest, so "next" continues into the following season.
    static func episodes(_ seasons: [XtreamSeason], of series: XtreamStream, client: XtreamClient) -> [CarMenuRow] {
        let episodes = seasons.flatMap(\.episodes)
        guard !episodes.isEmpty else { return [CarMenuRow(title: "No episodes yet", action: .none)] }
        let queue = episodes.map { client.playable($0, seriesName: series.name) }
        return episodes.indices.map { i in
            CarMenuRow(title: "\(episodes[i].number). \(episodes[i].title)",
                       detail: "Season \(episodes[i].season)",
                       action: .play(queue: queue, index: i))
        }
    }

    /// Trakt suggestions available on the IPTV provider: recommendations, then watchlist.
    /// Movies play (queued with the other suggested movies); series open their episodes.
    static func suggestions(recommended: [Suggestion], watchlist: [Suggestion], client: XtreamClient) -> [CarMenuRow] {
        let all = recommended.map { ($0, "Recommended") } + watchlist.map { ($0, "Watchlist") }
        guard !all.isEmpty else {
            return [CarMenuRow(title: "No matches on your IPTV", detail: "None of your Trakt titles are on your provider", action: .none)]
        }
        let movies = all.filter { $0.0.section == .vod }.map(\.0)
        let queue = movies.map { client.playable($0.stream, in: .vod) }
        return all.map { suggestion, source in
            if suggestion.section == .series {
                return CarMenuRow(title: suggestion.stream.name, detail: "Series · \(source)", action: .openSeries(suggestion.stream))
            }
            let index = movies.firstIndex(of: suggestion) ?? 0
            return CarMenuRow(title: suggestion.stream.name, detail: "Movie · \(source)", action: .play(queue: queue, index: index))
        }
    }

    /// Cars cap how many rows a list may hold. Keeps the first `max - 1` rows and adds a
    /// final row saying how many more are on the phone.
    static func limited(_ rows: [CarMenuRow], to max: Int) -> [CarMenuRow] {
        guard max > 1, rows.count > max else { return rows }
        let shown = rows.prefix(max - 1)
        return Array(shown) + [CarMenuRow(title: "\(rows.count - shown.count) more on your iPhone", action: .none)]
    }
}
