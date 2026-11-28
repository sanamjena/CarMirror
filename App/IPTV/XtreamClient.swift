//
//  XtreamClient.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  The networking layer for Xtream Codes IPTV providers. It defines the account and data
//  models (categories, streams), turns server errors into friendly messages, calls the
//  provider's `player_api.php` endpoint to sign in and list channels and movies, and
//  builds the URLs that AVPlayer streams from. Used by the IPTV screens in IPTVViews.swift.
//

// Foundation supplies URL, URLSession, URLComponents and JSON decoding.
import Foundation

/// Credentials for an Xtream Codes–compatible IPTV provider.
///
/// `Codable` so it can be saved as JSON in the Keychain (see `CredentialStore`);
/// `Equatable` so SwiftUI can tell when the account changes.
struct XtreamAccount: Codable, Equatable {
    /// Base server address, e.g. `http://example.com:8080` (no trailing slash).
    var serverURL: URL
    /// The provider's username.
    var username: String
    /// The provider's password (only ever stored in the Keychain).
    var password: String

    /// Accepts "host:port", "http://host:port/", ".../player_api.php", etc.
    /// Cleans up what the user typed into the base URL the client expects.
    /// - Parameter raw: the server text from the login form.
    /// - Returns: a URL with a scheme and host, or `nil` if it can't be made valid.
    static func normalizedServerURL(_ raw: String) -> URL? {
        // Drop accidental spaces/newlines from copy-paste.
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Providers often give "host:port" with no scheme; default to http, which most
        // Xtream servers use.
        if !s.lowercased().hasPrefix("http://") && !s.lowercased().hasPrefix("https://") { s = "http://" + s }
        // Some users paste the full API URL; strip it because the client adds it back.
        if s.hasSuffix("/player_api.php") { s.removeLast("/player_api.php".count) }
        // Remove trailing slashes so joining paths later doesn't produce "//".
        while s.hasSuffix("/") { s.removeLast() }
        // Reject anything that doesn't parse or has no host name.
        guard let url = URL(string: s), url.host != nil else { return nil }
        return url
    }
}

/// Everything that can go wrong talking to an Xtream server.
///
/// `LocalizedError` provides `errorDescription`, so `error.localizedDescription`
/// shows these friendly texts directly in the UI.
enum XtreamError: LocalizedError, Equatable {
    /// The server text couldn't be turned into a valid URL.
    case invalidServerURL
    /// The server answered but refused the login; carries the message to show.
    case authFailed(String)
    /// The server replied with a non-2xx HTTP status code.
    case http(Int)
    /// The reply wasn't the JSON we expected.
    case badResponse
    /// A transport-level failure (offline, timeout, DNS, TLS...), keeping the URLError code.
    case network(URLError.Code)

    /// A plain-English message for each error, telling the user what to try next.
    var errorDescription: String? {
        switch self {
        case .invalidServerURL: return "That server URL doesn't look right."
        case .authFailed(let msg): return msg
        // 401/403 mean the credentials were rejected at the HTTP level.
        case .http(401), .http(403): return "The server rejected your username or password."
        case .http(let code): return "The server returned an error (HTTP \(code)). Try again later."
        case .badResponse: return "The server sent a response CarMirror couldn't read."
        case .network(let code):
            // Group the common URLError codes into a few actionable messages.
            switch code {
            case .notConnectedToInternet, .networkConnectionLost:
                return "You're offline. Check your internet connection."
            case .timedOut:
                return "The server took too long to respond. Try again."
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                return "Can't reach the server. Check the URL and port."
            // TLS/certificate problems: many IPTV servers have no valid HTTPS
            // certificate, so suggest plain http.
            case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
                 .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot:
                return "Secure connection failed. Try http:// instead of https://."
            default:
                return "Network error. Check the server URL and try again."
            }
        }
    }
}

/// The two kinds of content the app browses: live TV channels and movies (VOD).
///
/// `CaseIterable` lets the home screen loop over all sections; `Identifiable` and
/// `Hashable` let SwiftUI use it in lists and navigation.
enum XtreamSection: String, CaseIterable, Identifiable, Hashable {
    /// Live TV channels, and VOD (video on demand) movies.
    case live, vod
    /// Stable identity for SwiftUI (`"live"` or `"vod"`).
    var id: String { rawValue }
    /// Label shown in the UI.
    var title: String { self == .live ? "Live TV" : "Movies" }
    /// SF Symbol name used as the section icon and placeholder artwork.
    var systemImage: String { self == .live ? "tv" : "film" }
    /// The `player_api.php` action that lists this section's categories.
    /// `fileprivate` because only XtreamClient needs the raw API names.
    fileprivate var categoriesAction: String { self == .live ? "get_live_categories" : "get_vod_categories" }
    /// The `player_api.php` action that lists this section's streams (channels or movies).
    fileprivate var streamsAction: String { self == .live ? "get_live_streams" : "get_vod_streams" }
}

