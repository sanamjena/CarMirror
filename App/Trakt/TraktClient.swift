//
//  TraktClient.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  Talks to the Trakt API (https://api.trakt.tv). Covers:
//  - sign-in with Trakt's device-code flow: the phone shows a short code, the user
//    approves it at trakt.tv/activate, and the app polls until Trakt returns tokens,
//  - refreshing and revoking tokens,
//  - reading the user's name, personal recommendations and watchlist.
//  It holds no state; TraktAccount keeps the signed-in session.
//

import Foundation

/// Movie or TV show, as Trakt distinguishes them.
enum TraktKind: String, Equatable {
    case movie, show
    /// Path segment Trakt uses for lists of this kind ("movies" / "shows").
    fileprivate var plural: String { self == .movie ? "movies" : "shows" }
}

/// A movie or show from Trakt, with what's needed to find it in the IPTV catalog.
struct TraktItem: Equatable {
    /// Movie or show.
    let kind: TraktKind
    /// Title as Trakt has it (usually the English title).
    let title: String
    /// Release year (first-air year for shows), if known.
    let year: Int?
    /// TMDB ID, the most reliable way to match against providers that send one.
    let tmdbID: Int?
}

/// OAuth tokens returned by Trakt.
struct TraktToken: Codable, Equatable {
    /// Sent as "Authorization: Bearer …" on every signed-in request.
    let accessToken: String
    /// Used to get a new access token when this one expires.
    let refreshToken: String
    /// When the access token stops working.
    let expiresAt: Date

    /// Refresh a day early so a request never fails halfway through a drive.
    var needsRefresh: Bool { expiresAt.timeIntervalSinceNow < 24 * 3600 }
}

/// What the device-code flow needs to show the user and to poll.
struct TraktDeviceCode: Decodable, Equatable, Identifiable {
    /// Secret code the app polls with (never shown).
    let deviceCode: String
    /// Short code the user types at the verification URL.
    let userCode: String
    /// Where to enter the code (trakt.tv/activate).
    let verificationURL: URL
    /// Seconds until the code expires.
    let expiresIn: Int
    /// Seconds to wait between polls.
    let interval: Int

    /// Identity for `.sheet(item:)`.
    var id: String { deviceCode }

    /// Trakt's JSON keys.
    private enum CodingKeys: String, CodingKey {
        case deviceCode = "device_code", userCode = "user_code", verificationURL = "verification_url"
        case expiresIn = "expires_in", interval
    }
}

/// Errors from Trakt, with messages suitable for the UI.
enum TraktError: LocalizedError, Equatable {
    case notConfigured
    case codeExpired
    case denied
    case signedOut
    case http(Int)
    case network(URLError.Code)
    case badResponse

    /// Plain-language message.
    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Trakt isn't set up in this build of CarMirror."
        case .codeExpired: return "The code expired before it was approved. Try again."
        case .denied: return "Sign-in was declined on Trakt."
        case .signedOut: return "Sign in to Trakt in Settings first."
        case .http(401), .http(403): return "Trakt rejected the sign-in. Sign in again in Settings."
        case .http(let code): return "Trakt returned an error (HTTP \(code)). Try again later."
        case .network(.notConnectedToInternet), .network(.networkConnectionLost):
            return "You're offline. Check your internet connection."
        case .network: return "Can't reach Trakt. Try again."
        case .badResponse: return "Trakt sent a response CarMirror couldn't read."
        }
    }
}

/// Stateless Trakt API client.
struct TraktClient {
    /// The app's Trakt Client ID.
    let clientID: String
    /// The app's Trakt Client Secret.
    let clientSecret: String
    /// Network session; tests swap in a mock.
    var session: URLSession = TraktClient.defaultSession

    /// Replaced by a mock session in tests and with `-mockTrakt`.
    static var defaultSession: URLSession = .shared
    /// Trakt's API host.
    static let baseURL = URL(string: "https://api.trakt.tv")!

    /// A client using this build's keys, or nil if the build has none.
    static func configured() -> TraktClient? {
        TraktConfig.isConfigured ? TraktClient(clientID: TraktConfig.clientID, clientSecret: TraktConfig.clientSecret) : nil
    }

    // MARK: Sign-in

    /// Step 1 of sign-in: get a code for the user to approve.
    func deviceCode() async throws -> TraktDeviceCode {
        let (data, status) = try await send("POST", "/oauth/device/code", body: ["client_id": clientID])
        guard status == 200 else { throw TraktError.http(status) }
        return try decode(TraktDeviceCode.self, data)
    }

