//
//  SampleHandler.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  The ReplayKit broadcast upload extension: a separate small process that iOS
//  starts when the user taps "Start Broadcast". It receives every screen frame,
//  keeps about 15 per second, rotates and shrinks them, encodes them as JPEG and
//  hands them to the main app through FrameChannel (App Group file + Darwin
//  notification). The app then draws them on the CarPlay screen.
//
import ReplayKit
import CoreImage
import ImageIO

/// Captures the whole screen and publishes throttled, downscaled JPEG frames.
/// Broadcast extensions have a ~50 MB memory limit, so frames are kept small.
///
/// iOS creates this class (named as the extension's principal class) and calls its
/// overrides on a ReplayKit-owned background thread. If the extension exceeds its
/// memory limit iOS kills it and the broadcast stops, which is why work per frame
/// is kept minimal and objects are reused.
final class SampleHandler: RPBroadcastSampleHandler {
    /// Core Image context used for JPEG encoding. Creating a CIContext is expensive,
    /// so one is made once and reused for every frame.
    private let ciContext = CIContext()
    /// sRGB color space for the JPEG output. Force-unwrapped because sRGB is
    /// always available on iOS.
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    /// Minimum seconds between published frames (1/15 s at the default 15 fps).
    private let minInterval = 1.0 / Double(MirrorConfig.maxFPS)
    /// Time the last frame was published, from `CACurrentMediaTime()` (seconds since boot).
    private var lastFrameTime: CFTimeInterval = 0

    /// Called when the user starts the broadcast.
    ///
    /// - Parameter setupInfo: Optional data from a setup UI extension (CarMirror has none).
    ///
    /// Sets the shared "broadcast active" flag (which also deletes any old frame) and
    /// notifies the app so the phone and car screens update immediately.
    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        FrameChannel.shared.setBroadcastActive(true)
    }

    /// Called when the broadcast is stopped (by the user or the system).
    /// Clears the shared flag and notifies the app, which shows "Nothing to show yet".
    override func broadcastFinished() {
        FrameChannel.shared.setBroadcastActive(false)
    }

    /// Called by ReplayKit for every captured buffer: screen video, app audio and mic audio.
    ///
    /// - Parameters:
    ///   - sampleBuffer: The captured media.
    ///   - type: Which kind of buffer it is.
    ///
    /// Side effect: at most `maxFPS` times a second, writes a JPEG via FrameChannel.
    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with type: RPSampleBufferType) {
        // Only the picture is mirrored; audio buffers are ignored.
        guard type == .video else { return }
        // Throttle: ReplayKit may deliver up to 60 fps. Dropping frames that arrive
        // sooner than `minInterval` after the last one keeps CPU, battery, heat and
        // memory low, well inside the extension's ~50 MB limit.
        let now = CACurrentMediaTime()
        guard now - lastFrameTime >= minInterval,
              // The raw pixels of the frame; skip the buffer if it has none.
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastFrameTime = now

        // ReplayKit always captures in the device's native (portrait) layout and attaches
        // the real orientation separately. Read it so landscape apps (e.g. full-screen
        // YouTube) appear the right way up on the wide car screen. Defaults to `.up`.
        var orientation = CGImagePropertyOrientation.up
        if let raw = CMGetAttachment(sampleBuffer, key: RPVideoSampleOrientationKey as CFString,
                                     attachmentModeOut: nil) as? NSNumber,
           let o = CGImagePropertyOrientation(rawValue: raw.uint32Value) {
            orientation = o
        }

        // Wrap the pixels in a CIImage (no copy yet) and rotate it upright.
        var image = CIImage(cvPixelBuffer: pixelBuffer).oriented(orientation)
        // Shrink so the long edge is at most `maxLongEdge` (1280 px). A full-resolution
        // iPhone frame is several times larger and would cost far more memory and time.
        let scale = MirrorConfig.frameScale(width: image.extent.width, height: image.extent.height)
        if scale < 1 { image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) }

        // Core Image takes the JPEG quality as an option keyed by ImageIO's constant.
        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        let options: [CIImageRepresentationOption: Any] = [quality: MirrorConfig.jpegQuality]
        // Render and encode in one step. Returns nil on failure; that frame is just skipped.
        if let jpeg = ciContext.jpegRepresentation(of: image, colorSpace: colorSpace, options: options) {
            // Write frame.jpg to the App Group and post the "new frame" Darwin notification.
            FrameChannel.shared.publish(frame: jpeg)
        }
    }
}
