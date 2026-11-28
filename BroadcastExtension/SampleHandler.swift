import ReplayKit
import CoreImage
import ImageIO

/// Captures the whole screen and publishes throttled, downscaled JPEG frames.
/// Broadcast extensions have a ~50 MB memory limit, so frames are kept small.
final class SampleHandler: RPBroadcastSampleHandler {
    private let ciContext = CIContext()
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private let minInterval = 1.0 / Double(MirrorConfig.maxFPS)
    private var lastFrameTime: CFTimeInterval = 0

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        FrameChannel.shared.setBroadcastActive(true)
    }

    override func broadcastFinished() {
        FrameChannel.shared.setBroadcastActive(false)
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with type: RPSampleBufferType) {
        guard type == .video else { return }
        let now = CACurrentMediaTime()
        guard now - lastFrameTime >= minInterval,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastFrameTime = now

        var orientation = CGImagePropertyOrientation.up
        if let raw = CMGetAttachment(sampleBuffer, key: RPVideoSampleOrientationKey as CFString,
                                     attachmentModeOut: nil) as? NSNumber,
           let o = CGImagePropertyOrientation(rawValue: raw.uint32Value) {
            orientation = o
        }

        var image = CIImage(cvPixelBuffer: pixelBuffer).oriented(orientation)
        let longEdge = max(image.extent.width, image.extent.height)
        let scale = min(1, MirrorConfig.maxLongEdge / longEdge)
        if scale < 1 { image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) }

        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        let options: [CIImageRepresentationOption: Any] = [quality: MirrorConfig.jpegQuality]
        if let jpeg = ciContext.jpegRepresentation(of: image, colorSpace: colorSpace, options: options) {
            FrameChannel.shared.publish(frame: jpeg)
        }
    }
}
