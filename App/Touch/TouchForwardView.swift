//
//  TouchForwardView.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 30 November 2026
//
//  Purpose:
//  A transparent layer over the mirror on the car screen that turns one finger's touches into
//  "finger down at (x, y)" / "finger up" events for the iPhone. Points are mapped from the car
//  screen onto the iPhone screen (0…1) by the caller; touches outside the picture are ignored.
//
//  Adapted from DashMirror (https://github.com/developer2013/dashmirror),
//  Copyright (c) 2026 DashMirror contributors, MIT License. See THIRD_PARTY_NOTICES.md.
//

import UIKit

/// Captures one finger on the car screen and reports it in iPhone-screen coordinates.
final class TouchForwardView: UIView {
    /// Maps a point in this view to the iPhone screen (fractions 0…1), or nil outside the picture.
    var mapToPhone: ((CGPoint) -> CGPoint?)?
    /// Finger down/moving (true) or lifted (false) at an iPhone-screen point.
    var onTouch: ((Bool, CGPoint) -> Void)?

    /// The one touch being followed (head units often deliver only one finger anyway).
    private weak var tracked: UITouch?
    /// Last point sent, so lifting happens where the finger was, and repeats aren't sent.
    private var lastPhonePoint: CGPoint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isMultipleTouchEnabled = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard tracked == nil, let touch = touches.first,
              let point = mapToPhone?(touch.location(in: self)) else { return }
        tracked = touch
        lastPhonePoint = point
        onTouch?(true, point)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = tracked, touches.contains(touch),
              let point = mapToPhone?(touch.location(in: self)), point != lastPhonePoint else { return }
        lastPhonePoint = point
        onTouch?(true, point)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { lift(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { lift(touches) }

    /// Lifts the finger if one is down (e.g. when touch is switched off or the car moves).
    func liftAll() {
        if tracked != nil, let point = lastPhonePoint { onTouch?(false, point) }
        tracked = nil
        lastPhonePoint = nil
    }

    /// Lifts the finger if it's the tracked one.
    private func lift(_ touches: Set<UITouch>) {
        guard let touch = tracked, touches.contains(touch) else { return }
        if let point = lastPhonePoint { onTouch?(false, point) }
        tracked = nil
        lastPhonePoint = nil
    }
}
