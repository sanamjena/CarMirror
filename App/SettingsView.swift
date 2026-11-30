//
//  SettingsView.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  The Settings tab: the IPTV account (with sign-out) and Trakt sign-in. Trakt uses its
//  device-code sign-in: CarMirror shows a short code, the user approves it at
//  trakt.tv/activate (on any device), and the app finishes signing in by itself.
//

import SwiftUI

/// The Settings tab.
struct SettingsView: View {
    /// Shared IPTV login.
    @ObservedObject private var iptv = IPTVModel.shared
    /// Shared Trakt login.
    @ObservedObject private var trakt = TraktAccount.shared
    /// "Touch in the car" connection.
    @ObservedObject private var touch = TouchForwarder.shared
    /// Which sign-out confirmation is showing.
    @State private var confirmIPTVSignOut = false
    @State private var confirmTraktSignOut = false

    /// The view's content.
    var body: some View {
        NavigationStack {
            List {
                iptvSection
                traktSection
                touchSection
            }
            .navigationTitle("Settings")
        }
        // While a code is waiting for approval, show it in a sheet. Closing the sheet cancels.
        .sheet(item: Binding(
            get: { if case .awaitingActivation(let code) = trakt.status { return code } else { return nil } },
            set: { if $0 == nil { trakt.cancelSignIn() } }
        )) { code in
            TraktActivationSheet(code: code) { trakt.cancelSignIn() }
        }
    }

    /// IPTV account details and sign-out.
    @ViewBuilder private var iptvSection: some View {
        Section {
            if let account = iptv.account {
                // Show just the host name when possible, for brevity.
                LabeledContent("Server", value: account.serverURL.host ?? account.serverURL.absoluteString)
                LabeledContent("Username", value: account.username)
                Button("Sign Out of IPTV", role: .destructive) { confirmIPTVSignOut = true }
                    .accessibilityIdentifier("signOutButton")
            } else {
                Text("Not signed in. Sign in from the IPTV tab.").foregroundStyle(.secondary)
            }
        } header: {
            Text("IPTV")
        }
        // Ask first: it also stops playback and deletes the saved login.
        .confirmationDialog("Sign out of IPTV?", isPresented: $confirmIPTVSignOut, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) { iptv.signOut() }
                .accessibilityIdentifier("confirmSignOutButton")
        } message: {
            Text("Playback stops and your saved login is removed from this iPhone.")
        }
    }

    /// Trakt sign-in state and actions.
    @ViewBuilder private var traktSection: some View {
        Section {
            switch trakt.status {
            case .notConfigured:
                Text("Trakt isn't set up in this build.").foregroundStyle(.secondary)
            case .signedOut, .awaitingActivation:
                Button {
                    Task { await trakt.signIn() }
                } label: {
                    Label("Sign in with Trakt", systemImage: "person.crop.circle.badge.plus")
                }
                .accessibilityIdentifier("traktSignInButton")
                if let error = trakt.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
            case .signedIn(let username):
                LabeledContent("Signed in as", value: username)
                    .accessibilityIdentifier("traktUser")
                Button("Sign Out of Trakt", role: .destructive) { confirmTraktSignOut = true }
                    .accessibilityIdentifier("traktSignOutButton")
            }
        } header: {
            Text("Trakt")
        } footer: {
            switch trakt.status {
            case .notConfigured:
                Text("The app's Trakt keys are missing. See \"Trakt setup\" in the README.")
            default:
                Text("Trakt suggests movies and series from your history and watchlist. CarMirror shows the ones your IPTV provider has, on the phone (IPTV → For You) and the car screen.")
            }
        }
        .confirmationDialog("Sign out of Trakt?", isPresented: $confirmTraktSignOut, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) { Task { await trakt.signOut() } }
        } message: {
            Text("Suggestions will no longer appear.")
        }
    }
}

extension SettingsView {
    /// "Touch in the car" (experimental): switch, connection status and what's needed.
    @ViewBuilder var touchSection: some View {
        Section {
            if CarPlayMode.current != .video {
                Text("Needs a video-mode build (CARPLAY_MODE = video). This build uses navigation mode, where CarPlay doesn't pass taps to the app.")
                    .foregroundStyle(.secondary)
            } else if !TouchForwarder.isBuiltIn {
                Text("Not built into this version. Build TouchBridge first (scripts/build-touchbridge.sh).")
                    .foregroundStyle(.secondary)
            } else {
                Toggle("Forward taps to the iPhone", isOn: $touch.enabled)
                    .accessibilityIdentifier("touchToggle")
                LabeledContent("Pairing file", value: touch.hasPairingFile ? "Installed" : "Missing")
                if touch.enabled {
                    Label(touchStatusText, systemImage: touchStatusSymbol)
                        .foregroundStyle(touch.phase == .failed ? Color.red : (touch.phase == .ready ? Color.green : Color.secondary))
                    Button("Reconnect") { touch.reconnect() }
                }
            }
        } header: {
            Text("Touch in the car (experimental)")
        } footer: {
            Text("Taps on the car screen control the app in front on the iPhone. Only while parked: the driving lock switches touch off with the picture. Needs Developer Mode, LocalDevVPN, a Developer Disk Image mounted from a Mac after every restart, and a pairing file. The pairing file gives full developer access to this iPhone; keep it private. See README → Touch in the car.")
        }
    }

    /// Status line under the switch.
    private var touchStatusText: String {
        switch touch.phase {
        case .off: return "Off"
        case .connecting, .ready, .failed: return touch.status.isEmpty ? "Connecting…" : touch.status
        }
    }

    /// Icon for the status line.
    private var touchStatusSymbol: String {
        switch touch.phase {
        case .ready: return "hand.tap.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .off, .connecting: return "antenna.radiowaves.left.and.right"
        }
    }
}

/// Shows the code to enter at trakt.tv/activate while the app waits for approval.
struct TraktActivationSheet: View {
    /// The code from Trakt.
    let code: TraktDeviceCode
    /// Called by the Cancel button.
    let onCancel: () -> Void
    /// Opens the activation page in Safari.
    @Environment(\.openURL) private var openURL

    /// The view's content.
    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Text("Go to \(code.verificationURL.host ?? "trakt.tv")\(code.verificationURL.path) and enter this code:")
                    .multilineTextAlignment(.center)
                Text(code.userCode)
                    .font(.system(size: 44, weight: .bold, design: .monospaced))
                    .textSelection(.enabled)
                    .accessibilityIdentifier("traktUserCode")
                HStack {
                    Button {
                        UIPasteboard.general.string = code.userCode
                    } label: {
                        Label("Copy Code", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                    Button {
                        openURL(code.verificationURL)
                    } label: {
                        Label("Open Trakt", systemImage: "safari")
                    }
                    .buttonStyle(.borderedProminent)
                }
                ProgressView("Waiting for you to approve…")
                Spacer()
            }
            .padding()
            .navigationTitle("Sign in with Trakt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: onCancel) }
            }
        }
    }
}
