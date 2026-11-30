//
//  SampleHandler.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026 (rewritten 30 November 2026 for the H.264 mirror)
//
//  Purpose:
//  The ReplayKit broadcast upload extension: iOS runs it in its own process while the user
//  shares the screen, and hands it every screen frame. Each frame is scaled to the car
//  display's size, H.264-encoded in hardware and sent to the app over a Unix socket
//  (MirrorStreamer). The extension is limited to about 50 MB of memory, which is why it
//  encodes instead of copying raw frames.
//
//  Adapted from DashMirror (https://github.com/developer2013/dashmirror),
//  Copyright (c) 2026 DashMirror contributors, MIT License. See THIRD_PARTY_NOTICES.md.
//

import CoreMedia
import ReplayKit

/// Receives screen frames from ReplayKit and streams them to the app.
final class SampleHandler: RPBroadcastSampleHandler {
    /// Encoder + socket; nil before start or if the App Group is missing.
    private var streamer: MirrorStreamer?
    /// Converts ReplayKit's host-time timestamps to nanoseconds.
    private var timebase = mach_timebase_info_data_t()

    /// The user started sharing: connect to the app and tell it sharing is on.
    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        mach_timebase_info(&timebase)
        guard let streamer = MirrorStreamer() else {
            finishBroadcastWithError(NSError(domain: "CarMirror", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "CarMirror's shared container is missing. Check the App Group in the entitlements.",
            ]))
            return
        }
        self.streamer = streamer
        streamer.start()
        FrameChannel.shared.setBroadcastActive(true)
    }

    /// After a pause (e.g. a phone call) a keyframe lets the car screen recover at once.
    override func broadcastResumed() {
        streamer?.encoder.requestKeyframe()
    }

    /// The user stopped sharing.
    override func broadcastFinished() {
        streamer?.stop()
        streamer = nil
        FrameChannel.shared.setBroadcastActive(false)
    }

    /// One screen frame (audio samples are ignored; iOS already plays app audio through CarPlay).
    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video, let streamer,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        // ReplayKit always delivers portrait pixels plus an EXIF orientation; the app rotates.
        let orientation = (CMGetAttachment(sampleBuffer, key: RPVideoSampleOrientationKey as CFString,
                                           attachmentModeOut: nil) as? NSNumber)?.uint8Value ?? 1
        let time = captureTime(of: sampleBuffer)
        // Release ReplayKit's temporary objects per frame to stay under the memory limit.
        autoreleasepool {
            streamer.push(pixelBuffer, orientation: orientation, captureTime: time)
        }
    }

    /// The frame's capture time on the shared clock, falling back to "now" if it looks wrong.
    private func captureTime(of sampleBuffer: CMSampleBuffer) -> UInt64 {
        let now = Mirror.now()
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard pts.isValid, timebase.denom != 0 else { return now }
        let ticks = CMClockConvertHostTimeToSystemUnits(pts)
        let nanos = ticks * UInt64(timebase.numer) / UInt64(timebase.denom)
        return nanos <= now && now - nanos < 2_000_000_000 ? nanos : now
    }
}
