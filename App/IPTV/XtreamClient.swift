import Foundation

/// Credentials for an Xtream Codes–compatible IPTV provider.
struct XtreamAccount: Codable, Equatable {
    var serverURL: URL
    var username: String
    var password: String

    /// Accepts "host:port", "http://host:port/", ".../player_api.php", etc.
    static func normalizedServerURL(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.lowercased().hasPrefix("http://") && !s.lowercased().hasPrefix("https://") { s = "http://" + s }
        if s.hasSuffix("/player_api.php") { s.removeLast("/player_api.php".count) }
        while s.hasSuffix("/") { s.removeLast() }
        guard let url = URL(string: s), url.host != nil else { return nil }
        return url
    }
}

enum XtreamError: LocalizedError, Equatable {
    case invalidServerURL
    case authFailed(String)
    case http(Int)
    case badResponse
    case network(URLError.Code)

    var errorDescription: String? {
        switch self {
        case .invalidServerURL: return "That server URL doesn't look right."
        case .authFailed(let msg): return msg
        case .http(401), .http(403): return "The server rejected your username or password."
        case .http(let code): return "The server returned an error (HTTP \(code)). Try again later."
        case .badResponse: return "The server sent a response CarMirror couldn't read."
        case .network(let code):
            switch code {
            case .notConnectedToInternet, .networkConnectionLost:
                return "You're offline. Check your internet connection."
            case .timedOut:
                return "The server took too long to respond. Try again."
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                return "Can't reach the server. Check the URL and port."
            case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
                 .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot:
                return "Secure connection failed. Try http:// instead of https://."
            default:
                return "Network error. Check the server URL and try again."
            }
        }
    }
}

enum XtreamSection: String, CaseIterable, Identifiable, Hashable {
    case live, vod
    var id: String { rawValue }
    var title: String { self == .live ? "Live TV" : "Movies" }
    var systemImage: String { self == .live ? "tv" : "film" }
    fileprivate var categoriesAction: String { self == .live ? "get_live_categories" : "get_vod_categories" }
    fileprivate var streamsAction: String { self == .live ? "get_live_streams" : "get_vod_streams" }
}

struct XtreamCategory: Decodable, Identifiable, Hashable {
    let id: String
    let name: String

    init(id: String, name: String) { self.id = id; self.name = name }

    private enum CodingKeys: String, CodingKey { case category_id, category_name }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lossyString(forKey: .category_id) ?? ""
        name = c.lossyString(forKey: .category_name) ?? "Untitled"
    }
}

struct XtreamStream: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let iconURL: URL?
    let containerExtension: String?

    /// AVPlayer can't play mkv/avi/etc. Live streams are always requested as HLS.
    var isNativelyPlayable: Bool {
        guard let ext = containerExtension?.lowercased(), !ext.isEmpty else { return true }
        return ["mp4", "m4v", "mov", "m3u8"].contains(ext)
    }

    private enum CodingKeys: String, CodingKey { case stream_id, name, stream_icon, container_extension }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lossyString(forKey: .stream_id) ?? UUID().uuidString
        name = c.lossyString(forKey: .name) ?? "Untitled"
        iconURL = c.lossyString(forKey: .stream_icon).flatMap { $0.isEmpty ? nil : URL(string: $0) }
        containerExtension = c.lossyString(forKey: .container_extension)
    }
}

/// Minimal client for the Xtream Codes `player_api.php` API.
struct XtreamClient {
    let account: XtreamAccount
    var session: URLSession = XtreamClient.defaultSession

    /// Replaced by a mock session in UI tests (see MockXtreamServer.swift).
    static var defaultSession: URLSession = .shared

    func authenticate() async throws {
        struct UserInfo: Decodable {
            let auth: String?
            let status: String?
            let message: String?
            private enum CodingKeys: String, CodingKey { case auth, status, message }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                auth = c.lossyString(forKey: .auth)
                status = c.lossyString(forKey: .status)
                message = c.lossyString(forKey: .message)
            }
        }
        struct AuthResponse: Decodable { let user_info: UserInfo? }

        let data = try await request(action: nil)
        guard let info = (try? JSONDecoder().decode(AuthResponse.self, from: data))?.user_info else {
            throw XtreamError.authFailed("Wrong server, username or password.")
        }
        guard info.auth == "1" else {
            throw XtreamError.authFailed(info.message ?? "Wrong username or password.")
        }
        if let status = info.status, status.lowercased() != "active" {
            throw XtreamError.authFailed("Account status: \(status).")
        }
    }

    func categories(_ section: XtreamSection) async throws -> [XtreamCategory] {
        try decode([XtreamCategory].self, from: try await request(action: section.categoriesAction))
    }

    func streams(_ section: XtreamSection, categoryID: String?) async throws -> [XtreamStream] {
        let extra = categoryID.map { [URLQueryItem(name: "category_id", value: $0)] } ?? []
        return try decode([XtreamStream].self, from: try await request(action: section.streamsAction, extra: extra))
    }

    /// Live streams use HLS (.m3u8) so AVPlayer can play them. Movies use the file's container;
    /// AVPlayer handles mp4/m4v/mov but not mkv/avi.
    func playbackURL(for stream: XtreamStream, in section: XtreamSection) -> URL {
        let kind = section == .live ? "live" : "movie"
        let ext = section == .live ? "m3u8" : (stream.containerExtension ?? "mp4")
        let path = [kind, Self.encode(account.username), Self.encode(account.password),
                    "\(Self.encode(stream.id)).\(ext)"].joined(separator: "/")
        return URL(string: account.serverURL.absoluteString + "/" + path) ?? account.serverURL
    }

    /// Percent-encodes one path segment, including "/", "?" and "#" that may appear in passwords.
    private static func encode(_ segment: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#;")
        return segment.addingPercentEncoding(withAllowedCharacters: allowed) ?? segment
    }

    private func request(action: String?, extra: [URLQueryItem] = []) async throws -> Data {
        guard var comps = URLComponents(url: account.serverURL.appendingPathComponent("player_api.php"),
                                        resolvingAgainstBaseURL: false) else { throw XtreamError.invalidServerURL }
        var items = [URLQueryItem(name: "username", value: account.username),
                     URLQueryItem(name: "password", value: account.password)]
        if let action { items.append(URLQueryItem(name: "action", value: action)) }
        comps.queryItems = items + extra
        guard let url = comps.url else { throw XtreamError.invalidServerURL }

        var req = URLRequest(url: url, timeoutInterval: 30)
        req.setValue("CarMirror", forHTTPHeaderField: "User-Agent")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch let error as URLError {
            throw XtreamError.network(error.code)
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw XtreamError.http(http.statusCode)
        }
        return data
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) } catch { throw XtreamError.badResponse }
    }
}

extension KeyedDecodingContainer {
    /// Xtream servers mix strings, ints and nulls for the same field; accept any.
    func lossyString(forKey key: Key) -> String? {
        if let s = try? decode(String.self, forKey: key) { return s }
        if let i = try? decode(Int.self, forKey: key) { return String(i) }
        if let d = try? decode(Double.self, forKey: key) { return String(Int(d)) }
        return nil
    }
}
