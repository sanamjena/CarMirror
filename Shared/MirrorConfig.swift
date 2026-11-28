//
//  MirrorConfig.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  One place for every identifier and tunable that both the main app and the
//  broadcast extension need to agree on: the App Group ID, the extension's
//  bundle ID, the Darwin notification names, the mirror's frame rate, size and
//  JPEG quality, and the speed above which the car screen is blanked.
//  This file is compiled into both targets, so both processes read the same values.
//
import CoreGraphics

/// Shared constants and a small sizing helper for the screen mirror.
///
/// It is a case-less `enum` on purpose: an enum with no cases cannot be
/// instantiated, so it works as a pure namespace for `static` values.
enum MirrorConfig {
    /// The App Group identifier shared by the app and the broadcast extension.
    ///
    /// An App Group gives separate processes from the same developer a shared folder
    /// and a shared `UserDefaults` suite. Frames are passed through it.
    /// Must exactly match the `com.apple.security.application-groups` entitlement of
    /// BOTH targets in project.yml; replace `com.example` with your own prefix.
    static let appGroup = "group.com.example.carmirror"
    /// Bundle identifier of the ReplayKit broadcast upload extension.
    ///
    /// Given to `RPSystemBroadcastPickerView.preferredExtension` so the system
    /// picker shows only CarMirror instead of every broadcast app on the phone.
    static let broadcastExtensionID = "com.example.carmirror.broadcast"
    /// Maximum frames per second the extension publishes.
    ///
    /// ReplayKit can deliver up to 60 fps; encoding and writing every frame would
    /// waste battery, heat the phone and risk the extension's ~50 MB memory limit,
    /// so frames arriving faster than this are dropped.
    static let maxFPS = 15
    /// Longest edge, in pixels, of a published frame. Larger frames are downscaled
    /// to keep memory, JPEG size and decode time small.
    static let maxLongEdge: CGFloat = 1280
    /// JPEG compression quality from 0 (smallest, worst) to 1 (largest, best).
    /// 0.55 is a compromise between sharpness on the car screen and file size.
    static let jpegQuality: CGFloat = 0.55
    /// Darwin notification name posted by the extension each time a new frame is written.
    ///
    /// Darwin notifications are system-wide and identified only by this string,
    /// so it is namespaced with a reverse-DNS prefix to avoid clashing with other apps.
    static let frameNotification = "com.example.carmirror.frame"
    /// Darwin notification name posted when the broadcast starts or stops,
    /// so the app can refresh its "Screen sharing" status and the car screen.
    static let stateNotification = "com.example.carmirror.state"
    /// Speed (m/s) above which the car screen is blanked (~8 km/h).
    ///
    /// Used by DrivingMonitor (GPS speed lock). 2.2 m/s × 3.6 ≈ 8 km/h: slow
    /// enough to catch the car starting to roll, high enough to ignore GPS jitter
    /// while parked.
    static let movingSpeed: Double = 2.2

    /// Scale factor that fits a frame's long edge within `maxLongEdge` (never upscales).
    ///
    /// - Parameters:
    ///   - width: Width of the captured frame in pixels.
    ///   - height: Height of the captured frame in pixels.
    /// - Returns: A factor in (0, 1]. `1` means "leave the frame as is".
    ///
    /// Pure function with no side effects; safe to call from any thread and unit-tested.
    static func frameScale(width: CGFloat, height: CGFloat) -> CGFloat {
        // Use the longer side so portrait and landscape frames are treated the same.
        let longEdge = max(width, height)
        // Guard against a zero-sized frame, which would otherwise divide by zero.
        guard longEdge > 0 else { return 1 }
        // Shrink to fit; `min(1, …)` stops small frames from being enlarged,
        // which would only add pixels without adding detail.
        return min(1, maxLongEdge / longEdge)
    }
}
