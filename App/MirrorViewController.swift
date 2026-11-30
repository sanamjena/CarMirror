//
//  MirrorViewController.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  Everything drawn on the CarPlay screen. CarPlaySceneDelegate puts this view
//  controller in the CPWindow. It shows IPTV video if a channel is playing,
//  otherwise the latest mirrored iPhone frame, otherwise a large status message,
//  and blanks everything while the car is moving. The "what to show" decision
//  lives in CarScreenState (pure, unit-tested); this file only gathers the inputs
//  and switches the views.
//
import UIKit
import AVFoundation
import Combine

/// Hosts an AVPlayerLayer for IPTV playback on the car screen.
///
/// Overriding `layerClass` makes the view's own backing layer an `AVPlayerLayer`,
/// so the video automatically resizes with the view under Auto Layout; there's no
/// sublayer whose frame we'd have to update by hand.
final class PlayerView: UIView {
    /// Tells UIKit which CALayer subclass to create as this view's layer.
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    /// The backing layer, typed as `AVPlayerLayer`. The force cast is safe because
    /// `layerClass` above guarantees the type.
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

/// Large icon + title + detail, readable at a glance.
///
/// Used for every non-video state on the car screen ("Paused while driving",
/// "Loading…", "Couldn't play…", etc.). Large white text on black so a driver can
/// read it in a glance (docs/UX_AUDIT.md, C2).
final class CarMessageView: UIView {
    /// SF Symbol icon at the top.
    private let iconView = UIImageView()
    /// Bold headline, e.g. "Paused while driving".
    private let titleLabel = UILabel()
    /// Smaller, dimmer explanation under the title; hidden when there is none.
    private let detailLabel = UILabel()

    /// Builds the icon/title/detail stack in code (there is no storyboard).
    ///
    /// - Parameter frame: Initial frame; normally `.zero`, Auto Layout sizes the view.
    override init(frame: CGRect) {
        super.init(frame: frame)
        // Icon: white, big (44 pt) and semibold so it reads from the driver's seat.
        iconView.tintColor = .white
        iconView.contentMode = .scaleAspectFit
        iconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 44, weight: .semibold)

        // Title: 24 pt bold, centered, wraps onto as many lines as needed (0 = unlimited).
        titleLabel.font = .systemFont(ofSize: 24, weight: .bold)
        titleLabel.textColor = .white
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0

        // Detail: 17 pt, 70% white so it ranks visually below the title.
        detailLabel.font = .systemFont(ofSize: 17)
        detailLabel.textColor = UIColor(white: 1, alpha: 0.7)
        detailLabel.textAlignment = .center
        detailLabel.numberOfLines = 0

