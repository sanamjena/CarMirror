//
//  IPTVViews.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  All the SwiftUI screens of the phone's IPTV tab: sign-in form, home screen, category
//  and stream lists with search, the "now playing" bar, the full-screen player sheet,
//  and shared error/empty views. `IPTVModel` holds the sign-in state; playback goes
//  through the shared `PlaybackCenter`, so whatever starts here also shows on the car.
//

// SwiftUI for the views; AVKit for `VideoPlayer`.
import SwiftUI
import AVKit

/// The IPTV tab's view model: holds the signed-in account and sign-in progress/errors.
///
/// `@MainActor` keeps all its work on the main thread, which SwiftUI requires for
/// changes to `@Published` values.
@MainActor
final class IPTVModel: ObservableObject {
    /// The one instance shared by the IPTV tab, the Settings tab and the car screen, so
    /// all three see the same login. (Tests create their own instances.)
    static let shared = IPTVModel()

    /// The signed-in account, or `nil` when signed out. Loaded from the Keychain at
    /// launch so the user stays signed in between app runs.
    @Published private(set) var account: XtreamAccount? = CredentialStore.load()
    /// `true` while a sign-in request is in flight (shows a spinner, disables the button).
    @Published private(set) var isSigningIn = false
    /// The last sign-in error to show under the form, or `nil` for none.
    @Published var errorMessage: String?

    /// Validates the form input, checks it with the server, and saves it on success.
    /// - Parameters: the raw server, username and password from the login form.
    /// - Side effects: on success saves to the Keychain and sets `account` (which swaps
    ///   the UI to the home screen); on failure sets `errorMessage`.
    func signIn(server: String, username: String, password: String) async {
        // Clear any old error from a previous attempt.
        errorMessage = nil
        // Fix up the server text; stop early if it's not a usable URL.
        guard let url = XtreamAccount.normalizedServerURL(server) else {
            errorMessage = XtreamError.invalidServerURL.errorDescription
            return
        }
        // Trim spaces from the username (a common autofill/paste issue). The password
        // is kept exactly as typed, since spaces could be part of it.
        let candidate = XtreamAccount(serverURL: url,
                                      username: username.trimmingCharacters(in: .whitespaces),
                                      password: password)
        isSigningIn = true
        // `defer` guarantees the spinner stops however this function exits.
        defer { isSigningIn = false }
        do {
            // Only keep the login if the server accepts it.
            try await XtreamClient(account: candidate).authenticate()
            CredentialStore.save(candidate)
            account = candidate
        } catch {
            // XtreamError supplies friendly text through localizedDescription.
            errorMessage = error.localizedDescription
        }
    }

    /// Signs out: stops any playback, deletes the Keychain login, and returns to the form.
    func signOut() {
        PlaybackCenter.shared.stop()
        CredentialStore.delete()
        account = nil
        // Suggestions were matched against this account's catalog.
        SuggestionsStore.shared.clear()
    }
}

/// The root of the IPTV tab. Shows the login form or the home screen, plus a
/// "now playing" bar and the player sheet whenever something is playing.
struct IPTVRootView: View {
    /// The shared view model (also used by Settings and the car screen).
    @ObservedObject private var model = IPTVModel.shared
    /// The shared player state, observed so the now-playing bar appears and disappears.
    @ObservedObject private var playback = PlaybackCenter.shared
    /// Whether the full-screen player sheet is open.
    @State private var showPlayer = false

    /// The view's content.
    var body: some View {
        NavigationStack {
            // Signed in: browse. Signed out: show the login form.
            if let account = model.account {
                IPTVHomeView(account: account)
            } else {
                XtreamLoginView(model: model)
            }
        }
        // Pin the now-playing bar above the bottom edge while anything is loaded,
        // so list content scrolls above it rather than under it.
        .safeAreaInset(edge: .bottom) {
            if playback.state != .idle {
                NowPlayingBar(state: playback.state, onOpen: { showPlayer = true }, onStop: { playback.stop() })
            }
        }
        // Tapping the bar opens the player as a sheet.
        .sheet(isPresented: $showPlayer) { PlayerSheet() }
    }
}

