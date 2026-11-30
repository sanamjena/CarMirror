//
//  MirrorEncoder.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 30 November 2026
//
//  Purpose:
//  Hardware H.264 encoder (VideoToolbox) for the iPhone screen. Runs in the broadcast
//  extension, which iOS limits to about 50 MB of memory. It scales each frame down to the
//  car display's size BEFORE encoding, which saves memory in the encoder and bytes on the
//  socket. For low latency it uses low-latency rate control, real-time mode, no B-frames
//  (no reordering), a keyframe every 2 s, and an immediate keyframe when the app asks.
//
//  Adapted from DashMirror (https://github.com/developer2013/dashmirror),
//  Copyright (c) 2026 DashMirror contributors, MIT License. See THIRD_PARTY_NOTICES.md.
//  Changes: no black-border cropping; NSLock-protected counters instead of the
//  Synchronization framework's Atomic (which needs iOS 18).
//

import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

/// Encodes screen frames to H.264.
final class MirrorEncoder {
    /// One encoded frame, ready to send.
    struct Output {
        /// SPS/PPS, only on keyframes.
        var parameterSets: [Data]?
        /// Size of each NAL unit's length prefix (usually 4).
        var nalLength: UInt8
        /// The frame in AVCC format (length-prefixed NAL units).
        var data: Data
        var keyframe: Bool
        var captureTime: UInt64
        var orientation: UInt8
    }

    /// A size in pixels.
    struct PixelSize: Equatable, CustomStringConvertible {
        var width: Int
        var height: Int
        static let zero = PixelSize(width: 0, height: 0)
        var description: String { "\(width)x\(height)" }
    }

    /// At most this many frames inside the encoder at once; beyond that, frames are skipped.
    private static let maxInFlight = 4

    /// Called with each encoded frame, on a VideoToolbox thread.
    var onOutput: ((Output) -> Void)?

    /// Guards the session and settings.
    private let lock = NSLock()
    /// Guards the small counters below. Separate from `lock` because VideoToolbox can call the
    /// output handler synchronously INSIDE EncodeFrame, while `lock` is held (NSLock isn't recursive).
    private let flagLock = NSLock()
    private var settings: MirrorSettings
    private var session: VTCompressionSession?
    private var transfer: VTPixelTransferSession?
    private var pool: CVPixelBufferPool?
    private var size = PixelSize.zero
    private var sourceFormat: OSType = 0
    private var lastAccepted: UInt64 = 0
    /// Without the low-latency encoder (e.g. the simulator), encoders hold frames back for
    /// look-ahead; then output is forced after every frame.
    private var completeEachFrame = false
    // Protected by `flagLock`:
    private var forceKeyframe = true
    private var inFlight = 0
    private var lastOutput: UInt64 = 0

    /// Creates an encoder; the session is built on the first frame.
    init(settings: MirrorSettings) {
        self.settings = settings
    }

    deinit { teardown() }

    /// Makes the next frame a keyframe (e.g. when the car screen reconnects).
    func requestKeyframe() {
        flagLock.withLock { forceKeyframe = true }
    }

    /// Applies new settings. Bitrate and frame rate change live; a new size rebuilds the
    /// session on the next frame.
    func update(_ new: MirrorSettings) {
        lock.lock()
        defer { lock.unlock() }
        guard new != settings else { return }
        settings = new
        MirrorLog.write("Encoder: new settings \(new)")
        guard let session else { return }
        Self.set(session, kVTCompressionPropertyKey_AverageBitRate, NSNumber(value: new.bitrate))
        Self.set(session, kVTCompressionPropertyKey_ExpectedFrameRate, NSNumber(value: new.frameRate))
        Self.set(session, kVTCompressionPropertyKey_MaxKeyFrameInterval, NSNumber(value: new.frameRate * 2))
    }

    /// Stops the encoder and frees its resources.
    func invalidate() {
        lock.lock()
        teardown()
        lock.unlock()
    }

