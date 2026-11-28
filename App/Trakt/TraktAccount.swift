//
//  TraktAccount.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  Holds the user's Trakt sign-in, shared by Settings, the IPTV tab and the car screen.
//  Runs the device-code sign-in (show code → user approves at trakt.tv/activate → poll),
//  keeps tokens fresh, and saves the session in the Keychain so it survives restarts.
//

import Foundation

/// The signed-in Trakt session, as saved in the Keychain.
struct TraktSession: Codable, Equatable {
    /// OAuth tokens.
    var token: TraktToken
    /// Trakt username, shown in Settings.
    var username: String
}

/// The app's Trakt sign-in state. Main-thread only (it drives SwiftUI).
@MainActor
final class TraktAccount: ObservableObject {
    /// Shared by every screen and the car.
    static let shared = TraktAccount()
    /// Keychain service name for the saved session.
    static let keychainService = "carmirror.trakt"

    /// Where sign-in stands.
    enum Status: Equatable {
        /// This build has no Trakt API keys.
        case notConfigured
        case signedOut
        /// Waiting for the user to approve this code on trakt.tv.
        case awaitingActivation(TraktDeviceCode)
        case signedIn(username: String)
    }

    /// Current status.
    @Published private(set) var status: Status
    /// Last sign-in error to show in Settings, if any.
    @Published var errorMessage: String?

    /// The session in memory. Also saved to the Keychain, but kept here so sign-in still
    /// works if the Keychain is unavailable (e.g. unsigned test builds).
    private var session: TraktSession?

    /// True when signed in.
    var isSignedIn: Bool { if case .signedIn = status { return true } else { return false } }

    /// Loads any saved session. Internal so tests can create fresh instances.
    init() {
        session = KeychainStore.load(TraktSession.self, service: Self.keychainService)
        if !TraktConfig.isConfigured {
            status = .notConfigured
        } else if let session {
            status = .signedIn(username: session.username)
        } else {
            status = .signedOut
        }
    }

    /// Runs the whole device-code sign-in. Returns when signed in, cancelled, expired or failed.
    func signIn() async {
        guard let client = TraktClient.configured() else { status = .notConfigured; return }
        errorMessage = nil
        do {
            let code = try await client.deviceCode()
            status = .awaitingActivation(code)
            let deadline = Date().addingTimeInterval(TimeInterval(code.expiresIn))
            while Date() < deadline {
                try await Task.sleep(nanoseconds: UInt64(max(code.interval, 1)) * 1_000_000_000)
                // The user cancelled (status changed) while we slept.
                guard status == .awaitingActivation(code) else { return }
                if let token = try await client.pollToken(deviceCode: code.deviceCode) {
                    let name = (try? await client.username(token: token)) ?? "Trakt user"
                    store(TraktSession(token: token, username: name))
                    status = .signedIn(username: name)
                    return
                }
            }
            throw TraktError.codeExpired
        } catch {
            status = .signedOut
            errorMessage = error.localizedDescription
        }
    }

    /// Stops waiting for approval (the polling loop notices and exits).
    func cancelSignIn() {
        if case .awaitingActivation = status { status = .signedOut }
    }

    /// Signs out: revokes the token on Trakt (best effort) and forgets it here.
    func signOut() async {
        if let session, let client = TraktClient.configured() { await client.revoke(session.token) }
        session = nil
        KeychainStore.delete(service: Self.keychainService)
        status = TraktConfig.isConfigured ? .signedOut : .notConfigured
        SuggestionsStore.shared.clear()
    }

    /// A working access token, refreshed first if it's close to expiring.
    func validToken() async throws -> TraktToken {
        guard let client = TraktClient.configured() else { throw TraktError.notConfigured }
        guard var current = session else { throw TraktError.signedOut }
        if current.token.needsRefresh {
            current.token = try await client.refresh(current.token)
            store(current)
        }
        return current.token
    }

    /// Keeps the session in memory and saves it to the Keychain.
    private func store(_ newSession: TraktSession) {
        session = newSession
        KeychainStore.save(newSession, service: Self.keychainService)
    }
}