// MARK: - Login

/// The sign-in form: server URL, username and password, plus a Sign In button.
struct XtreamLoginView: View {
    /// The shared view model that performs the sign-in.
    @ObservedObject var model: IPTVModel
    /// Text typed into the server field.
    @State private var server = ""
    /// Text typed into the username field.
    @State private var username = ""
    /// Text typed into the password field.
    @State private var password = ""
    /// Whether the password is shown as plain text (eye button).
    @State private var showPassword = false
    /// Which field has keyboard focus, used to move to the next field on Return.
    @FocusState private var focus: Field?

    /// The form's focusable fields.
    private enum Field { case server, username, password }

    /// `true` when all fields are filled and no sign-in is already running.
    /// Disables the button and blocks the keyboard "Go" key otherwise.
    private var canSubmit: Bool {
        !server.trimmingCharacters(in: .whitespaces).isEmpty
            && !username.trimmingCharacters(in: .whitespaces).isEmpty
            && !password.isEmpty && !model.isSigningIn
    }

    /// The view's content.
    var body: some View {
        Form {
            // Server URL field. URL keyboard, no auto-capitalization or autocorrect,
            // because those would corrupt a web address.
            Section {
                TextField("Server URL", text: $server, prompt: Text("http://example.com:8080"))
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .server)
                    .submitLabel(.next)
                    .onSubmit { focus = .username }
                    // Identifiers let UI tests find this field.
                    .accessibilityIdentifier("serverField")
            } header: {
                Text("Server")
            } footer: {
                Text("From your IPTV provider. Include the port if they gave you one.")
            }

            Section("Account") {
                // Username field; `.username` content type lets iOS offer saved logins.
                TextField("Username", text: $username)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .username)
                    .submitLabel(.next)
                    .onSubmit { focus = .password }
                    .accessibilityIdentifier("usernameField")
                HStack {
                    // Swap between a plain and a secure field depending on the eye toggle.
                    // Both bind to the same `password`, so the text is kept.
                    Group {
                        if showPassword {
                            TextField("Password", text: $password)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        } else {
                            SecureField("Password", text: $password)
                        }
                    }
                    // These modifiers apply to whichever field is showing. "Go" submits.
                    .textContentType(.password)
                    .focused($focus, equals: .password)
                    .submitLabel(.go)
                    .onSubmit(submit)
                    .accessibilityIdentifier("passwordField")

                    // Show/hide password button. Borderless so tapping it doesn't
                    // trigger the whole form row.
                    Button { showPassword.toggle() } label: {
                        Image(systemName: showPassword ? "eye.slash" : "eye").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(showPassword ? "Hide password" : "Show password")
                }
            }

            // Sign-in error, if any, in red.
            if let error = model.errorMessage {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("loginError")
                }
            }

            // Centred Sign In button; shows a spinner while signing in.
            Section {
                Button(action: submit) {
                    HStack {
                        Spacer()
                        if model.isSigningIn { ProgressView() } else { Text("Sign In").bold() }
                        Spacer()
                    }
                }
                .disabled(!canSubmit)
                .accessibilityIdentifier("signInButton")
            } footer: {
                Text("Your password is stored in the iOS Keychain on this iPhone only.")
            }
        }
        .navigationTitle("IPTV")
    }

    /// Starts sign-in from the button or the keyboard's Go key.
    private func submit() {
        // The Go key bypasses `.disabled`, so check again here.
        guard canSubmit else { return }
        // Dismiss the keyboard.
        focus = nil
        // `signIn` is async; run it in a Task so this synchronous action can return.
        Task { await model.signIn(server: server, username: username, password: password) }
    }
}

