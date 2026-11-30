//
//  MirrorPipeline.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 30 November 2026
//
//  Purpose:
//  Turns received H.264 messages into pictures: builds the decoder format from SPS/PPS,
//  wraps each frame in a CMSampleBuffer and hands it to the attached display layers, which
//  decode in hardware. Handles decoder restarts (asks the extension for a keyframe) and keeps
//  frames away while no layer is attached (e.g. the driving lock is on).
//  Runs on the receiver's reader thread; everything is guarded by one lock.
//
//  Adapted from DashMirror (https://github.com/developer2013/dashmirror),
//  Copyright (c) 2026 DashMirror contributors, MIT License. See THIRD_PARTY_NOTICES.md.
//  Changes: uses AVSampleBufferDisplayLayer directly (iOS 16) instead of
//  AVSampleBufferVideoRenderer (iOS 17); no instant replay buffer.
//

import AVFoundation
import CoreMedia

/// Decodes the mirror stream into display layers.
final class MirrorPipeline {
    /// New picture orientation (CGImagePropertyOrientation raw value), on the reader thread.
    var onOrientation: ((UInt8) -> Void)?
    /// New picture size in pixels (portrait buffer), on the reader thread.
    var onDimensions: ((Int, Int) -> Void)?
    /// Ask the extension for a keyframe.
    var requestKeyframe: (() -> Void)?

    /// One attached layer and whether it still waits for a keyframe.
    private final class Slot {
        let layer: AVSampleBufferDisplayLayer
        var needsKeyframe = true
        init(layer: AVSampleBufferDisplayLayer) { self.layer = layer }
    }

    private let lock = NSLock()
    private var client = 0
    private var format: CMVideoFormatDescription?
    private var orientation: UInt8 = 0
    private var slots: [ObjectIdentifier: Slot] = [:]
    private var lastKeyframeRequest: UInt64 = 0
    /// When the last frame arrived (Mirror.now), 0 = never. Tracked even with no layer attached,
    /// so the phone can show "sharing" and the car screen can tell "waiting" from "paused".
    private var lastFrameTime: UInt64 = 0

    /// Seconds since the last frame arrived (infinity if none yet).
    var secondsSinceLastFrame: TimeInterval {
        let last = lock.withLock { lastFrameTime }
        guard last > 0 else { return .infinity }
        return TimeInterval(Mirror.now() &- last) / 1_000_000_000
    }

    /// Starts feeding `layer`; it waits for the next keyframe, which is requested now.
    func attach(_ layer: AVSampleBufferDisplayLayer) {
        lock.withLock {
            guard slots[ObjectIdentifier(layer)] == nil else { return }
            slots[ObjectIdentifier(layer)] = Slot(layer: layer)
            askForKeyframe(force: true)
        }
    }

    /// Stops feeding `layer` and clears it.
    func detach(_ layer: AVSampleBufferDisplayLayer) {
        let removed = lock.withLock { slots.removeValue(forKey: ObjectIdentifier(layer)) }
        removed?.layer.flushAndRemoveImage()
    }

    /// A new extension connection: forget the old format and wait for a keyframe.
    func reset(client id: Int) {
        lock.withLock {
            client = id
            format = nil
            for slot in slots.values {
                slot.layer.flush()
                slot.needsKeyframe = true
            }
        }
    }

    /// Handles one message from the extension.
    func handle(client id: Int, header: MirrorHeader, payload: UnsafeRawBufferPointer) {
        lock.lock()
        defer { lock.unlock() }
        // Late messages from a replaced connection.
        guard id == client else { return }
        switch header.type {
        case .parameterSets: updateFormat(payload)
        case .frame: enqueue(header, payload)
        default: break
        }
    }

