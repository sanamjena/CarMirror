import CoreGraphics

enum MirrorConfig {
    static let appGroup = "group.com.example.carmirror"
    static let broadcastExtensionID = "com.example.carmirror.broadcast"
    static let maxFPS = 15
    static let maxLongEdge: CGFloat = 1280
    static let jpegQuality: CGFloat = 0.55
    static let frameNotification = "com.example.carmirror.frame"
    static let stateNotification = "com.example.carmirror.state"
    /// Speed (m/s) above which the car screen is blanked (~8 km/h).
    static let movingSpeed: Double = 2.2

    /// Scale factor that fits a frame's long edge within `maxLongEdge` (never upscales).
    static func frameScale(width: CGFloat, height: CGFloat) -> CGFloat {
        let longEdge = max(width, height)
        guard longEdge > 0 else { return 1 }
        return min(1, maxLongEdge / longEdge)
    }
}