// MARK: - Browsing

/// The signed-in home screen: links to Live TV and Movies, plus account info and sign-out.
struct IPTVHomeView: View {
    /// The signed-in account to browse with.
    let account: XtreamAccount
    /// Observed so the For You row reflects the Trakt sign-in state.
    @ObservedObject private var trakt = TraktAccount.shared

    /// The view's content.
    var body: some View {
        // One lightweight client for this account, passed down to child screens.
        let client = XtreamClient(account: account)
        List {
            // Trakt suggestions that the provider actually has. Signing in to Trakt lives
            // in Settings, so without it this row just says so.
            Section {
                if trakt.isSignedIn {
                    NavigationLink {
                        ForYouView(account: account)
                    } label: {
                        Label("For You", systemImage: "sparkles")
                    }
                    .accessibilityIdentifier("forYouLink")
                } else {
                    Label("Sign in to Trakt in Settings to get suggestions", systemImage: "sparkles")
                        .foregroundStyle(.secondary)
                }
            }
            // One row per section (Live TV, Movies, Series), each opening its category list.
            Section {
                ForEach(XtreamSection.allCases) { section in
                    NavigationLink {
                        CategoriesView(client: client, section: section)
                    } label: {
                        Label(section.title, systemImage: section.systemImage)
                    }
                    .accessibilityIdentifier("section-\(section.rawValue)")
                }
            }
        }
        .navigationTitle("IPTV")
    }
}

/// The three states of a screen that loads data from the server.
/// Generic over the loaded value (a list of categories or streams).
private enum LoadState<Value> {
    /// Request in progress (also the starting state).
    case loading
    /// Data arrived.
    case loaded(Value)
    /// The request failed; carries the message to show.
    case failed(String)
}

/// Lists the categories of one section, with an "All" row at the top.
struct CategoriesView: View {
    /// Client used to fetch categories.
    let client: XtreamClient
    /// Which section (Live TV or Movies) to show.
    let section: XtreamSection
    /// Loading / loaded / failed state of the category list.
    @State private var state: LoadState<[XtreamCategory]> = .loading

    /// The view's content.
    var body: some View {
        Group {
            switch state {
            case .loading:
                // Full-screen spinner while the list loads.
                ProgressView("Loading \(section.title)…").frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                // Error with a Try Again button that reloads.
                ErrorStateView(message: message) { Task { await load() } }
            case .loaded(let categories):
                List {
                    // "All" row: streams with no category filter.
                    NavigationLink {
                        StreamsView(client: client, section: section, category: nil)
                    } label: {
                        Label("All \(section.title)", systemImage: "square.grid.2x2")
                    }
                    // One row per category.
                    ForEach(categories) { category in
                        NavigationLink(category.name) {
                            StreamsView(client: client, section: section, category: category)
                        }
                    }
                }
                // Pull to refresh.
                .refreshable { await load() }
            }
        }
        .navigationTitle(section.title)
        // Load once when the view first appears. The `.loading` check stops a reload
        // every time the user navigates back to this screen.
        .task { if case .loading = state { await load() } }
    }

    /// Fetches the categories and stores the result or the error message.
    private func load() async {
        do { state = .loaded(try await client.categories(section)) }
        catch { state = .failed(error.localizedDescription) }
    }
}

/// Lists the channels or movies in one category (or all of them), with search.
/// Tapping a row starts playback.
struct StreamsView: View {
    /// Client used to fetch streams and build playback URLs.
    let client: XtreamClient
    /// Which section (Live TV or Movies).
    let section: XtreamSection
    /// The category to filter by, or `nil` for all streams.
    let category: XtreamCategory?
    /// Loading / loaded / failed state of the stream list.
    @State private var state: LoadState<[XtreamStream]> = .loading
    /// Search text; filtering is done locally on the loaded list.
    @State private var query = ""
    /// Observed so the "now playing" speaker icon moves when playback changes.
    @ObservedObject private var playback = PlaybackCenter.shared

