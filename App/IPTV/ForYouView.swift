//
//  ForYouView.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  The "For You" screen in the IPTV tab: Trakt recommendations and watchlist titles that
//  the IPTV provider has. Movies play right away (queued with the other suggested
//  movies); series open their seasons and episodes.
//

import SwiftUI

/// Trakt suggestions matched to the provider's catalog.
struct ForYouView: View {
    /// The signed-in IPTV account (suggestions are matched to its catalog).
    let account: XtreamAccount
    /// Shared suggestions cache (also used by the car screen).
    @ObservedObject private var store = SuggestionsStore.shared
    /// Observed so the playing movie gets the speaker icon.
    @ObservedObject private var playback = PlaybackCenter.shared

    /// The view's content.
    var body: some View {
        let client = XtreamClient(account: account)
        Group {
            switch store.state {
            case .idle, .loading:
                ProgressView("Finding suggestions on your IPTV…").frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                ErrorStateView(message: message) { Task { await store.load(account: account, force: true) } }
            case .loaded(let recommended, let watchlist) where recommended.isEmpty && watchlist.isEmpty:
                EmptyStateView(symbol: "sparkles", title: "No matches yet",
                               message: "None of your Trakt suggestions or watchlist titles are on your IPTV provider.")
            case .loaded(let recommended, let watchlist):
                List {
                    if !recommended.isEmpty {
                        Section("Recommended for you") { rows(recommended, client: client) }
                    }
                    if !watchlist.isEmpty {
                        Section("From your watchlist") { rows(watchlist, client: client) }
                    }
                }
                .refreshable { await store.load(account: account, force: true) }
            }
        }
        .navigationTitle("For You")
        .task { await store.load(account: account) }
    }

    /// One row per suggestion: a playable movie row, or a link into a series.
    @ViewBuilder private func rows(_ suggestions: [Suggestion], client: XtreamClient) -> some View {
        let movies = suggestions.filter { $0.section == .vod }.map(\.stream)
        ForEach(suggestions) { suggestion in
            if suggestion.section == .series {
                NavigationLink {
                    SeriesView(client: client, series: suggestion.stream)
                } label: {
                    StreamRowLabel(stream: suggestion.stream, section: .series, isCurrent: false)
                }
                .accessibilityIdentifier("suggestion-\(suggestion.id)")
            } else {
                StreamRow(stream: suggestion.stream, section: .vod,
                          isCurrent: playback.currentStreamID == suggestion.stream.id) {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    let queue = movies.map { client.playable($0, in: .vod) }
                    PlaybackCenter.shared.play(queue, startAt: movies.firstIndex(of: suggestion.stream) ?? 0)
                }
                .accessibilityIdentifier("suggestion-\(suggestion.id)")
            }
        }
    }
}
