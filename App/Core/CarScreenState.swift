import Foundation

/// What the car screen should show.
enum CarScreenContent: Equatable {
    case mirror
    case iptv(title: String)
    case message(symbol: String, title: String, detail: String?)
}

struct CarScreenInputs {
    var locationAuthorized: Bool
    var isMoving: Bool
    var playback: PlaybackState
    var broadcastActive: Bool
    var secondsSinceLastFrame: TimeInterval
}

/// Pure decision logic for the car screen, in priority order. Kept separate so it's unit-tested.
enum CarScreenState {
    static let staleFrameSeconds: TimeInterval = 3

    static func resolve(_ input: CarScreenInputs) -> CarScreenContent {
        if !input.locationAuthorized {
            return .message(symbol: "location.slash.fill",
                            title: "Location access needed",
                            detail: "Open CarMirror on your iPhone and allow location. Video only shows while parked.")
        }
        if input.isMoving {
            return .message(symbol: "car.fill",
                            title: "Paused while driving",
                            detail: input.playback.isActive
                                ? "Audio keeps playing. Video returns when you park."
                                : "Video returns when you park.")
        }
        switch input.playback {
        case .loading(let title):
            return .message(symbol: "antenna.radiowaves.left.and.right", title: "Loading \(title)…", detail: nil)
        case .playing(let title):
            return .iptv(title: title)
        case .failed(let title, let message):
            return .message(symbol: "exclamationmark.triangle.fill", title: "Couldn't play \(title)", detail: message)
        case .idle:
            break
        }
        if !input.broadcastActive {
            return .message(symbol: "iphone",
                            title: "Nothing to show yet",
                            detail: "On your iPhone, start sharing in the Mirror tab or pick a channel in IPTV.")
        }
        if input.secondsSinceLastFrame > staleFrameSeconds {
            return .message(symbol: "hourglass",
                            title: "Waiting for your iPhone screen…",
                            detail: "Make sure your iPhone is unlocked.")
        }
        return .mirror
    }
}