    /// The view's content.
    var body: some View {
        Group {
            switch state {
            case .loading:
                ProgressView("Loading…").frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                ErrorStateView(message: message) { Task { await load() } }
            // Loaded but empty: a friendly empty state instead of a blank list.
            case .loaded(let streams) where streams.isEmpty:
                EmptyStateView(symbol: section.systemImage, title: "Nothing here",
                               message: "This category has no \(itemNoun).")
            case .loaded(let streams):
                // Case-insensitive, locale-aware name filter; empty search shows everything.
                let matches = query.isEmpty ? streams : streams.filter { $0.name.localizedCaseInsensitiveContains(query) }
                List {
                    // Tell the user when the search matches nothing.
                    if matches.isEmpty {
                        Text("No results for “\(query)”").foregroundStyle(.secondary)
                    }
                    // One tappable row per stream; mark the one currently playing.
                    // A series opens its seasons and episodes instead of playing.
                    ForEach(matches) { stream in
                        if section == .series {
                            NavigationLink {
                                SeriesView(client: client, series: stream)
                            } label: {
                                StreamRowLabel(stream: stream, section: section, isCurrent: false)
                            }
                            .accessibilityIdentifier("stream-\(stream.id)")
                        } else {
                            StreamRow(stream: stream, section: section,
                                      isCurrent: playback.currentStreamID == stream.id) { play(stream, in: matches) }
                        }
                    }
                }
                .searchable(text: $query, prompt: "Search \(itemNoun)")
                .refreshable { await load() }
            }
        }
        // Title is the category name, or "All Live TV" / "All Movies".
        .navigationTitle(category?.name ?? "All \(section.title)")
        // Load once on first appearance (see CategoriesView for why).
        .task { if case .loading = state { await load() } }
    }

    /// Fetches the streams for this category and stores the result or error.
    private func load() async {
        do { state = .loaded(try await client.streams(section, categoryID: category?.id)) }
        catch { state = .failed(error.localizedDescription) }
    }

    /// Plural noun for this section's items, used in the empty state and search prompt.
    private var itemNoun: String {
        switch section {
        case .live: return "channels"
        case .vod: return "movies"
        case .series: return "series"
        }
    }

    /// Starts playing a stream on the shared player (phone and car). The visible list
    /// becomes the queue, so next/previous move through the same channels or movies.
    private func play(_ stream: XtreamStream, in list: [XtreamStream]) {
        // Small haptic tap to confirm the selection.
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let items = list.map { client.playable($0, in: section) }
        PlaybackCenter.shared.play(items, startAt: list.firstIndex(of: stream) ?? 0)
    }
}

/// A series' seasons and episodes. Tapping an episode plays it; the queue is every
/// episode in order, so "next" continues into the following season.
struct SeriesView: View {
    /// Client for the signed-in account.
    let client: XtreamClient
    /// The series being shown.
    let series: XtreamStream
    /// Loading / loaded seasons / error.
    @State private var state: LoadState<[XtreamSeason]> = .loading
    /// Observed so the playing episode gets the speaker icon.
    @ObservedObject private var playback = PlaybackCenter.shared

    /// The view's content.
    var body: some View {
        Group {
            switch state {
            case .loading:
                ProgressView("Loading episodes…").frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                ErrorStateView(message: message) { Task { await load() } }
            case .loaded(let seasons) where seasons.isEmpty:
                EmptyStateView(symbol: "rectangle.stack", title: "No episodes yet",
                               message: "Your provider hasn't added episodes for this series.")
            case .loaded(let seasons):
                let all = seasons.flatMap(\.episodes)
                List {
                    ForEach(seasons) { season in
                        Section(season.title) {
                            ForEach(season.episodes) { episode in
                                EpisodeRow(episode: episode, isCurrent: playback.currentStreamID == episode.id) {
                                    play(episode, in: all)
                                }
                            }
                        }
                    }
                }
                .refreshable { await load() }
            }
        }
        .navigationTitle(series.name)
        .task { if case .loading = state { await load() } }
    }

