import UIKit
import AVFoundation
import Combine

/// Hosts an AVPlayerLayer for IPTV playback on the car screen.
final class PlayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

/// Large icon + title + detail, readable at a glance.
final class CarMessageView: UIView {
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        iconView.tintColor = .white
        iconView.contentMode = .scaleAspectFit
        iconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 44, weight: .semibold)

        titleLabel.font = .systemFont(ofSize: 24, weight: .bold)
        titleLabel.textColor = .white
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0

        detailLabel.font = .systemFont(ofSize: 17)
        detailLabel.textColor = UIColor(white: 1, alpha: 0.7)
        detailLabel.textAlignment = .center
        detailLabel.numberOfLines = 0

        let stack = UIStackView(arrangedSubviews: [iconView, titleLabel, detailLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 8
        stack.setCustomSpacing(16, after: iconView)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(symbol: String, title: String, detail: String?) {
        iconView.image = UIImage(systemName: symbol)
        titleLabel.text = title
        detailLabel.text = detail
        detailLabel.isHidden = detail == nil
    }
}

/// Car screen: IPTV if something is playing, otherwise the phone mirror, otherwise a status message.
/// Everything is blanked while the car is moving (see CarScreenState).
final class MirrorViewController: UIViewController {
    private let imageView = UIImageView()
    private let playerView = PlayerView()
    private let messageView = CarMessageView()
    private let titleBadge = UILabel()

    private var frameObserver: DarwinObserver?
    private var stateObserver: DarwinObserver?
    private var cancellables = Set<AnyCancellable>()
    private let decodeQueue = DispatchQueue(label: "carmirror.decode", qos: .userInteractive)
    private var decoding = false
    private var lastFrameDate = Date.distantPast
    private var staleTimer: Timer?
    private var content: CarScreenContent?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        imageView.contentMode = .scaleAspectFit
        playerView.playerLayer.videoGravity = .resizeAspect
        playerView.playerLayer.player = PlaybackCenter.shared.player

        titleBadge.font = .systemFont(ofSize: 15, weight: .semibold)
        titleBadge.textColor = .white
        titleBadge.backgroundColor = UIColor(white: 0, alpha: 0.6)
        titleBadge.layer.cornerRadius = 8
        titleBadge.layer.masksToBounds = true
        titleBadge.alpha = 0

        // Keep everything inside the CarPlay safe area so nothing sits under the sidebar.
        let safe = view.safeAreaLayoutGuide
        for fill in [imageView, playerView] as [UIView] {
            fill.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(fill)
            NSLayoutConstraint.activate([
                fill.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
                fill.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
                fill.topAnchor.constraint(equalTo: safe.topAnchor),
                fill.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            ])
        }
        messageView.translatesAutoresizingMaskIntoConstraints = false
        titleBadge.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(messageView)
        view.addSubview(titleBadge)
        NSLayoutConstraint.activate([
            messageView.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            messageView.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            messageView.widthAnchor.constraint(lessThanOrEqualTo: safe.widthAnchor, multiplier: 0.8),
            titleBadge.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            titleBadge.topAnchor.constraint(equalTo: safe.topAnchor, constant: 16),
            titleBadge.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -16),
        ])

        frameObserver = DarwinObserver(name: MirrorConfig.frameNotification) { [weak self] in self?.frameArrived() }
        stateObserver = DarwinObserver(name: MirrorConfig.stateNotification) { [weak self] in self?.render() }

        let driving = DrivingMonitor.shared
        Publishers.MergeMany(
            driving.$isMoving.map { _ in () }.eraseToAnyPublisher(),
            driving.$authorization.map { _ in () }.eraseToAnyPublisher(),
            PlaybackCenter.shared.$state.map { _ in () }.eraseToAnyPublisher()
        )
        .receive(on: DispatchQueue.main)  // @Published emits before the value is stored
        .sink { [weak self] in self?.render() }
        .store(in: &cancellables)

        driving.start()
        staleTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.render() }
        render()
    }

    deinit { staleTimer?.invalidate() }

    private func inputs(secondsSinceLastFrame: TimeInterval) -> CarScreenInputs {
        CarScreenInputs(locationAuthorized: DrivingMonitor.shared.isAuthorized,
                        isMoving: DrivingMonitor.shared.isMoving,
                        playback: PlaybackCenter.shared.state,
                        broadcastActive: FrameChannel.shared.isBroadcastActive,
                        secondsSinceLastFrame: secondsSinceLastFrame)
    }

    /// True if a fresh frame would be shown right now.
    private var wantsFrames: Bool { CarScreenState.resolve(inputs(secondsSinceLastFrame: 0)) == .mirror }

    private func frameArrived() {
        guard !decoding, wantsFrames else { return }
        decoding = true
        decodeQueue.async { [weak self] in
            let image = FrameChannel.shared.latestFrame().flatMap(UIImage.init(data:))?.preparingForDisplay()
            DispatchQueue.main.async {
                guard let self else { return }
                self.decoding = false
                guard let image, self.wantsFrames else { return }
                self.imageView.image = image
                self.lastFrameDate = Date()
                self.render()
            }
        }
    }

    private func render() {
        let new = CarScreenState.resolve(inputs(secondsSinceLastFrame: Date().timeIntervalSince(lastFrameDate)))
        guard new != content else { return }
        content = new

        switch new {
        case .mirror:
            show(imageView)
        case .iptv(let title):
            imageView.image = nil
            show(playerView)
            flashTitle(title)
        case .message(let symbol, let title, let detail):
            imageView.image = nil
            messageView.configure(symbol: symbol, title: title, detail: detail)
            show(messageView)
        }
    }

    private func show(_ visible: UIView) {
        for v in [imageView, playerView, messageView] as [UIView] { v.isHidden = v !== visible }
        if visible !== playerView { titleBadge.alpha = 0 }
    }

    /// Shows the channel name for 4 seconds when playback starts.
    private func flashTitle(_ title: String) {
        titleBadge.text = "  ▶︎ \(title)  "
        titleBadge.layer.removeAllAnimations()
        titleBadge.alpha = 1
        UIView.animate(withDuration: 0.5, delay: 4, options: [.beginFromCurrentState]) {
            self.titleBadge.alpha = 0
        }
    }
}
