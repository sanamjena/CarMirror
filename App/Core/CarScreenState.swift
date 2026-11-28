//
//  CarScreenState.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  Pure, side-effect-free decision logic that picks what the CarPlay screen shows:
//  the mirrored iPhone screen, IPTV video, or a full-screen status message.
//  Safety rules (location permission, car moving) are checked first, then IPTV
//  playback, then the screen-mirror broadcast. Kept free of UIKit so it can be unit-tested.
//

// Foundation supplies `TimeInterval` (a Double counting seconds).
import Foundation

/// What the car screen should show.
///
/// The CarPlay view controller switches on this value to decide which layer to
/// display. `Equatable` lets callers skip redrawing when the result hasn't changed.
enum CarScreenContent: Equatable {
    /// Show the latest JPEG frame from the ReplayKit broadcast (the iPhone screen).
    case mirror
    /// Show the shared AVPlayer's video layer; `title` is the channel or movie name.
    case iptv(title: String)
    /// Show a centred message instead of video.
    /// - `symbol`: SF Symbol name for the icon.
    /// - `title`: the headline text.
    /// - `detail`: optional extra line telling the user what to do next.
    case message(symbol: String, title: String, detail: String?)
}

/// A snapshot of everything the car-screen decision depends on.
///
/// Bundling the inputs into one value means `CarScreenState.resolve` is a pure
/// function: the same inputs always give the same output, which makes tests simple.
struct CarScreenInputs {
    /// `true` if the user granted location access. Without it we can't measure
    /// speed, so video must stay hidden (fail safe).
    var locationAuthorized: Bool
    /// `true` if GPS says the car is moving (from `DrivingMonitor` / `SpeedGate`).
    var isMoving: Bool
    /// Current state of IPTV playback from `PlaybackCenter`.
    var playback: PlaybackState
    /// `true` while the ReplayKit broadcast extension is running and sending frames.
    var broadcastActive: Bool
    /// How long ago the last mirrored frame arrived, used to spot a stalled broadcast
    /// (for example when the iPhone is locked and ReplayKit stops sending frames).
    var secondsSinceLastFrame: TimeInterval
}

/// Pure decision logic for the car screen, in priority order. Kept separate so it's unit-tested.
///
/// Declared as a case-less `enum` so it can't be instantiated; it is just a namespace
/// for static members.
enum CarScreenState {
    /// If no mirror frame has arrived for longer than this many seconds, the mirror
    /// is treated as stalled and a "waiting" message is shown instead of a frozen image.
    static let staleFrameSeconds: TimeInterval = 3

    /// Decides what the car screen should display for the given inputs.
    ///
    /// - Parameter input: the current permission, motion, playback and broadcast state.
    /// - Returns: the content to show. Checks run top to bottom and the first match wins,
    ///   so safety checks always beat any video.
    /// - Side effects: none; safe to call from any thread.
    static func resolve(_ input: CarScreenInputs) -> CarScreenContent {
        // 1. No location permission: we can't tell whether the car is moving, so we
        //    must assume it is and never show video. Ask the user to allow location.
        if !input.locationAuthorized {
            return .message(symbol: "location.slash.fill",
                            title: "Location access needed",
                            detail: "Open CarMirror on your iPhone and allow location. Video only shows while parked.")
        }
        // 2. Car is moving: blank all video for driver safety. If IPTV is loading or
        //    playing, reassure the user that the audio keeps going.
        if input.isMoving {
            return .message(symbol: "car.fill",
                            title: "Paused while driving",
                            detail: input.playback.isActive
                                ? "Audio keeps playing. Video returns when you park."
                                : "Video returns when you park.")
        }
        // 3. Parked: IPTV takes priority over the screen mirror whenever it isn't idle.
        switch input.playback {
        case .loading(let title):
            // Stream is buffering: show a loading message with the channel name.
            return .message(symbol: "antenna.radiowaves.left.and.right", title: "Loading \(title)…", detail: nil)
        case .playing(let title):
            // Video is actually playing: show the AVPlayer layer.
            return .iptv(title: title)
        case .failed(let title, let message):
            // Playback failed: show the friendly error from PlaybackCenter.
            return .message(symbol: "exclamationmark.triangle.fill", title: "Couldn't play \(title)", detail: message)
        case .idle:
            // Nothing playing on IPTV: fall through to the mirror checks below.
            break
        }
        // 4. No broadcast running and no IPTV: tell the user how to start one or the other.
        if !input.broadcastActive {
            return .message(symbol: "iphone",
                            title: "Nothing to show yet",
                            detail: "On your iPhone, start sharing in the Mirror tab or pick a channel in IPTV.")
        }
        // 5. Broadcast is "on" but frames have stopped arriving (typically the phone is
        //    locked), so show a hint rather than a frozen picture.
        if input.secondsSinceLastFrame > staleFrameSeconds {
            return .message(symbol: "hourglass",
                            title: "Waiting for your iPhone screen…",
                            detail: "Make sure your iPhone is unlocked.")
        }
        // 6. Everything is fine: show the live mirrored iPhone screen.
        return .mirror
    }
}