    /// Encodes one screen frame (or skips it).
    /// - Parameters:
    ///   - orientation: the frame's CGImagePropertyOrientation, passed through to the app.
    ///   - backlog: messages still waiting to be written to the socket.
    /// - Returns: false if the frame was skipped.
    @discardableResult
    func encode(_ pixelBuffer: CVPixelBuffer, orientation: UInt8, captureTime: UInt64, backlog: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        // Limit the frame rate, with 10 % tolerance so slightly early frames aren't all dropped.
        let interval = 1_000_000_000 / UInt64(max(settings.frameRate, 1))
        if lastAccepted != 0, captureTime > lastAccepted, captureTime - lastAccepted < interval * 9 / 10 {
            return false
        }
        // Backlog: skip BEFORE encoding. Skipping an encoded frame would break every following
        // frame until the next keyframe.
        if backlog >= 3 { return false }
        let (busy, stalledSince) = flagLock.withLock { (inFlight >= Self.maxInFlight, lastOutput) }
        if busy {
            // Some encoders hold frames until more arrive; if fed nothing more, nothing ever comes
            // out. After 0.5 s without output, flush the held frames.
            guard let session, Mirror.now() > stalledSince + 500_000_000 else { return false }
            VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
        }

        let source = PixelSize(width: CVPixelBufferGetWidth(pixelBuffer), height: CVPixelBufferGetHeight(pixelBuffer))
        let format = CVPixelBufferGetPixelFormatType(pixelBuffer)
        let target = Self.targetSize(for: source, settings: settings)
        if session == nil || target != size || format != sourceFormat {
            guard rebuild(size: target, format: format) else { return false }
        }
        guard let session else { return false }

        var input = pixelBuffer
        if target != source {
            guard let scaled = scale(pixelBuffer) else { return false }
            input = scaled
        }

        lastAccepted = captureTime
        let force: Bool = flagLock.withLock {
            let value = forceKeyframe
            forceKeyframe = false
            inFlight += 1
            return value
        }
        let properties = force ? [kVTEncodeFrameOptionKey_ForceKeyFrame as String: true] as CFDictionary : nil
        let pts = CMTime(value: CMTimeValue(captureTime), timescale: 1_000_000_000)
        let status = VTCompressionSessionEncodeFrame(
            session, imageBuffer: input, presentationTimeStamp: pts,
            duration: .invalid, frameProperties: properties, infoFlagsOut: nil
        ) { [weak self] status, flags, sample in
            self?.finish(status: status, flags: flags, sample: sample, captureTime: captureTime, orientation: orientation)
        }
        guard status == noErr else {
            flagLock.withLock {
                inFlight -= 1
                forceKeyframe = true
            }
            MirrorLog.write("Encoder error: \(status)")
            if status == kVTInvalidSessionErr { teardown() }
            return false
        }
        if completeEachFrame {
            VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: pts)
        }
        return true
    }

    /// Target size: as large as the car display, never larger than the source, even sides
    /// (H.264 prefers that). Long and short side are handled separately because the source is
    /// portrait and only the app rotates it.
    static func targetSize(for source: PixelSize, settings: MirrorSettings) -> PixelSize {
        let long = Double(max(source.width, source.height))
        let short = Double(min(source.width, source.height))
        guard long > 0, short > 0 else { return source }
        let scale = min(1, Double(settings.maxLongSide) / long, Double(settings.maxShortSide) / short)
        func even(_ value: Double) -> Int { max(16, Int((value / 2).rounded()) * 2) }
        return PixelSize(width: even(Double(source.width) * scale), height: even(Double(source.height) * scale))
    }

    // MARK: Session

    /// (Re)creates the compression session, scaler and buffer pool for a new size or format.
    private func rebuild(size newSize: PixelSize, format: OSType) -> Bool {
        teardown()
        var created: VTCompressionSession?
        let lowLatency = [kVTVideoEncoderSpecification_EnableLowLatencyRateControl as String: true] as CFDictionary
        var status = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault, width: Int32(newSize.width), height: Int32(newSize.height),
            codecType: kCMVideoCodecType_H264, encoderSpecification: lowLatency, imageBufferAttributes: nil,
            compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &created)
        var isLowLatency = true
        if status != noErr || created == nil {
            // e.g. in the simulator: no low-latency encoder, so use the standard one.
            isLowLatency = false
            status = VTCompressionSessionCreate(
                allocator: kCFAllocatorDefault, width: Int32(newSize.width), height: Int32(newSize.height),
                codecType: kCMVideoCodecType_H264, encoderSpecification: nil, imageBufferAttributes: nil,
                compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &created)
        }
        guard status == noErr, let created else {
            MirrorLog.write("Encoder error: session \(newSize) not created (\(status))")
            return false
        }
        Self.set(created, kVTCompressionPropertyKey_RealTime, kCFBooleanTrue)
        Self.set(created, kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse)
        Self.set(created, kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_High_AutoLevel)
        Self.set(created, kVTCompressionPropertyKey_AverageBitRate, NSNumber(value: settings.bitrate))
        Self.set(created, kVTCompressionPropertyKey_ExpectedFrameRate, NSNumber(value: settings.frameRate))
        Self.set(created, kVTCompressionPropertyKey_MaxKeyFrameInterval, NSNumber(value: settings.frameRate * 2))
        Self.set(created, kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, NSNumber(value: 2))
        // Output every frame at once; hold nothing back for look-ahead (latency + stall protection).
        Self.set(created, kVTCompressionPropertyKey_MaxFrameDelayCount, NSNumber(value: 0))
        VTCompressionSessionPrepareToEncodeFrames(created)
        flagLock.withLock {
            lastOutput = Mirror.now()
            forceKeyframe = true
        }
        completeEachFrame = !isLowLatency
        session = created

        var newTransfer: VTPixelTransferSession?
        VTPixelTransferSessionCreate(allocator: kCFAllocatorDefault, pixelTransferSessionOut: &newTransfer)
        transfer = newTransfer

        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: format,
            kCVPixelBufferWidthKey as String: newSize.width,
            kCVPixelBufferHeightKey as String: newSize.height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ]
        var newPool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(kCFAllocatorDefault,
                                [kCVPixelBufferPoolMinimumBufferCountKey as String: 3] as CFDictionary,
                                attributes as CFDictionary, &newPool)
        pool = newPool

        size = newSize
        sourceFormat = format
        MirrorLog.write("Encoder: \(newSize) H.264 \(isLowLatency ? "low-latency" : "standard"), \(settings)")
        return true
    }

    /// Releases the session, scaler and pool.
    private func teardown() {
        if let session {
            VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
            VTCompressionSessionInvalidate(session)
        }
        if let transfer { VTPixelTransferSessionInvalidate(transfer) }
        session = nil
        transfer = nil
        pool = nil
        size = .zero
    }

    /// Scales a frame to the session size with the hardware scaler.
    private func scale(_ source: CVPixelBuffer) -> CVPixelBuffer? {
        guard let pool, let transfer else { return nil }
        var output: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &output) == kCVReturnSuccess,
              let output,
              VTPixelTransferSessionTransferImage(transfer, from: source, to: output) == noErr else { return nil }
        return output
    }

    // MARK: Output

    /// Handles one encoded frame from VideoToolbox: extracts SPS/PPS on keyframes and the data.
    private func finish(status: OSStatus, flags: VTEncodeInfoFlags, sample: CMSampleBuffer?,
                        captureTime: UInt64, orientation: UInt8) {
        flagLock.withLock {
            inFlight -= 1
            lastOutput = Mirror.now()
            if status != noErr { forceKeyframe = true }
        }
        guard status == noErr else {
            MirrorLog.write("Encoder error in output: \(status)")
            return
        }
        // Frames the encoder dropped itself are harmless: no later frame refers to them.
        guard let sample, !flags.contains(.frameDropped), let block = CMSampleBufferGetDataBuffer(sample) else { return }

        let keyframe = Self.isKeyframe(sample)
        var nalLength: Int32 = 4
        var parameterSets: [Data]?
        if let format = CMSampleBufferGetFormatDescription(sample) {
            var count = 0
            _ = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                format, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil,
                parameterSetCountOut: &count, nalUnitHeaderLengthOut: &nalLength)
            if keyframe {
                parameterSets = (0..<count).compactMap { index in
                    var pointer: UnsafePointer<UInt8>?
                    var length = 0
                    guard CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                        format, parameterSetIndex: index, parameterSetPointerOut: &pointer,
                        parameterSetSizeOut: &length, parameterSetCountOut: nil,
                        nalUnitHeaderLengthOut: nil) == noErr, let pointer else { return nil }
                    return Data(bytes: pointer, count: length)
                }
            }
        }

        let length = CMBlockBufferGetDataLength(block)
        var data = Data(count: length)
        let copied = data.withUnsafeMutableBytes { raw in
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: raw.baseAddress!)
        }
        guard copied == kCMBlockBufferNoErr else {
            requestKeyframe()
            return
        }
        onOutput?(Output(parameterSets: parameterSets, nalLength: UInt8(clamping: nalLength), data: data,
                         keyframe: keyframe, captureTime: captureTime, orientation: orientation))
    }

    /// True unless the sample is marked "not sync" (i.e. depends on earlier frames).
    static func isKeyframe(_ sample: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[String: Any]],
              let first = attachments.first else { return true }
        return (first[kCMSampleAttachmentKey_NotSync as String] as? Bool) != true
    }

    /// Sets a session property, logging failures.
    private static func set(_ session: VTSession, _ key: CFString, _ value: CFTypeRef?) {
        let status = VTSessionSetProperty(session, key: key, value: value)
        if status != noErr { MirrorLog.write("Encoder: \(key) not set (\(status))") }
    }
}
