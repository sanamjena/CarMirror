import UIKit
import AVFoundation

/// Hosts an AVPlayerLayer for IPTV playback on the car screen.
final class PlayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

/// Car screen: plays IPTV if something is playing, otherwise shows the phone mirror.
/// Everything is blanked while the car is moving.
final class MirrorViewController: UIViewController {
    private let imageView = UIImageView()
    private let playerView = PlayerView()
    private let statusLabel = UILabel()
    private var frameObserver: DarwinObserver?
    private var stateObserver: DarwinObserver?
    private let decodeQueue = DispatchQueue(label: "carmirror.decode")
    private var decoding = false
    private var lastFrameDate = Date.distantPast
    private var staleTimer: Timer?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        imageView.contentMode = .scaleAspectFit
        imageView.frame = view.bounds
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(imageView)

        playerView.frame = view.bounds
        playerView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        playerView.playerLayer.videoGravity = .resizeAspect
        playerView.playerLayer.player = PlaybackCenter.shared.player
        playerView.isHidden = true
        view.addSubview(playerView)

        statusLabel.textColor = .white
        statusLabel.font = .systemFont(ofSize: 22, weight: .semibold)
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(statusLabel)
        NSLayoutConstraint.activate([
            statusLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            statusLabel.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, multiplier: 0.8),
        ])

        frameObserver = DarwinObserver(name: MirrorConfig.frameNotification) { [weak self] in
            self?.frameArrived()
        }
        stateObserver = DarwinObserver(name: MirrorConfig.stateNotification) { [weak self] in
            self?.updateStatus()
        }
        NotificationCenter.default.addObserver(self, selector: #selector(playbackChanged),
                                               name: PlaybackCenter.didChange, object: nil)
        DrivingMonitor.shared.onChange = { [weak self] in self?.updateStatus() }
        DrivingMonitor.shared.start()

        staleTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.updateStatus()
        }
        updateStatus()
    }

    deinit { staleTimer?.invalidate() }

    @objc private func playbackChanged() { updateStatus() }

    private func frameArrived() {
        guard !decoding, !DrivingMonitor.shared.isMoving,
              PlaybackCenter.shared.nowPlaying == nil else { return }
        decoding = true
        decodeQueue.async { [weak self] in
            let image = FrameChannel.shared.latestFrame()
                .flatMap(UIImage.init(data:))?
                .preparingForDisplay()
            DispatchQueue.main.async {
                guard let self else { return }
                self.decoding = false
                guard let image, !DrivingMonitor.shared.isMoving else { return }
                self.imageView.image = image
                self.lastFrameDate = Date()
                self.updateStatus()
            }
        }
    }

    private func updateStatus() {
        let monitor = DrivingMonitor.shared
        let iptvPlaying = PlaybackCenter.shared.nowPlaying != nil
        let message: String?
        if !monitor.isAuthorized {
            message = "Allow location access in CarMirror on your iPhone.\nThe mirror only works while parked."
        } else if monitor.isMoving {
            message = "Paused while driving"
        } else if iptvPlaying {
            message = nil
        } else if !FrameChannel.shared.isBroadcastActive {
            message = "Start the broadcast in CarMirror on your iPhone"
        } else if Date().timeIntervalSince(lastFrameDate) > 3 {
            message = "Waiting for screen…"
        } else {
            message = nil
        }
        statusLabel.text = message
        statusLabel.isHidden = message == nil
        playerView.isHidden = message != nil || !iptvPlaying
        imageView.isHidden = message != nil || iptvPlaying
        if !imageView.isHidden { return }
        imageView.image = nil
    }
}
