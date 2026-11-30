//
//  MirrorTests.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 30 November 2026
//
//  Purpose:
//  Tests the H.264 screen mirror and "Touch in the car" pieces that can run on a simulator:
//  - the wire format (header, settings, parameter sets) between extension and app,
//  - a real Unix-socket round trip between MirrorSender and MirrorReceiver,
//  - a real H.264 encode → decode: MirrorEncoder output fed through MirrorPipeline into a display layer,
//  - encoder target sizes and the settings the app sends for a car display,
//  - mapping a point on the car screen to the iPhone screen (what touch forwarding relies on),
//  - touchscreen report coordinates,
//  - that this (navigation-mode) build kept only the navigation CarPlay scene in Info.plist.
//  The ReplayKit capture, the CarPlay window and TouchBridge's connection need a real iPhone.
//

import AVFoundation
import CoreVideo
import XCTest
@testable import CarMirror

final class MirrorProtocolTests: XCTestCase {
    /// A header survives write → read unchanged.
    func testHeaderRoundTrip() {
        let header = MirrorHeader(type: .frame, flags: MirrorHeader.keyframeFlag, orientation: 6,
                                  length: 1234, timestamp: 987_654_321_000, sequence: 42)
        let bytes = header.bytes
        XCTAssertEqual(bytes.count, MirrorHeader.size)
        let read = bytes.withUnsafeBytes { MirrorHeader($0) }
        XCTAssertEqual(read, header)
        XCTAssertTrue(read?.isKeyframe ?? false)
    }

    /// A wrong magic number or an unknown type means a corrupt stream: nil.
    func testCorruptHeadersAreRejected() {
        var bytes = MirrorHeader(type: .frame).bytes
        bytes[0] ^= 0xFF
        XCTAssertNil(bytes.withUnsafeBytes { MirrorHeader($0) })
        var unknown = MirrorHeader(type: .frame).bytes
        unknown[4] = 99
        XCTAssertNil(unknown.withUnsafeBytes { MirrorHeader($0) })
        XCTAssertNil([UInt8](repeating: 0, count: 10).withUnsafeBytes { MirrorHeader($0) })
    }

    /// Settings survive the trip; nonsense values are raised to safe minimums.
    func testSettingsPayload() {
        let settings = MirrorSettings(maxLongSide: 1920, maxShortSide: 720, frameRate: 30, bitrate: 8_000_000)
        XCTAssertEqual(settings.payload.withUnsafeBytes { MirrorSettings(payload: $0) }, settings)
        let tiny = MirrorSettings(maxLongSide: 1, maxShortSide: 1, frameRate: 0, bitrate: 1).payload
        let clamped = tiny.withUnsafeBytes { MirrorSettings(payload: $0) }
        XCTAssertEqual(clamped, MirrorSettings(maxLongSide: 16, maxShortSide: 16, frameRate: 1, bitrate: 500_000))
        XCTAssertNil(Data([1, 2, 3]).withUnsafeBytes { MirrorSettings(payload: $0) })
    }

    /// SPS/PPS survive the trip; a truncated payload is rejected.
    func testParameterSets() {
        let sets = [Data([0x67, 1, 2, 3]), Data([0x68, 4])]
        let payload = ParameterSets.encode(sets, nalLength: 4)
        let decoded = payload.withUnsafeBytes { ParameterSets.decode($0) }
        XCTAssertEqual(decoded?.sets, sets)
        XCTAssertEqual(decoded?.nalLength, 4)
        XCTAssertNil(payload.dropLast().withUnsafeBytes { ParameterSets.decode($0) })
    }

    /// The encoder scales to the car display, never up, with even sides.
    func testEncoderTargetSize() {
        let car = MirrorSettings(maxLongSide: 1000, maxShortSide: 500, frameRate: 30, bitrate: 8_000_000)
        XCTAssertEqual(MirrorEncoder.targetSize(for: .init(width: 1000, height: 2000), settings: car),
                       .init(width: 500, height: 1000))
        XCTAssertEqual(MirrorEncoder.targetSize(for: .init(width: 200, height: 400), settings: car),
                       .init(width: 200, height: 400), "smaller sources aren't enlarged")
    }

    /// The app asks for the car display's size (long and short side), keeping rate and bitrate.
    func testSettingsForCarDisplay() {
        let settings = MirrorHub.settings(forCarPixelSize: CGSize(width: 1920, height: 720))
        XCTAssertEqual(settings.maxLongSide, 1920)
        XCTAssertEqual(settings.maxShortSide, 720)
        XCTAssertEqual(settings.frameRate, MirrorConfig.frameRate)
        XCTAssertEqual(MirrorHub.settings(forCarPixelSize: nil), .standard)
    }
}