    /// Fetches the seasons and stores the result or error.
    private func load() async {
        do { state = .loaded(try await client.seriesInfo(seriesID: series.id)) }
        catch { state = .failed(error.localizedDescription) }
    }

    /// Plays an episode with every episode of the series as the queue.
    private func play(_ episode: XtreamEpisode, in all: [XtreamEpisode]) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let items = all.map { client.playable($0, seriesName: series.name) }
        PlaybackCenter.shared.play(items, startAt: all.firstIndex(of: episode) ?? 0)
    }
}

/// One episode row: number, title, "may not play" warning and now-playing icon.
struct EpisodeRow: View {
    /// The episode shown.
    let episode: XtreamEpisode
    /// `true` if this episode is the one loaded in the player.
    let isCurrent: Bool
    /// Called when tapped (starts playback).
    let action: () -> Void

    /// The view's content.
    var body: some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(episode.number). \(episode.title)").foregroundStyle(.primary)
                    if !episode.isNativelyPlayable {
                        Text("\((episode.containerExtension ?? "").uppercased()) · may not play")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
                Spacer()
                if isCurrent {
                    Image(systemName: "speaker.wave.2.fill")
                        .foregroundStyle(Color.accentColor)
                        .accessibilityLabel("Now playing")
                }
            }
        }
        .accessibilityIdentifier("episode-\(episode.id)")
    }
}

/// One row in the stream list: icon, name, optional "may not play" warning, and a
/// speaker icon if it's the stream now playing.
struct StreamRow: View {
    /// The channel or movie this row shows.
    let stream: XtreamStream
    /// Its section, used for the placeholder icon.
    let section: XtreamSection
    /// `true` if this stream is the one currently loaded in the player.
    let isCurrent: Bool
    /// Called when the row is tapped (starts playback).
    let action: () -> Void

    /// The view's content.
    var body: some View {
        Button(action: action) {
            StreamRowLabel(stream: stream, section: section, isCurrent: isCurrent)
        }
        .accessibilityIdentifier("stream-\(stream.id)")
    }
}

/// The inside of a stream row, shared by playable rows (buttons) and series rows
/// (navigation links).
struct StreamRowLabel: View {
    /// The channel, movie or series shown.
    let stream: XtreamStream
    /// Its section, used for the placeholder icon.
    let section: XtreamSection
    /// `true` if this stream is the one currently loaded in the player.
    let isCurrent: Bool

    /// The view's content.
    var body: some View {
        HStack(spacing: 12) {
            // Download the logo; show the section's symbol while loading or if it fails.
            AsyncImage(url: stream.iconURL) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFit()
                } else {
                    Image(systemName: section.systemImage).font(.title3).foregroundStyle(.secondary)
                }
            }
            .frame(width: 44, height: 44)
            // Decorative only; VoiceOver reads the name instead.
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(stream.name).foregroundStyle(.primary).lineLimit(2)
                // Warn up front about formats AVPlayer can't play (e.g. MKV).
                if !stream.isNativelyPlayable {
                    Text("\((stream.containerExtension ?? "").uppercased()) · may not play")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            Spacer()
            // Speaker icon marks the stream that's playing now.
            if isCurrent {
                Image(systemName: "speaker.wave.2.fill")
                    .foregroundStyle(Color.accentColor)
                    .accessibilityLabel("Now playing")
            }
        }
    }
}

// MARK: - Playback

/// The compact bar at the bottom of the IPTV tab showing what's playing, with a Stop
/// button. Tapping the bar opens the full player.
struct NowPlayingBar: View {
    /// The current playback state to display.
    let state: PlaybackState
    /// Called when the bar is tapped (opens the player sheet).
    let onOpen: () -> Void
    /// Called when Stop is tapped.
    let onStop: () -> Void