/// A category (genre/group) of channels or movies, e.g. "News" or "Sports".
struct XtreamCategory: Decodable, Identifiable, Hashable {
    /// The server's `category_id`, used to request that category's streams.
    let id: String
    /// The display name (`category_name`).
    let name: String

    /// Memberwise initializer for building categories in code (e.g. tests and previews),
    /// needed because defining `init(from:)` below hides the automatic one.
    init(id: String, name: String) { self.id = id; self.name = name }

    /// The JSON keys we read; snake_case to match the Xtream API exactly.
    private enum CodingKeys: String, CodingKey { case category_id, category_name }
    /// Custom decoding that tolerates mixed types (the ID may be a string or a number)
    /// and missing values, instead of failing the whole list.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lossyString(forKey: .category_id) ?? ""
        name = c.lossyString(forKey: .category_name) ?? "Untitled"
    }
}

/// One playable item: a live channel or a movie.
struct XtreamStream: Decodable, Identifiable, Hashable {
    /// The server's `stream_id`, used to build the playback URL.
    let id: String
    /// Display name of the channel or movie.
    let name: String
    /// Logo/poster URL, or `nil` if the server sent none.
    let iconURL: URL?
    /// File type for movies (e.g. "mp4", "mkv"); usually absent for live channels.
    let containerExtension: String?

    /// AVPlayer can't play mkv/avi/etc. Live streams are always requested as HLS.
    /// `true` when there's no extension (assume playable) or it's one AVPlayer supports.
    /// The UI shows a "may not play" warning when this is `false`.
    var isNativelyPlayable: Bool {
        guard let ext = containerExtension?.lowercased(), !ext.isEmpty else { return true }
        return ["mp4", "m4v", "mov", "m3u8"].contains(ext)
    }

    /// The JSON keys we read, matching the Xtream API names.
    private enum CodingKeys: String, CodingKey { case stream_id, name, stream_icon, container_extension }
    /// Custom, forgiving decoding so one odd entry doesn't break the whole list.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // If the ID is missing, use a random UUID so SwiftUI still has a unique identity
        // for the row (such a stream likely won't play, but the list still loads).
        id = c.lossyString(forKey: .stream_id) ?? UUID().uuidString
        name = c.lossyString(forKey: .name) ?? "Untitled"
        // Servers send "" or null for "no icon"; treat both as no URL.
        iconURL = c.lossyString(forKey: .stream_icon).flatMap { $0.isEmpty ? nil : URL(string: $0) }
        containerExtension = c.lossyString(forKey: .container_extension)
    }
}

/// Minimal client for the Xtream Codes `player_api.php` API.
///
/// A lightweight value type: create one per account. All network calls are `async`
/// and throw `XtreamError`.
struct XtreamClient {
    /// The login used for every request.
    let account: XtreamAccount
    /// The URLSession used for requests; overridable so tests can inject a mock.
    var session: URLSession = XtreamClient.defaultSession

    /// Replaced by a mock session in UI tests (see MockXtreamServer.swift).
    static var defaultSession: URLSession = .shared

    /// Checks the login against the server.
    /// - Throws: `XtreamError.authFailed` for a wrong login or inactive account, or
    ///   any network/HTTP error from `request`.
    func authenticate() async throws {
        /// The `user_info` object in the login reply. Fields are decoded lossily because
        /// servers send `auth` as either `1` or `"1"`.
        struct UserInfo: Decodable {
            /// "1" when the login is accepted, "0" otherwise.
            let auth: String?
            /// Account status such as "Active", "Expired" or "Banned".
            let status: String?
            /// Optional server-supplied explanation.
            let message: String?
            /// The keys read from `user_info`.
            private enum CodingKeys: String, CodingKey { case auth, status, message }
            /// Lossy decoding: accepts strings or numbers for each field.
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                auth = c.lossyString(forKey: .auth)
                status = c.lossyString(forKey: .status)
                message = c.lossyString(forKey: .message)
            }
        }
        /// The top level of the login reply; only `user_info` is needed.
        struct AuthResponse: Decodable { let user_info: UserInfo? }