        // Stack the three vertically and center them; a bit more space under the icon.
        let stack = UIStackView(arrangedSubviews: [iconView, titleLabel, detailLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 8
        stack.setCustomSpacing(16, after: iconView)
        // Opt in to Auto Layout constraints instead of autoresizing masks.
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        // The stack fills this view, so this view's size is the stack's natural size.
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    /// Required by UIView for storyboard/XIB loading, which this app never uses.
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Updates the message shown.
    ///
    /// - Parameters:
    ///   - symbol: SF Symbol name for the icon.
    ///   - title: Headline text.
    ///   - detail: Optional explanation; `nil` hides the detail label entirely so
    ///     the stack doesn't leave an empty gap. Main thread only.
    func configure(symbol: String, title: String, detail: String?) {
        iconView.image = UIImage(systemName: symbol)
        titleLabel.text = title
        detailLabel.text = detail
        detailLabel.isHidden = detail == nil
    }
}

/// Car screen: IPTV if something is playing, otherwise the phone mirror, otherwise a status message.
/// Everything is blanked while the car is moving (see CarScreenState).
///
/// Holds three full-size views (mirror image, IPTV player, message) and shows
/// exactly one of them at a time. Re-evaluates what to show whenever a frame
/// arrives, the broadcast starts/stops, driving or location state changes,
/// playback changes, or once a second (to notice frames that stopped coming).
/// All UI work happens on the main thread; H.264 decoding happens in hardware inside
/// the video view's display layer.
final class MirrorViewController: UIViewController {
    /// Shows the mirrored iPhone screen (H.264, decoded in hardware).
    private let videoView = MirrorVideoView()
    /// Passes taps on the mirror to the iPhone ("Touch in the car", video mode only).
    /// Present only while the mirror is shown, so the driving lock also switches touch off.
    private let touchView = TouchForwardView()
    /// Shows IPTV video from the shared AVPlayer.
    private let playerView = PlayerView()
    /// Shows status messages (paused, loading, waiting, errors).
    private let messageView = CarMessageView()
    /// Small "▶︎ Channel name" pill flashed in the corner when IPTV starts.
    private let titleBadge = UILabel()

    /// Listens for the extension's "broadcast started/stopped" Darwin notification.
    private var stateObserver: DarwinObserver?
    /// Keeps the Combine subscriptions alive; they are cancelled when this is freed.
    private var cancellables = Set<AnyCancellable>()
    /// True while the video view is attached to the decoder (only while the mirror shows).
    private var videoAttached = false
    /// Repeating 1 s timer that re-renders, so a stalled broadcast is detected even
    /// when no notification arrives.
    private var staleTimer: Timer?
    /// What is currently shown; nil before the first render. Used to skip redundant work.
    private var content: CarScreenContent?

    /// Builds the views, starts the observers and draws the first state.
    ///
    /// Called once, on the main thread, when the view is first loaded into the CPWindow.
    override func viewDidLoad() {
        super.viewDidLoad()
        // Black around and behind letterboxed video, and as the "blank" look.
        view.backgroundColor = .black

        // Fit the whole frame inside the view without cropping (letterbox if needed).
        // Same for video: keep the aspect ratio, never crop.
        playerView.playerLayer.videoGravity = .resizeAspect
        // Attach the app-wide AVPlayer, so the channel picked on the phone plays here too.
        playerView.playerLayer.player = PlaybackCenter.shared.player

        // Channel-name badge: semi-transparent dark pill with rounded corners.
        titleBadge.font = .systemFont(ofSize: 15, weight: .semibold)
        titleBadge.textColor = .white
        titleBadge.backgroundColor = UIColor(white: 0, alpha: 0.6)
        titleBadge.layer.cornerRadius = 8
        // Clip the background to the rounded corners.
        titleBadge.layer.masksToBounds = true
        // Invisible until flashTitle(_:) fades it in.
        titleBadge.alpha = 0

        // Keep everything inside the CarPlay safe area so nothing sits under the sidebar.
        // CarPlay draws its own dock/sidebar and status bar over part of the CPWindow;
        // the safe area is the part that's actually visible (docs/UX_AUDIT.md, C1).
        let safe = view.safeAreaLayoutGuide
        // The image and player views both fill the safe area exactly.
        for fill in [videoView, playerView, touchView] as [UIView] {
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
        // Added after the video views, so they sit on top of them.
        view.addSubview(messageView)
        view.addSubview(titleBadge)
        NSLayoutConstraint.activate([
            // Message: centered in the safe area, at most 80% of its width so lines wrap nicely.
            messageView.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            messageView.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            messageView.widthAnchor.constraint(lessThanOrEqualTo: safe.widthAnchor, multiplier: 0.8),
            // Badge: top-left corner with a 16 pt margin, never wider than the safe area.
            titleBadge.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            titleBadge.topAnchor.constraint(equalTo: safe.topAnchor, constant: 16),
            titleBadge.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -16),
        ])

        // Cross-process signals from the broadcast extension (handlers run on main).
        // `[weak self]` so the observers don't keep this controller alive.
        // Touch: car-screen points are mapped onto the iPhone screen through the video view,
        // which knows how the picture is rotated and where it sits.
        touchView.mapToPhone = { [weak self] point in
            guard let self else { return nil }
            return self.videoView.phonePoint(forViewPoint: self.touchView.convert(point, to: self.videoView))
        }
        touchView.onTouch = { contact, point in TouchForwarder.shared.send(contact: contact, at: point) }
        // Picture size and rotation come from the decoder.
        let hub = MirrorHub.shared
        hub.$videoSize.receive(on: DispatchQueue.main)
            .sink { [weak self] size in self?.videoView.videoSize = size }
            .store(in: &cancellables)
        hub.$orientation.receive(on: DispatchQueue.main)
            .sink { [weak self] orientation in self?.videoView.orientation = orientation }
            .store(in: &cancellables)
        TouchForwarder.shared.objectWillChange.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateTouch() }
            .store(in: &cancellables)
        stateObserver = DarwinObserver(name: MirrorConfig.stateNotification) { [weak self] in self?.render() }

        // Re-render whenever moving/parked, location permission or IPTV state changes.
        // Each publisher is mapped to `Void` (we only care THAT something changed, and
        // render() reads the current values itself) and type-erased so the three can be merged.
        let driving = DrivingMonitor.shared
        Publishers.MergeMany(
            driving.$isMoving.map { _ in () }.eraseToAnyPublisher(),
            driving.$authorization.map { _ in () }.eraseToAnyPublisher(),
            PlaybackCenter.shared.$state.map { _ in () }.eraseToAnyPublisher()
        )
        // An @Published property emits in its `willSet`, i.e. BEFORE the new value is
        // stored. render() reads the properties directly, so reading synchronously would
        // see the old value. Hopping to the main queue runs render() a moment later,
        // after the store, and also guarantees UIKit is touched on the main thread.
        .receive(on: DispatchQueue.main)  // @Published emits before the value is stored
        .sink { [weak self] in self?.render() }
        .store(in: &cancellables)

        // Begin GPS speed monitoring (asks for location permission if not decided yet).
        driving.start()
        // Once a second, re-check: this is how "Waiting for your iPhone screen…" appears
        // when frames stop (e.g. phone locked) even though no event fires.
        staleTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.render() }
        // Draw the initial state right away.
        render()
    }