    /// The view's content.
    var body: some View {
        HStack(spacing: 12) {
            // Status icon: spinner while loading, TV when playing, warning on failure.
            Group {
                switch state {
                case .loading: ProgressView()
                case .playing: Image(systemName: "play.tv.fill").foregroundStyle(Color.accentColor)
                case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                case .idle: EmptyView()
                }
            }
            // Fixed width so the text doesn't shift when the icon changes.
            .frame(width: 28)

            // Title plus a one-line status/explanation.
            VStack(alignment: .leading, spacing: 2) {
                Text(state.title ?? "").font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 8)
            // Stop button with a 44x44 point hit area, Apple's minimum touch target.
            Button(action: onStop) {
                Image(systemName: "stop.fill").font(.title3).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Stop")
            .accessibilityIdentifier("stopButton")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        // Translucent material background with a hairline divider on top.
        .background(.regularMaterial)
        .overlay(alignment: .top) { Divider() }
        // Make the whole bar (including empty space) tappable.
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        // Accessibility: keep child elements (like Stop) reachable and add an
        // "Open player" action, since a tap gesture alone isn't exposed to VoiceOver.
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Open player", onOpen)
        .accessibilityIdentifier("nowPlayingBar")
    }

    /// The second line of text for each state.
    private var subtitle: String {
        switch state {
        case .idle: return ""
        case .loading: return "Loading…"
        // Reminds the user the car screen shows the video too, but only when parked.
        case .playing: return "Playing · also on your car screen when parked"
        case .failed(_, let message): return message
        }
    }
}

/// The full player shown as a sheet on the phone, using the shared AVPlayer.
struct PlayerSheet: View {
    /// The shared player and its state.
    @ObservedObject private var playback = PlaybackCenter.shared
    /// Closes this sheet.
    @Environment(\.dismiss) private var dismiss

    /// The view's content.
    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                // System video player with standard controls, fixed to a 16:9 frame.
                VideoPlayer(player: playback.player).aspectRatio(16 / 9, contentMode: .fit)
                // Show the failure reason under the video if playback failed.
                if case .failed(_, let message) = playback.state {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .padding(.horizontal)
                }
                // Push the content to the top.
                Spacer()
            }
            .navigationTitle(playback.state.title ?? "Player")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // "Done" just closes the sheet; playback continues (the bar remains).
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                // "Stop" ends playback entirely.
                ToolbarItem(placement: .destructiveAction) {
                    Button("Stop", role: .destructive) { playback.stop() }
                }
            }
            // Close automatically once playback stops (from here or anywhere else),
            // so the user isn't left looking at an empty player.
            .onChange(of: playback.state) { state in if state == .idle { dismiss() } }
        }
    }
}

// MARK: - Shared states

/// Full-screen error message with a Try Again button, used when a list fails to load.
struct ErrorStateView: View {
    /// The error text to display.
    let message: String
    /// Called when Try Again is tapped.
    let retry: () -> Void

    /// The view's content.
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "wifi.exclamationmark").font(.largeTitle).foregroundStyle(.secondary)
            Text("Couldn't load").font(.headline)
            Text(message).multilineTextAlignment(.center).foregroundStyle(.secondary)
            Button("Try Again", action: retry).buttonStyle(.borderedProminent)
        }
        .padding()
        // Fill the available space so the content is centred.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Full-screen "nothing here" message, used when a list loads with no items.
struct EmptyStateView: View {
    /// SF Symbol name for the icon.
    let symbol: String
    /// Headline text.
    let title: String
    /// Explanation text.
    let message: String

    /// The view's content.
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol).font(.largeTitle).foregroundStyle(.secondary)
            Text(title).font(.headline)
            Text(message).multilineTextAlignment(.center).foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