        // No `action` parameter = the login call. It returns `user_info` (auth flag,
        // status, expiry...) and `server_info`.
        let data = try await request(action: nil)
        // Not JSON or no `user_info`: probably the wrong server or a bad login page.
        guard let info = (try? JSONDecoder().decode(AuthResponse.self, from: data))?.user_info else {
            throw XtreamError.authFailed("Wrong server, username or password.")
        }
        // Xtream servers return HTTP 200 even for a wrong password; `auth` tells the truth.
        guard info.auth == "1" else {
            throw XtreamError.authFailed(info.message ?? "Wrong username or password.")
        }
        // The login can be valid but the subscription expired or disabled.
        if let status = info.status, status.lowercased() != "active" {
            throw XtreamError.authFailed("Account status: \(status).")
        }
    }

    /// Lists the categories in a section.
    /// `get_live_categories` / `get_vod_categories` return a JSON array of
    /// `{category_id, category_name, parent_id}` objects.
    func categories(_ section: XtreamSection) async throws -> [XtreamCategory] {
        try decode([XtreamCategory].self, from: try await request(action: section.categoriesAction))
    }

    /// Lists the channels or movies in a section, optionally limited to one category.
    /// `get_live_streams` / `get_vod_streams` return a JSON array of stream objects
    /// (`stream_id`, `name`, `stream_icon`, and for movies `container_extension`).
    /// - Parameter categoryID: a category to filter by, or `nil` for everything.
    func streams(_ section: XtreamSection, categoryID: String?) async throws -> [XtreamStream] {
        // Only add `category_id` when filtering; omitting it asks for all streams.
        let extra = categoryID.map { [URLQueryItem(name: "category_id", value: $0)] } ?? []
        return try decode([XtreamStream].self, from: try await request(action: section.streamsAction, extra: extra))
    }

    /// Live streams use HLS (.m3u8) so AVPlayer can play them. Movies use the file's container;
    /// AVPlayer handles mp4/m4v/mov but not mkv/avi.
    /// The Xtream format is `<server>/<live|movie>/<username>/<password>/<id>.<ext>`.
    /// - Returns: the stream URL, or the server URL as a fallback if it can't be built.
    func playbackURL(for stream: XtreamStream, in section: XtreamSection) -> URL {
        let kind = section == .live ? "live" : "movie"
        // Movies with no stated extension default to mp4.
        let ext = section == .live ? "m3u8" : (stream.containerExtension ?? "mp4")
        // Credentials sit inside the path, so each piece must be percent-encoded; a
        // password containing "/" or "#" would otherwise break the URL.
        let path = [kind, Self.encode(account.username), Self.encode(account.password),
                    "\(Self.encode(stream.id)).\(ext)"].joined(separator: "/")
        return URL(string: account.serverURL.absoluteString + "/" + path) ?? account.serverURL
    }

    /// Percent-encodes one path segment, including "/", "?" and "#" that may appear in passwords.
    /// `urlPathAllowed` normally lets those through (and ";"), so they are removed from
    /// the allowed set to force encoding.
    private static func encode(_ segment: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#;")
        return segment.addingPercentEncoding(withAllowedCharacters: allowed) ?? segment
    }

    /// Sends one GET to `<server>/player_api.php?username=…&password=…[&action=…]`.
    /// - Parameters:
    ///   - action: the API action, or `nil` for the login call.
    ///   - extra: additional query items such as `category_id`.
    /// - Returns: the raw response body.
    /// - Throws: `.invalidServerURL`, `.network` for transport errors, `.http` for non-2xx.
    private func request(action: String?, extra: [URLQueryItem] = []) async throws -> Data {
        guard var comps = URLComponents(url: account.serverURL.appendingPathComponent("player_api.php"),
                                        resolvingAgainstBaseURL: false) else { throw XtreamError.invalidServerURL }
        // The Xtream API takes credentials as query parameters; URLComponents
        // percent-encodes the values for us.
        var items = [URLQueryItem(name: "username", value: account.username),
                     URLQueryItem(name: "password", value: account.password)]
        if let action { items.append(URLQueryItem(name: "action", value: action)) }
        comps.queryItems = items + extra
        guard let url = comps.url else { throw XtreamError.invalidServerURL }

        // 30-second timeout: IPTV servers can be slow, especially for big VOD lists.
        var req = URLRequest(url: url, timeoutInterval: 30)
        // Identify the app to the server with a simple, generic User-Agent.
        req.setValue("CarMirror", forHTTPHeaderField: "User-Agent")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch let error as URLError {
            // Map transport errors to our type so the UI can show a friendly message.
            throw XtreamError.network(error.code)
        }
        // Any non-2xx status (e.g. 401, 404, 500) is an error.
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw XtreamError.http(http.statusCode)
        }
        return data
    }

    /// Decodes JSON into `T`, turning any decoding error into `XtreamError.badResponse`
    /// so the UI shows one clear message instead of a technical decoding error.
    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) } catch { throw XtreamError.badResponse }
    }
}

/// Helpers shared by the Xtream model decoders above.
extension KeyedDecodingContainer {
    /// Xtream servers mix strings, ints and nulls for the same field; accept any.
    /// Tries String, then Int, then Double (truncated to a whole number, e.g. 101.0 -> "101").
    /// - Returns: the value as a string, or `nil` if missing, null or another type.
    ///   It never throws, so one odd field can't fail decoding the whole list.
    func lossyString(forKey key: Key) -> String? {
        if let s = try? decode(String.self, forKey: key) { return s }
        if let i = try? decode(Int.self, forKey: key) { return String(i) }
        if let d = try? decode(Double.self, forKey: key) { return String(Int(d)) }
        return nil
    }
}
