//
//  PlaybackCenter.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  Owns the single AVPlayer that plays IPTV streams and publishes a simple playback
//  state (idle / loading / playing / failed). The phone's player sheet and the CarPlay
//  screen both attach to this same player, so the video plays once and appears on
//  both displays. `CarScreenState` reads the state to decide what the car shows.
//

// AVFoundation provides AVPlayer, AVPlayerItem and AVAudioSession.
import AVFoundation
// Combine provides ObservableObject / @Published for SwiftUI updates.
import Combine

/// The high-level playback status shown in the UI.
///
/// Each non-idle case carries the stream's title so screens can show the name.
/// `Equatable` lets SwiftUI and `onChange` detect changes.
enum PlaybackState: Equatable {
    /// Nothing selected; no stream loaded.
    case idle
    /// A stream was chosen and is buffering; no picture yet.
    case loading(title: String)
    /// Video/audio is actually running.
    case playing(title: String)
    /// The stream couldn't be played; `message` is a user-friendly reason.
    case failed(title: String, message: String)

    /// The stream title for any non-idle state, or `nil` when idle.
    var title: String? {
        switch self {
        case .idle: return nil
        case .loading(let title), .playing(let title): return title
        case .failed(let title, _): return title
        }
    }

    /// Loading or playing (i.e. sound may be coming out).
    /// The car screen uses this to say "Audio keeps playing" while driving.
    var isActive: Bool {
        switch self {
        case .loading, .playing: return true
        case .idle, .failed: return false
        }
    }
}

/// One shared AVPlayer, shown on both the phone and the car screen.
///
/// Threading: `play`, `stop` and the `@Published` values are used from the main thread
/// (SwiftUI). AVFoundation's KVO callbacks may arrive on other threads, so they are
/// hopped back to the main queue before touching state.
final class PlaybackCenter: ObservableObject {
    /// The app-wide instance, so the phone UI and CarPlay share one player.
    static let shared = PlaybackCenter()

    /// The one player. Views wrap it in `VideoPlayer` (phone) or an `AVPlayerLayer` (car).
    let player = AVPlayer()
    /// Current playback state; only this class changes it.
    @Published private(set) var state: PlaybackState = .idle
    /// ID of the stream now loaded, so lists can mark the "now playing" row.
    @Published private(set) var currentStreamID: String?
    /// Live KVO observations for the current item/player. Dropping a token from this
    /// array stops that observation, so clearing it detaches the previous stream.
    private var observations: [NSKeyValueObservation] = []

    /// Starts playing a stream, replacing whatever was playing before.
    /// - Parameters:
    ///   - url: the stream URL (HLS `.m3u8` for live TV, a file URL for movies).
    ///   - title: name shown in the UI and on the car screen.
    ///   - streamID: optional ID used to highlight the playing row in lists.
    /// - Side effects: activates the audio session and sets `state` to `.loading`.
    func play(url: URL, title: String, streamID: String? = nil) {
        // Use the "playback" audio category so sound keeps going with the silent switch
        // on and in the background (e.g. while video is blanked because the car moves).
        // Failures are ignored: playback still works, just with default audio behaviour.
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)

        // Stop listening to the previous stream so its late callbacks can't change state.
        observations.removeAll()
        let item = AVPlayerItem(url: url)
        // Show "Loading…" straight away; it becomes `.playing` once frames flow.
        state = .loading(title: title)
        currentStreamID = streamID

        // Watch the item's status to catch failures (bad URL, unsupported format, offline).
        // `[weak self]` avoids a retain cycle; the hop to the main queue is needed because
        // KVO fires on whatever thread AVFoundation changed the value on.
        observations.append(item.observe(\.status, options: [.new]) { [weak self] item, _ in
            DispatchQueue.main.async { self?.itemStatusChanged(item, title: title) }
        })
        // Watch the player's time-control status to learn when it really starts playing.
        observations.append(player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            DispatchQueue.main.async { self?.timeControlChanged(player, title: title) }
        })
        // Swap in the new item and start; reusing one AVPlayer keeps the attached
        // video layers on phone and car valid.
        player.replaceCurrentItem(with: item)
        player.play()
    }

    /// Stops playback completely and returns to `.idle`.
    /// Side effects: removes observers, pauses and unloads the item.
    func stop() {
        // Remove observers first so unloading the item doesn't trigger state changes.
        observations.removeAll()
        player.pause()
        player.replaceCurrentItem(with: nil)
        state = .idle
        currentStreamID = nil
    }

    /// Handles an item status change (main thread). Only failures matter here; success
    /// is detected through `timeControlChanged`.
    private func itemStatusChanged(_ item: AVPlayerItem, title: String) {
        // Ignore stale callbacks from an item that has already been replaced, and any
        // status other than `.failed`.
        guard item === player.currentItem, item.status == .failed else { return }
        state = .failed(title: title, message: Self.failureMessage(for: item.error))
        // Pause so the player stops retrying a stream that can't play.
        player.pause()
    }

    /// Handles a time-control status change (main thread). Moves `.loading` to `.playing`
    /// once the player is actually playing.
    private func timeControlChanged(_ player: AVPlayer, title: String) {
        // Only upgrade if we're still loading this same title (not a newer stream,
        // and not after a failure or stop), and the player is really playing.
        guard case .loading(let current) = state, current == title,
              player.timeControlStatus == .playing else { return }
        state = .playing(title: title)
    }

    /// Converts an AVFoundation error into a short, friendly message.
    /// - Parameter error: the item's error, possibly `nil`.
    /// - Returns: a network message if the error (or the error underneath it) is a
    ///   URL loading error; otherwise a "format can't be played" message.
    static func failureMessage(for error: Error?) -> String {
        // AVFoundation often wraps the real cause, so check both the top-level error
        // and its underlying error for the URL-loading (network) domain.
        let nsError = error as NSError?
        let underlying = nsError?.userInfo[NSUnderlyingErrorKey] as? NSError
        if nsError?.domain == NSURLErrorDomain || underlying?.domain == NSURLErrorDomain {
            return "Can't reach this stream. It may be offline, or your connection dropped."
        }
        // Anything else is most likely a codec/container problem (e.g. mkv).
        return "This stream or format can't be played on iPhone."
    }
}
