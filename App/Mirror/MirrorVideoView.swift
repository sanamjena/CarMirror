//
//  MirrorVideoView.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 30 November 2026
//
//  Purpose:
//  Shows the decoded mirror on the car screen. The extension always sends a portrait buffer
//  plus an orientation; this view rotates the display layer so the picture is upright, fits
//  it into the view without cropping, and maps a point on the car screen back to the iPhone
//  screen (needed for "Touch in the car").
//
//  Adapted from DashMirror (https://github.com/developer2013/dashmirror),
//  Copyright (c) 2026 DashMirror contributors, MIT License. See THIRD_PARTY_NOTICES.md.
//  Changes: fit only (no zoom, pan, picture formats or blurred background).
//

import AVFoundation
import ImageIO
import UIKit

/// The mirror picture on the car screen.
final class MirrorVideoView: UIView {
    /// Hardware-decoding layer fed by MirrorPipeline.
    let displayLayer = AVSampleBufferDisplayLayer()

    /// How the portrait buffer must be rotated to be upright.
    var orientation: CGImagePropertyOrientation = .up {
        didSet { if orientation != oldValue { setNeedsLayout() } }
    }
    /// Size of the portrait buffer in pixels.
    var videoSize: CGSize = .zero {
        didSet { if videoSize != oldValue { setNeedsLayout() } }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        clipsToBounds = true
        isUserInteractionEnabled = false
        // The layer is sized to the picture below, so "resize" never distorts it.
        displayLayer.videoGravity = .resize
        displayLayer.backgroundColor = UIColor.black.cgColor
        layer.addSublayer(displayLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Fits the rotated picture into the view, centered.
    override func layoutSubviews() {
        super.layoutSubviews()
        let (angle, swapsSides) = Self.rotation(for: orientation)
        let shown = swapsSides ? CGSize(width: videoSize.height, height: videoSize.width) : videoSize
        let content = Self.aspectFit(shown, in: bounds.size)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // The layer keeps the buffer's own (portrait) proportions; the transform rotates it.
        displayLayer.setAffineTransform(.identity)
        displayLayer.bounds = CGRect(origin: .zero,
                                     size: swapsSides ? CGSize(width: content.height, height: content.width) : content)
        displayLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        displayLayer.setAffineTransform(CGAffineTransform(rotationAngle: angle))
        CATransaction.commit()
    }

    /// Where a point in this view lands on the iPhone screen, as fractions 0…1 of the portrait
    /// screen ((0, 0) = top left). Nil outside the picture (e.g. on the black bars).
    func phonePoint(forViewPoint point: CGPoint) -> CGPoint? {
        guard videoSize.width > 0, videoSize.height > 0 else { return nil }
        // Undo the rotation by converting into the layer's own coordinate space.
        let local = displayLayer.convert(point, from: layer)
        let size = displayLayer.bounds.size
        guard size.width > 0, size.height > 0 else { return nil }
        let result = CGPoint(x: local.x / size.width, y: local.y / size.height)
        guard (0...1).contains(result.x), (0...1).contains(result.y) else { return nil }
        return result
    }

    /// Rotation for an EXIF orientation, and whether width and height swap.
    static func rotation(for orientation: CGImagePropertyOrientation) -> (angle: CGFloat, swapsSides: Bool) {
        switch orientation {
        case .right, .rightMirrored: return (-.pi / 2, true)
        case .left, .leftMirrored: return (.pi / 2, true)
        case .down, .downMirrored: return (.pi, false)
        default: return (0, false)
        }
    }

    /// The largest size with `size`'s proportions that fits in `area` (area itself if unknown).
    static func aspectFit(_ size: CGSize, in area: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0, area.width > 0, area.height > 0 else { return area }
        let scale = min(area.width / size.width, area.height / size.height)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }
}