    /// Stops the repeating timer when the controller is freed (on CarPlay disconnect).
    /// A scheduled Timer is kept alive by the run loop, so it must be invalidated explicitly.
    deinit {
        staleTimer?.invalidate()
        // Stop feeding a layer that's about to go away.
        MirrorHub.shared.detach(videoView.displayLayer)
    }

    /// Gathers the current state of the app into the value CarScreenState decides from.
    ///
    /// - Parameter secondsSinceLastFrame: How old the frame on screen is.
    /// - Returns: A snapshot of location permission, motion, IPTV state and broadcast flag.
    private func inputs(secondsSinceLastFrame: TimeInterval) -> CarScreenInputs {
        CarScreenInputs(locationAuthorized: DrivingMonitor.shared.isAuthorized,
                        isMoving: DrivingMonitor.shared.isMoving,
                        playback: PlaybackCenter.shared.state,
                        broadcastActive: FrameChannel.shared.isBroadcastActive,
                        secondsSinceLastFrame: secondsSinceLastFrame)
    }

    /// Tells the extension the car display's size in pixels, so it encodes at exactly that size.
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let scale = view.window?.screen.scale ?? traitCollection.displayScale
        MirrorHub.shared.setCarPixelSize(CGSize(width: videoView.bounds.width * scale,
                                                height: videoView.bounds.height * scale))
    }

    /// Decides what the car screen should show now and switches views if it changed.
    ///
    /// Called from many places (notifications, Combine, the 1 s timer); main thread only.
    private func render() {
        // Let the pure, unit-tested state logic decide, using the real frame age.
        let new = CarScreenState.resolve(inputs(secondsSinceLastFrame: MirrorHub.shared.secondsSinceLastFrame))
        // Same as what's already on screen: do nothing. This keeps the 1 s timer cheap
        // and stops the IPTV title badge from re-flashing every second.
        guard new != content else { return }
        content = new

        switch new {
        case .mirror:
            show(videoView)
        case .iptv(let title):
            show(playerView)
            // Briefly show which channel is playing (docs/UX_AUDIT.md, C6).
            flashTitle(title)
        case .message(let symbol, let title, let detail):
            messageView.configure(symbol: symbol, title: title, detail: detail)
            show(messageView)
        }
    }

    /// Shows one of the three content views and hides the other two.
    ///
    /// - Parameter visible: The view to show (`videoView`, `playerView` or `messageView`).
    private func show(_ visible: UIView) {
        // `!==` compares object identity: hide every view that isn't the chosen one.
        for v in [videoView, playerView, messageView] as [UIView] { v.isHidden = v !== visible }
        // The channel badge belongs to IPTV only; hide it instantly for other states.
        if visible !== playerView { titleBadge.alpha = 0 }
        // Decode only while the mirror is on screen. Detaching also clears the last picture,
        // so nothing stale remains, e.g. once the car moves.
        let wantsVideo = visible === videoView
        if wantsVideo != videoAttached {
            videoAttached = wantsVideo
            if wantsVideo { MirrorHub.shared.attach(videoView.displayLayer) } else { MirrorHub.shared.detach(videoView.displayLayer) }
        }
        updateTouch()
    }

    /// Lets taps through to the iPhone only while the mirror shows and touch is ready.
    /// Lifting first guarantees the iPhone never keeps a finger "down" when touch goes away.
    private func updateTouch() {
        let active = content == .mirror && TouchForwarder.shared.isActive
        if !active { touchView.liftAll() }
        touchView.isHidden = !active
        touchView.isUserInteractionEnabled = active
    }

    /// Shows the channel name for 4 seconds when playback starts.
    ///
    /// - Parameter title: The channel or movie name.
    ///
    /// Makes the badge fully visible now, then fades it out over 0.5 s after a 4 s delay.
    private func flashTitle(_ title: String) {
        // Spaces pad the text inside the pill since UILabel has no built-in padding.
        titleBadge.text = "  ▶︎ \(title)  "
        // Cancel a fade still pending from a previous channel so it can't hide this one early.
        titleBadge.layer.removeAllAnimations()
        titleBadge.alpha = 1
        // `.beginFromCurrentState` starts the fade from whatever is on screen right now.
        UIView.animate(withDuration: 0.5, delay: 4, options: [.beginFromCurrentState]) {
            self.titleBadge.alpha = 0
        }
    }
}
