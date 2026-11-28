import AVFoundation
import Combine

/// One shared AVPlayer, shown on both the phone and the car screen.
final class PlaybackCenter: ObservableObject {
    static let shared = PlaybackCenter()
    static let didChange = Notification.Name("PlaybackCenterDidChange")

    let player = AVPlayer()
    @Published private(set) var nowPlaying: String?

    func play(url: URL, title: String) {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        player.play()
        nowPlaying = title
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        nowPlaying = nil
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }
}