    /// Step 2 of sign-in, called every `interval` seconds. Returns the tokens once the user
    /// approved, or nil while still waiting. Throws when the code expired or was declined.
    func pollToken(deviceCode: String) async throws -> TraktToken? {
        let (data, status) = try await send("POST", "/oauth/device/token",
                                            body: ["code": deviceCode, "client_id": clientID, "client_secret": clientSecret])
        switch status {
        case 200: return try decodeToken(data)
        case 400, 429: return nil          // 400 = not approved yet, 429 = polling too fast
        case 404, 409, 410: throw TraktError.codeExpired   // invalid, already used, or expired
        case 418: throw TraktError.denied
        default: throw TraktError.http(status)
        }
    }

    /// Exchanges a refresh token for new tokens.
    func refresh(_ token: TraktToken) async throws -> TraktToken {
        let (data, status) = try await send("POST", "/oauth/token", body: [
            "refresh_token": token.refreshToken, "client_id": clientID, "client_secret": clientSecret,
            "redirect_uri": "urn:ietf:wg:oauth:2.0:oob", "grant_type": "refresh_token",
        ])
        guard status == 200 else { throw TraktError.http(status) }
        return try decodeToken(data)
    }

    /// Tells Trakt to invalidate the token (sign-out). Failures are ignored: the token is
    /// deleted from the phone either way.
    func revoke(_ token: TraktToken) async {
        _ = try? await send("POST", "/oauth/revoke",
                            body: ["token": token.accessToken, "client_id": clientID, "client_secret": clientSecret])
    }

    // MARK: Signed-in requests

    /// The signed-in user's Trakt username.
    func username(token: TraktToken) async throws -> String {
        struct Settings: Decodable { struct User: Decodable { let username: String }; let user: User }
        let (data, status) = try await send("GET", "/users/settings", token: token)
        guard status == 200 else { throw TraktError.http(status) }
        return try decode(Settings.self, data).user.username
    }

    /// Trakt's personal recommendations for the user, skipping things already collected
    /// or on the watchlist (those are shown separately).
    func recommendations(_ kind: TraktKind, token: TraktToken) async throws -> [TraktItem] {
        let query = [URLQueryItem(name: "limit", value: "100"),
                     URLQueryItem(name: "ignore_collected", value: "true"),
                     URLQueryItem(name: "ignore_watchlisted", value: "true")]
        let (data, status) = try await send("GET", "/recommendations/\(kind.plural)", query: query, token: token)
        guard status == 200 else { throw TraktError.http(status) }
        return try decode([Media].self, data).map { $0.item(kind) }
    }

    /// The user's watchlist of movies or shows.
    func watchlist(_ kind: TraktKind, token: TraktToken) async throws -> [TraktItem] {
        // Watchlist entries wrap the media: {"movie": {...}} or {"show": {...}}.
        struct Entry: Decodable { let movie: Media?; let show: Media? }
        let (data, status) = try await send("GET", "/sync/watchlist/\(kind.plural)", token: token)
        guard status == 200 else { throw TraktError.http(status) }
        return try decode([Entry].self, data).compactMap { ($0.movie ?? $0.show)?.item(kind) }
    }

    // MARK: Plumbing

    /// A movie or show as Trakt's lists encode it.
    private struct Media: Decodable {
        struct IDs: Decodable { let tmdb: Int? }
        let title: String?
        let year: Int?
        let ids: IDs?
        func item(_ kind: TraktKind) -> TraktItem {
            TraktItem(kind: kind, title: title ?? "", year: year, tmdbID: ids?.tmdb)
        }
    }

    /// Decodes Trakt's token response; `expires_in` counts from `created_at` (Unix time).
    private func decodeToken(_ data: Data) throws -> TraktToken {
        struct Response: Decodable {
            let access_token: String
            let refresh_token: String
            let expires_in: Double
            let created_at: Double
        }
        let r = try decode(Response.self, data)
        return TraktToken(accessToken: r.access_token, refreshToken: r.refresh_token,
                          expiresAt: Date(timeIntervalSince1970: r.created_at + r.expires_in))
    }

    /// Sends a request with Trakt's required headers and returns the body and status code.
    private func send(_ method: String, _ path: String, query: [URLQueryItem] = [],
                      body: [String: String]? = nil, token: TraktToken? = nil) async throws -> (Data, Int) {
        var components = URLComponents(url: Self.baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }
        var request = URLRequest(url: components.url!, timeoutInterval: 30)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // Trakt requires the API version and the app's Client ID on every request.
        request.setValue("2", forHTTPHeaderField: "trakt-api-version")
        request.setValue(clientID, forHTTPHeaderField: "trakt-api-key")
        if let token { request.setValue("Bearer \(token.accessToken)", forHTTPHeaderField: "Authorization") }
        if let body { request.httpBody = try? JSONSerialization.data(withJSONObject: body) }
        do {
            let (data, response) = try await session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch let error as URLError {
            throw TraktError.network(error.code)
        }
    }

    /// Decodes JSON, mapping failures to `.badResponse`.
    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) } catch { throw TraktError.badResponse }
    }
}