    /// Builds the decoder format from SPS/PPS (only when it changed).
    private func updateFormat(_ payload: UnsafeRawBufferPointer) {
        guard let (sets, nalLength) = ParameterSets.decode(payload), !sets.isEmpty else {
            MirrorLog.write("Pipeline error: unreadable SPS/PPS")
            return
        }
        // CoreMedia wants stable pointers to each parameter set.
        let copies = sets.map { data -> UnsafeMutablePointer<UInt8> in
            let pointer = UnsafeMutablePointer<UInt8>.allocate(capacity: data.count)
            data.copyBytes(to: pointer, count: data.count)
            return pointer
        }
        defer { copies.forEach { $0.deallocate() } }
        let pointers = copies.map { UnsafePointer($0) }
        let sizes = sets.map(\.count)
        var description: CMFormatDescription?
        let status = CMVideoFormatDescriptionCreateFromH264ParameterSets(
            allocator: kCFAllocatorDefault, parameterSetCount: sets.count, parameterSetPointers: pointers,
            parameterSetSizes: sizes, nalUnitHeaderLength: nalLength, formatDescriptionOut: &description)
        guard status == noErr, let description else {
            MirrorLog.write("Pipeline error: format not created (\(status))")
            return
        }
        if let format, CMFormatDescriptionEqual(format, otherFormatDescription: description) { return }
        format = description
        let dimensions = CMVideoFormatDescriptionGetDimensions(description)
        onDimensions?(Int(dimensions.width), Int(dimensions.height))
    }

    /// Wraps one frame and gives it to every attached layer.
    private func enqueue(_ header: MirrorHeader, _ payload: UnsafeRawBufferPointer) {
        lastFrameTime = Mirror.now()
        if header.orientation != orientation {
            orientation = header.orientation
            onOrientation?(orientation)
        }
        // e.g. driving lock: received, but not shown.
        guard !slots.isEmpty else { return }
        guard let format else {
            askForKeyframe()
            return
        }
        guard let sample = Self.makeSample(payload, format: format, keyframe: header.isKeyframe) else { return }
        for slot in slots.values {
            let layer = slot.layer
            // The decoder stops after errors or when the app was in the background.
            if layer.status == .failed || layer.requiresFlushToResumeDecoding {
                MirrorLog.write("Display: decoder restarted (\(layer.error?.localizedDescription ?? "interrupted"))")
                layer.flush()
                slot.needsKeyframe = true
                askForKeyframe()
            }
            // A layer can only start decoding at a keyframe.
            if slot.needsKeyframe {
                guard header.isKeyframe else { continue }
                slot.needsKeyframe = false
            }
            layer.enqueue(sample)
        }
    }

    /// Requests a keyframe, at most every 0.3 s unless forced.
    private func askForKeyframe(force: Bool = false) {
        let now = Mirror.now()
        guard force || now - lastKeyframeRequest > 300_000_000 else { return }
        lastKeyframeRequest = now
        requestKeyframe?()
    }

    /// Copies the frame into a CMSampleBuffer marked "display immediately" (no timing: show on arrival).
    static func makeSample(_ payload: UnsafeRawBufferPointer, format: CMVideoFormatDescription,
                           keyframe: Bool) -> CMSampleBuffer? {
        guard let base = payload.baseAddress, payload.count > 0 else { return nil }
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
                allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: payload.count,
                blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
                dataLength: payload.count, flags: kCMBlockBufferAssureMemoryNowFlag,
                blockBufferOut: &block) == kCMBlockBufferNoErr,
              let block,
              CMBlockBufferReplaceDataBytes(with: base, blockBuffer: block, offsetIntoDestination: 0,
                                            dataLength: payload.count) == kCMBlockBufferNoErr else { return nil }
        var sample: CMSampleBuffer?
        var size = payload.count
        guard CMSampleBufferCreateReady(
                allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format, sampleCount: 1,
                sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 1,
                sampleSizeArray: &size, sampleBufferOut: &sample) == noErr,
              let sample else { return nil }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dictionary = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            let yes: CFBoolean = kCFBooleanTrue
            CFDictionarySetValue(dictionary,
                                 Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(yes).toOpaque())
            if !keyframe {
                CFDictionarySetValue(dictionary,
                                     Unmanaged.passUnretained(kCMSampleAttachmentKey_NotSync).toOpaque(),
                                     Unmanaged.passUnretained(yes).toOpaque())
            }
        }
        return sample
    }
}
