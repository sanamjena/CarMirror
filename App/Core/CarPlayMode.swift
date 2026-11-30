//
//  CarPlayMode.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 30 November 2026
//
//  Purpose:
//  Which CarPlay mode this build uses, chosen at build time with CARPLAY_MODE in
//  Config/Build.xcconfig (read at runtime from Info.plist):
//  - navigation (default): a CarPlay navigation app. Works in any CarPlay car; IPTV menu and
//    playback buttons on the car screen; no direct touch (CarPlay doesn't pass taps on a
//    navigation app's window).
//  - video: an undocumented CarPlay window (needs Apple's CarPlay Video + Audio entitlements).
//    Taps reach the window, which enables "Touch in the car".
//

import Foundation

/// The build's CarPlay mode.
enum CarPlayMode: String {
    case navigation, video

    /// The mode this app was built with (navigation if the key is missing).
    static var current: CarPlayMode {
        CarPlayMode(rawValue: Bundle.main.object(forInfoDictionaryKey: "CarMirrorCarPlayMode") as? String ?? "")
            ?? .navigation
    }
}
