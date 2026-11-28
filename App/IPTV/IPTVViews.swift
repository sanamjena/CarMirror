import SwiftUI
import AVKit

@MainActor
final class IPTVModel: ObservableObject {
    @Published private(set) var account: XtreamAccount? = CredentialStore.load()
    @Published private(set) var isSigningIn = false
    @Published var errorMessage: String?

    func signIn(server: String, username: String, password: String) async {
        errorMessage = nil
        guard let url = XtreamAccount.normalizedServerURL(server) else {
            errorMessage = XtreamError.invalidServerURL.errorDescription
            return
        }
        let candidate = XtreamAccount(serverURL: url,
                                      username: username.trimmingCharacters(in: .whitespaces),
                                      password: password)
        isSigningIn = true
        defer { isSigningIn = false }
        do {
            try await XtreamClient(account: candidate).authenticate()
            CredentialStore.save(candidate)
            account = candidate
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func signOut() {
        PlaybackCenter.shared.stop()
        CredentialStore.delete()
        account = nil
    }
}

struct IPTVRootView: View {
    @StateObject private var model = IPTVModel()
    @ObservedObject private var playback = PlaybackCenter.shared
    @State private var showPlayer = false

    var body: some View {
        NavigationStack {
            if let account = model.account {
                IPTVHomeView(model: model, account: account)
            } else {
                XtreamLoginView(model: model)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if playback.state != .idle {
                NowPlayingBar(state: playback.state, onOpen: { showPlayer = true }, onStop: { playback.stop() })
            }
        }
        .sheet(isPresented: $showPlayer) { PlayerSheet() }
    }
}

// MARK: - Login

struct XtreamLoginView: View {
    @ObservedObject var model: IPTVModel
    @State private var server = ""
    @State private var username = ""
    @State private var password = ""
    @State private var showPassword = false
    @FocusState private var focus: Field?

    private enum Field { case server, username, password }

    private var canSubmit: Bool {
        !server.trimmingCharacters(in: .whitespaces).isEmpty
            && !username.trimmingCharacters(in: .whitespaces).isEmpty
            && !password.isEmpty && !model.isSigningIn
    }

    var body: some View {
        Form {
            Section {
                TextField("Server URL", text: $server, prompt: Text("http://example.com:8080"))
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .server)
                    .submitLabel(.next)
                    .onSubmit { focus = .username }
                    .accessibilityIdentifier("serverField")
            } header: {
                Text("Server")
            } footer: {
                Text("From your IPTV provider. Include the port if they gave you one.")
            }

            Section("Account") {
                TextField("Username", text: $username)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .username)
                    .submitLabel(.next)
                    .onSubmit { focus = .password }
                    .accessibilityIdentifier("usernameField")
                HStack {
                    Group {
                        if showPassword {
                            TextField("Password", text: $password)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        } else {
                            SecureField("Password", text: $password)
                        }
                    }
                    .textContentType(.password)
                    .focused($focus, equals: .password)
                    .submitLabel(.go)
                    .onSubmit(submit)
                    .accessibilityIdentifier("passwordField")

                    Button { showPassword.toggle() } label: {
                        Image(systemName: showPassword ? "eye.slash" : "eye").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(showPassword ? "Hide password" : "Show password")
                }
            }

            if let error = model.errorMessage {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("loginError")
                }
            }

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

    private func submit() {
        guard canSubmit else { return }
        focus = nil
        Task { await model.signIn(server: server, username: username, password: password) }
    }
}

// MARK: - Browsing

struct IPTVHomeView: View {
    @ObservedObject var model: IPTVModel
    let account: XtreamAccount
    @State private var confirmSignOut = false

    var body: some View {
        let client = XtreamClient(account: account)
        List {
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
            Section("Account") {
                LabeledContent("Server", value: account.serverURL.host ?? account.serverURL.absoluteString)
                LabeledContent("Username", value: account.username)
                Button("Sign Out", role: .destructive) { confirmSignOut = true }
                    .accessibilityIdentifier("signOutButton")
            }
        }
        .navigationTitle("IPTV")
        .confirmationDialog("Sign out of IPTV?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) { model.signOut() }
                .accessibilityIdentifier("confirmSignOutButton")
        } message: {
            Text("Playback stops and your saved login is removed from this iPhone.")
        }
    }
}

private enum LoadState<Value> {
    case loading
    case loaded(Value)
    case failed(String)
}

struct CategoriesView: View {
    let client: XtreamClient
    let section: XtreamSection
    @State private var state: LoadState<[XtreamCategory]> = .loading

    var body: some View {
        Group {
            switch state {
            case .loading:
                ProgressView("Loading \(section.title)…").frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                ErrorStateView(message: message) { Task { await load() } }
            case .loaded(let categories):
                List {
                    NavigationLink {
                        StreamsView(client: client, section: section, category: nil)
                    } label: {
                        Label("All \(section.title)", systemImage: "square.grid.2x2")
                    }
                    ForEach(categories) { category in
                        NavigationLink(category.name) {
                            StreamsView(client: client, section: section, category: category)
                        }
                    }
                }
                .refreshable { await load() }
            }
        }
        .navigationTitle(section.title)
        .task { if case .loading = state { await load() } }
    }

    private func load() async {
        do { state = .loaded(try await client.categories(section)) }
        catch { state = .failed(error.localizedDescription) }
    }
}

struct StreamsView: View {
    let client: XtreamClient
    let section: XtreamSection
    let category: XtreamCategory?
    @State private var state: LoadState<[XtreamStream]> = .loading
    @State private var query = ""
    @ObservedObject private var playback = PlaybackCenter.shared

    var body: some View {
        Group {
            switch state {
            case .loading:
                ProgressView("Loading…").frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                ErrorStateView(message: message) { Task { await load() } }
            case .loaded(let streams) where streams.isEmpty:
                EmptyStateView(symbol: section.systemImage, title: "Nothing here",
                               message: section == .live ? "This category has no channels." : "This category has no movies.")
            case .loaded(let streams):
                let matches = query.isEmpty ? streams : streams.filter { $0.name.localizedCaseInsensitiveContains(query) }
                List {
                    if matches.isEmpty {
                        Text("No results for “\(query)”").foregroundStyle(.secondary)
                    }
                    ForEach(matches) { stream in
                        StreamRow(stream: stream, section: section,
                                  isCurrent: playback.currentStreamID == stream.id) { play(stream) }
                    }
                }
                .searchable(text: $query, prompt: section == .live ? "Search channels" : "Search movies")
                .refreshable { await load() }
            }
        }
        .navigationTitle(category?.name ?? "All \(section.title)")
        .task { if case .loading = state { await load() } }
    }

    private func load() async {
        do { state = .loaded(try await client.streams(section, categoryID: category?.id)) }
        catch { state = .failed(error.localizedDescription) }
    }

    private func play(_ stream: XtreamStream) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        PlaybackCenter.shared.play(url: client.playbackURL(for: stream, in: section),
                                   title: stream.name, streamID: stream.id)
    }
}

struct StreamRow: View {
    let stream: XtreamStream
    let section: XtreamSection
    let isCurrent: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                AsyncImage(url: stream.iconURL) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFit()
                    } else {
                        Image(systemName: section.systemImage).font(.title3).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(stream.name).foregroundStyle(.primary).lineLimit(2)
                    if !stream.isNativelyPlayable {
                        Text("\((stream.containerExtension ?? "").uppercased()) · may not play")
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
        .accessibilityIdentifier("stream-\(stream.id)")
    }
}

// MARK: - Playback

struct NowPlayingBar: View {
    let state: PlaybackState
    let onOpen: () -> Void
    let onStop: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Group {
                switch state {
                case .loading: ProgressView()
                case .playing: Image(systemName: "play.tv.fill").foregroundStyle(Color.accentColor)
                case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                case .idle: EmptyView()
                }
            }
            .frame(width: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(state.title ?? "").font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 8)
            Button(action: onStop) {
                Image(systemName: "stop.fill").font(.title3).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Stop")
            .accessibilityIdentifier("stopButton")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(.regularMaterial)
        .overlay(alignment: .top) { Divider() }
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Open player", onOpen)
        .accessibilityIdentifier("nowPlayingBar")
    }

    private var subtitle: String {
        switch state {
        case .idle: return ""
        case .loading: return "Loading…"
        case .playing: return "Playing · also on your car screen when parked"
        case .failed(_, let message): return message
        }
    }
}

struct PlayerSheet: View {
    @ObservedObject private var playback = PlaybackCenter.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                VideoPlayer(player: playback.player).aspectRatio(16 / 9, contentMode: .fit)
                if case .failed(_, let message) = playback.state {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .padding(.horizontal)
                }
                Spacer()
            }
            .navigationTitle(playback.state.title ?? "Player")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .destructiveAction) {
                    Button("Stop", role: .destructive) { playback.stop() }
                }
            }
            .onChange(of: playback.state) { state in if state == .idle { dismiss() } }
        }
    }
}

// MARK: - Shared states

struct ErrorStateView: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "wifi.exclamationmark").font(.largeTitle).foregroundStyle(.secondary)
            Text("Couldn't load").font(.headline)
            Text(message).multilineTextAlignment(.center).foregroundStyle(.secondary)
            Button("Try Again", action: retry).buttonStyle(.borderedProminent)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct EmptyStateView: View {
    let symbol: String
    let title: String
    let message: String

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
