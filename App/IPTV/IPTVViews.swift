import SwiftUI
import AVKit

@MainActor
final class IPTVModel: ObservableObject {
    @Published var account: XtreamAccount? = CredentialStore.load()
    @Published var isSigningIn = false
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

    var body: some View {
        NavigationStack {
            Group {
                if let account = model.account {
                    IPTVHomeView(client: XtreamClient(account: account))
                        .toolbar { Button("Sign Out", role: .destructive) { model.signOut() } }
                } else {
                    XtreamLoginView(model: model)
                }
            }
            .navigationTitle("IPTV")
        }
    }
}

struct XtreamLoginView: View {
    @ObservedObject var model: IPTVModel
    @State private var server = ""
    @State private var username = ""
    @State private var password = ""

    var body: some View {
        Form {
            Section {
                TextField("Server URL (e.g. http://example.com:8080)", text: $server)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Username", text: $username)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Password", text: $password)
                    .textContentType(.password)
            } header: {
                Text("Xtream Codes login")
            } footer: {
                Text("Use the details from your IPTV provider. Your password is stored in the iOS Keychain on this device only.")
            }

            if let error = model.errorMessage {
                Section { Text(error).foregroundStyle(.red) }
            }

            Section {
                Button {
                    Task { await model.signIn(server: server, username: username, password: password) }
                } label: {
                    if model.isSigningIn { ProgressView() } else { Text("Sign In") }
                }
                .disabled(server.isEmpty || username.isEmpty || password.isEmpty || model.isSigningIn)
            }
        }
    }
}

struct IPTVHomeView: View {
    let client: XtreamClient
    @ObservedObject private var playback = PlaybackCenter.shared

    var body: some View {
        List {
            if let title = playback.nowPlaying {
                Section("Now playing — also on your car screen when parked") {
                    VideoPlayer(player: playback.player)
                        .frame(height: 210)
                        .listRowInsets(EdgeInsets())
                    HStack {
                        Text(title).lineLimit(1)
                        Spacer()
                        Button("Stop", role: .destructive) { playback.stop() }
                    }
                }
            }
            Section {
                ForEach(XtreamSection.allCases) { section in
                    NavigationLink {
                        CategoriesView(client: client, section: section)
                    } label: {
                        Label(section.title, systemImage: section.systemImage)
                    }
                }
            }
        }
    }
}

struct CategoriesView: View {
    let client: XtreamClient
    let section: XtreamSection
    @State private var categories: [XtreamCategory] = []
    @State private var errorMessage: String?
    @State private var loading = true

    var body: some View {
        List {
            if let errorMessage { Text(errorMessage).foregroundStyle(.red) }
            NavigationLink("All") { StreamsView(client: client, section: section, category: nil) }
            ForEach(categories) { category in
                NavigationLink(category.name) {
                    StreamsView(client: client, section: section, category: category)
                }
            }
        }
        .overlay { if loading { ProgressView() } }
        .navigationTitle(section.title)
        .task {
            do { categories = try await client.categories(section) }
            catch { errorMessage = error.localizedDescription }
            loading = false
        }
    }
}

struct StreamsView: View {
    let client: XtreamClient
    let section: XtreamSection
    let category: XtreamCategory?
    @State private var streams: [XtreamStream] = []
    @State private var query = ""
    @State private var errorMessage: String?
    @State private var loading = true

    private var filtered: [XtreamStream] {
        query.isEmpty ? streams : streams.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List {
            if let errorMessage { Text(errorMessage).foregroundStyle(.red) }
            ForEach(filtered) { stream in
                Button {
                    PlaybackCenter.shared.play(url: client.playbackURL(for: stream, in: section), title: stream.name)
                } label: {
                    HStack(spacing: 12) {
                        AsyncImage(url: stream.iconURL) { image in
                            image.resizable().scaledToFit()
                        } placeholder: {
                            Image(systemName: section.systemImage).foregroundStyle(.secondary)
                        }
                        .frame(width: 44, height: 44)
                        Text(stream.name).foregroundStyle(.primary)
                    }
                }
            }
        }
        .searchable(text: $query)
        .overlay { if loading { ProgressView() } }
        .navigationTitle(category?.name ?? "All")
        .task {
            do { streams = try await client.streams(section, categoryID: category?.id) }
            catch { errorMessage = error.localizedDescription }
            loading = false
        }
    }
}
