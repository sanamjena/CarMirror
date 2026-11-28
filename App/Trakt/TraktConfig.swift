//
//  TraktConfig.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  Supplies CarMirror's Trakt API keys (Client ID and Client Secret). Trakt only lets a
//  registered app sign users in, so the keys are part of the build, not something the
//  user types. They come from Config/Secrets.xcconfig (git-ignored) or, in the cloud
//  build, from the TRAKT_CLIENT_ID / TRAKT_CLIENT_SECRET repository secrets, and reach
//  the app through Info.plist. Without them, Settings explains that Trakt isn't set up.
//

import Foundation

/// Where the app's Trakt API keys come from.
enum TraktConfig {
    /// Set by tests and the `-mockTrakt` launch argument to use fake keys.
    static var override: (clientID: String, clientSecret: String)?

    /// The app's Trakt Client ID ("" if missing).
    static var clientID: String { override?.clientID ?? infoValue("TraktClientID") }
    /// The app's Trakt Client Secret ("" if missing).
    static var clientSecret: String { override?.clientSecret ?? infoValue("TraktClientSecret") }
    /// True when both keys are present in this build.
    static var isConfigured: Bool { !clientID.isEmpty && !clientSecret.isEmpty }

    /// Reads a string from Info.plist. An unset build setting arrives as "", or as the
    /// literal "$(NAME)" in some setups; both count as missing.
    private static func infoValue(_ key: String) -> String {
        let value = (Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return value.hasPrefix("$(") ? "" : value
    }
}