final class MirrorTransportTests: XCTestCase {
    /// A short, unique socket path (Unix socket paths are limited to 104 bytes).
    private let path = "/tmp/cm-\(UUID().uuidString.prefix(8)).sock"

    override func tearDown() {
        unlink(path)
        super.tearDown()
    }

    /// Frames go extension → app and settings go app → extension over a real Unix socket.
    func testSenderAndReceiverExchangeMessages() {
        let receiver = MirrorReceiver(path: path)
        let gotFrame = expectation(description: "frame received")
        let gotSettings = expectation(description: "settings received")
        receiver.onMessage = { _, header, payload in
            guard header.type == .frame else { return }
            XCTAssertEqual(Array(payload), [1, 2, 3, 4])
            XCTAssertEqual(header.orientation, 6)
            gotFrame.fulfill()
        }
        receiver.onClient = { _, connected in
            if connected {
                receiver.send(.configure, payload: MirrorSettings(maxLongSide: 800, maxShortSide: 400,
                                                                  frameRate: 30, bitrate: 1_000_000).payload)
            }
        }
        XCTAssertNil(receiver.start())

        let sender = MirrorSender(path: path)
        sender.onControl = { header, payload in
            guard header.type == .configure,
                  let settings = payload.withUnsafeBytes({ MirrorSettings(payload: $0) }) else { return }
            XCTAssertEqual(settings.maxLongSide, 800)
            gotSettings.fulfill()
        }
        let connected = expectation(description: "connected")
        sender.onConnect = {
            sender.send(.frame, orientation: 6, payload: Data([1, 2, 3, 4]))
            connected.fulfill()
        }
        sender.start()
        wait(for: [connected, gotFrame, gotSettings], timeout: 10)
        sender.stop()
    }
}

final class MirrorCodecTests: XCTestCase {
    /// Real H.264: frames encoded by MirrorEncoder decode through MirrorPipeline into a display layer.
    func testEncodeThenDecode() throws {
        let settings = MirrorSettings(maxLongSide: 640, maxShortSide: 360, frameRate: 30, bitrate: 2_000_000)
        let encoder = MirrorEncoder(settings: settings)
        let lock = NSLock()
        var outputs: [MirrorEncoder.Output] = []
        let encoded = expectation(description: "a keyframe was encoded")
        encoded.assertForOverFulfill = false
        encoder.onOutput = { output in
            lock.withLock { outputs.append(output) }
            if output.keyframe { encoded.fulfill() }
        }
        // 10 grey frames, 33 ms apart on the capture clock, larger than the target (so it scales).
        var time = Mirror.now()
        for _ in 0..<10 {
            encoder.encode(try Self.greyFrame(width: 720, height: 1280), orientation: 1, captureTime: time, backlog: 0)
            time += 34_000_000
        }
        let result = XCTWaiter.wait(for: [encoded], timeout: 10)
        guard result == .completed else {
            throw XCTSkip("No H.264 encoder available in this simulator")
        }
        encoder.invalidate()

        // Feed the encoder's output into the pipeline exactly as the receiver would.
        let pipeline = MirrorPipeline()
        let layer = AVSampleBufferDisplayLayer()
        var size: (Int, Int)?
        pipeline.onDimensions = { size = ($0, $1) }
        pipeline.reset(client: 1)
        pipeline.attach(layer)
        XCTAssertEqual(pipeline.secondsSinceLastFrame, .infinity)
        for output in lock.withLock({ outputs }) {
            if let sets = output.parameterSets {
                let payload = ParameterSets.encode(sets, nalLength: output.nalLength)
                payload.withUnsafeBytes { pipeline.handle(client: 1, header: MirrorHeader(type: .parameterSets), payload: $0) }
            }
            let header = MirrorHeader(type: .frame, flags: output.keyframe ? MirrorHeader.keyframeFlag : 0,
                                      length: UInt32(output.data.count))
            output.data.withUnsafeBytes { pipeline.handle(client: 1, header: header, payload: $0) }
        }
        XCTAssertEqual(size?.0, 360, "scaled to the requested short side")
        XCTAssertEqual(size?.1, 640, "scaled to the requested long side")
        XCTAssertLessThan(pipeline.secondsSinceLastFrame, 5)
        XCTAssertNotEqual(layer.status, .failed, layer.error?.localizedDescription ?? "")
        pipeline.detach(layer)
    }

