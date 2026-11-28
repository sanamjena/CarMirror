import AVFoundation
import Combine

enum PlaybackState: Equatable {
    case idle
    case loading(title: String)
    case playing(title: String)
    case failed(title: String, message: String)

    var title: String? {
        switch self {
        case .idle: return nil
        case .loading(let title), .playing(let title): return title
        case .failed(let title, _): return title
        }
    }

    /// Loading or playing (i.e. sound may be coming out).
    var isActive: Bool {
        switch self {
        case .loading, .playing: return true
        case .idle, .failed: return false
        }
    }
}

/// One shared AVPlayer, shown on both the phone and the car screen.
final class PlaybackCenter: ObservableObject {
    static let shared = PlaybackCenter()

    let player = AVPlayer()
    @Published private(set) var state: PlaybackState = .idle
    @Published private(set) var currentStreamID: String?
    private var observations: [NSKeyValueObservation] = []

    func play(url: URL, title: String, streamID: String? = nil) {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)

        observations.removeAll()
        let item = AVPlayerItem(url: url)
        state = .loading(title: title)
        currentStreamID = streamID

        observations.append(item.observe(\.status, options: [.new]) { [weak self] item, _ in
            DispatchQueue.main.async { self?.itemStatusChanged(item, title: title) }
        })
        observations.append(player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            DispatchQueue.main.async { self?.timeControlChanged(player, title: title) }
        })
        player.replaceCurrentItem(with: item)
        player.play()
    }

    func stop() {
        observations.removeAll()
        player.pause()
        player.replaceCurrentItem(with: nil)
        state = .idle
        currentStreamID = nil
    }

    private func itemStatusChanged(_ item: AVPlayerItem, title: String) {
        guard item === player.currentItem, item.status == .failed else { return }
        state = .failed(title: title, message: Self.failureMessage(for: item.error))
        player.pause()
    }

    private func timeControlChanged(_ player: AVPlayer, title: String) {
        guard case .loading(let current) = state, current == title,
              player.timeControlStatus == .playing else { return }
        state = .playing(title: title)
    }

    static func failureMessage(for error: Error?) -> String {
        let nsError = error as NSError?
        let underlying = nsError?.userInfo[NSUnderlyingErrorKey] as? NSError
        if nsError?.domain == NSURLErrorDomain || underlying?.domain == NSURLErrorDomain {
            return "Can't reach this stream. It may be offline, or your connection dropped."
        }
        return "This stream or format can't be played on iPhone."
    }
}
