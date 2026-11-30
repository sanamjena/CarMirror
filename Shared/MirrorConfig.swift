//
//  MirrorConfig.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026 (updated 30 November 2026 for the H.264 mirror)
//
//  Purpose:
//  One place for every identifier and tunable that both the main app and the
//  broadcast extension need to agree on: the App Group ID, the extension's
//  bundle ID, the Darwin notification name for broadcast start/stop, the mirror's
//  default video settings, and the speed above which the car screen is blanked.
//  This file is compiled into both targets, so both processes read the same values.
//
import CoreGraphics

/// Shared constants for the screen mirror.
///
/// It is a case-less `enum` on purpose: an enum with no cases cannot be
/// instantiated, so it works as a pure namespace for `static` values.
enum MirrorConfig {
    /// The App Group identifier shared by the app and the broadcast extension.
    ///
    /// An App Group gives separate processes from the same developer a shared folder
    /// and a shared `UserDefaults` suite. The video socket lives in it.
    /// Must exactly match the `com.apple.security.application-groups` entitlement of
    /// BOTH targets; replace `com.example` with your own prefix.
    static let appGroup = "group.com.example.carmirror"
    /// Bundle identifier of the ReplayKit broadcast upload extension.
    ///
    /// Given to `RPSystemBroadcastPickerView.preferredExtension` so the system
    /// picker shows only CarMirror instead of every broadcast app on the phone.
    static let broadcastExtensionID = "com.example.carmirror.broadcast"
    /// Frames per second the extension encodes. 30 is smooth for most apps while
    /// keeping the phone cool; ReplayKit delivers up to 60.
    static let frameRate = 30
    /// H.264 bitrate in bits per second. 8 Mbit/s is sharp at car-display sizes
    /// over the local socket (nothing leaves the phone).
    static let bitrate = 8_000_000
    /// Darwin notification name posted when the broadcast starts or stops,
    /// so the app can refresh its "Screen sharing" status and the car screen.
    static let stateNotification = "com.example.carmirror.state"
    /// Speed (m/s) above which the car screen is blanked (~8 km/h).
    ///
    /// Used by DrivingMonitor (GPS speed lock). 2.2 m/s × 3.6 ≈ 8 km/h: slow
    /// enough to catch the car starting to roll, high enough to ignore GPS jitter
    /// while parked.
    static let movingSpeed: Double = 2.2
}