    /// A uniformly grey BGRA pixel buffer.
    private static func greyFrame(width: Int, height: Int) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()] as CFDictionary
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attributes, &buffer)
        let pixels = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(pixels, [])
        memset(CVPixelBufferGetBaseAddress(pixels), 0x80, CVPixelBufferGetDataSize(pixels))
        CVPixelBufferUnlockBaseAddress(pixels, [])
        return pixels
    }
}

final class TouchMappingTests: XCTestCase {
    /// A car-screen-sized view showing a portrait iPhone buffer.
    private func videoView(orientation: CGImagePropertyOrientation) -> MirrorVideoView {
        let view = MirrorVideoView(frame: CGRect(x: 0, y: 0, width: 800, height: 400))
        view.videoSize = CGSize(width: 400, height: 800)
        view.orientation = orientation
        view.layoutIfNeeded()
        return view
    }

    /// Portrait app: the picture is centered with black bars; bars don't map to the phone.
    func testPortraitPictureMapsAndBarsDont() throws {
        let view = videoView(orientation: .up)
        // Fit 400x800 into 800x400 → 200x400 at x 300…500.
        let center = try XCTUnwrap(view.phonePoint(forViewPoint: CGPoint(x: 400, y: 200)))
        XCTAssertEqual(center.x, 0.5, accuracy: 0.001)
        XCTAssertEqual(center.y, 0.5, accuracy: 0.001)
        let topLeft = try XCTUnwrap(view.phonePoint(forViewPoint: CGPoint(x: 300, y: 0)))
        XCTAssertEqual(topLeft.x, 0, accuracy: 0.001)
        XCTAssertEqual(topLeft.y, 0, accuracy: 0.001)
        XCTAssertNil(view.phonePoint(forViewPoint: CGPoint(x: 100, y: 200)), "black bar")
    }

    /// Landscape app (rotated buffer): fills the screen; corners map to corners of the phone.
    func testRotatedPictureMapsCornersToCorners() throws {
        let view = videoView(orientation: .right)
        let center = try XCTUnwrap(view.phonePoint(forViewPoint: CGPoint(x: 400, y: 200)))
        XCTAssertEqual(center.x, 0.5, accuracy: 0.001)
        XCTAssertEqual(center.y, 0.5, accuracy: 0.001)
        let corner = try XCTUnwrap(view.phonePoint(forViewPoint: CGPoint(x: 0.5, y: 0.5)))
        XCTAssertTrue(corner.x < 0.01 || corner.x > 0.99)
        XCTAssertTrue(corner.y < 0.01 || corner.y > 0.99)
    }

    /// Nothing maps before the first frame (size unknown).
    func testNoMappingWithoutVideo() {
        let view = MirrorVideoView(frame: CGRect(x: 0, y: 0, width: 800, height: 400))
        XCTAssertNil(view.phonePoint(forViewPoint: CGPoint(x: 400, y: 200)))
    }

    /// Touchscreen reports use 0…65535 per axis, clamped to the screen.
    func testReportCoordinates() {
        XCTAssertTrue(TouchForwarder.reportCoordinates(for: CGPoint(x: 0, y: 1)) == (0, 65535))
        XCTAssertTrue(TouchForwarder.reportCoordinates(for: CGPoint(x: 0.5, y: 0.25)) == (32768, 16384))
        XCTAssertTrue(TouchForwarder.reportCoordinates(for: CGPoint(x: -1, y: 2)) == (0, 65535))
    }
}

final class CarPlayModeTests: XCTestCase {
    /// The default build is navigation mode, and the post-build script removed the video window
    /// role from Info.plist (otherwise iOS could create a CarPlay scene this mode doesn't handle).
    func testDefaultBuildKeepsOnlyNavigationScene() throws {
        XCTAssertEqual(CarPlayMode.current, .navigation)
        let manifest = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "UIApplicationSceneManifest") as? [String: Any])
        let roles = try XCTUnwrap(manifest["UISceneConfigurations"] as? [String: Any])
        XCTAssertNotNil(roles["CPTemplateApplicationSceneSessionRoleApplication"])
        XCTAssertNotNil(roles["UIWindowSceneSessionRoleApplication"])
        XCTAssertNil(roles["UIWindowSceneSessionRoleCarPlay"])
    }

    /// Without a video-mode build, touch can't be on.
    @MainActor
    func testTouchNotActiveByDefault() {
        XCTAssertFalse(TouchForwarder.shared.isActive)
        XCTAssertFalse(TouchForwarder.isBuiltIn, "simulator builds use the stub")
    }
}
