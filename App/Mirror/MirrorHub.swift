//
//  MirrorHub.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 30 November 2026
//
//  Purpose:
//  Connects the mirror pieces in the app: starts the socket receiver at launch, feeds the
//  pipeline, publishes the picture's size and orientation for the car screen, and sends the
//  extension the car display's pixel size so it encodes at exactly that size.
//

import AVFoundation
import Combine
import ImageIO

/// The app's mirror coordinator (main thread).
final class MirrorHub: ObservableObject {
    /// The one hub.
    static let shared = MirrorHub()

    /// Size of the received picture in pixels (portrait buffer), zero before the first keyframe.
    @Published private(set) var videoSize: CGSize = .zero
    /// How the picture must be rotated to appear upright.
    @Published private(set) var orientation: CGImagePropertyOrientation = .up
    /// Why the receiver couldn't start, if it couldn't (e.g. App Group missing).
    private(set) var receiverError: String?

    /// The decoder pipeline.
    let pipeline = MirrorPipeline()
    private var receiver: MirrorReceiver?
    /// The car display's size in pixels, once known.
    private var carPixelSize: CGSize?

    /// Seconds since the last frame from the extension (infinity if none).
    var secondsSinceLastFrame: TimeInterval { pipeline.secondsSinceLastFrame }

    /// Starts listening for the extension. Safe to call more than once.
    func start() {
        guard receiver == nil else { return }
        guard let path = Mirror.socketPath else {
            receiverError = "App Group \(MirrorConfig.appGroup) missing"
            MirrorLog.write("Mirror: \(receiverError!)")
            return
        }
        let receiver = MirrorReceiver(path: path)
        let pipeline = pipeline
        pipeline.requestKeyframe = { receiver.send(.requestKeyframe) }
        pipeline.onOrientation = { [weak self] raw in
            DispatchQueue.main.async { self?.orientation = CGImagePropertyOrientation(rawValue: UInt32(raw)) ?? .up }
        }
        pipeline.onDimensions = { [weak self] width, height in
            DispatchQueue.main.async { self?.videoSize = CGSize(width: width, height: height) }
        }
        receiver.onMessage = { client, header, payload in
            pipeline.handle(client: client, header: header, payload: payload)
        }
        receiver.onClient = { [weak self] client, connected in
            guard connected else { return }
            pipeline.reset(client: client)
            DispatchQueue.main.async { self?.sendSettings() }
        }
        receiverError = receiver.start()
        self.receiver = receiver
    }

    /// Starts showing the mirror in `layer`.
    func attach(_ layer: AVSampleBufferDisplayLayer) { pipeline.attach(layer) }
    /// Stops showing the mirror in `layer`.
    func detach(_ layer: AVSampleBufferDisplayLayer) { pipeline.detach(layer) }

    /// The car display's pixel size: the extension then encodes at that size.
    func setCarPixelSize(_ size: CGSize) {
        guard size.width > 0, size.height > 0, size != carPixelSize else { return }
        carPixelSize = size
        sendSettings()
    }

    /// The settings for the current car display (or the defaults).
    static func settings(forCarPixelSize size: CGSize?) -> MirrorSettings {
        guard let size else { return .standard }
        var settings = MirrorSettings.standard
        settings.maxLongSide = Int(max(size.width, size.height).rounded())
        settings.maxShortSide = Int(min(size.width, size.height).rounded())
        return settings
    }

    /// Sends the current settings to the extension.
    private func sendSettings() {
        receiver?.send(.configure, payload: Self.settings(forCarPixelSize: carPixelSize).payload)
    }
}
