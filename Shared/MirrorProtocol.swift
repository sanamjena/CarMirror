//
//  MirrorProtocol.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 30 November 2026
//
//  Purpose:
//  The wire format between the broadcast extension (which captures and H.264-encodes the
//  iPhone screen) and the app (which decodes it and shows it on the car screen), plus the
//  small Unix-socket helpers both sides use. Compiled into both targets.
//
//  Every message is a 24-byte header followed by its payload, all little-endian:
//
//     0  UInt32  magic "MRR1"
//     4  UInt8   type (MirrorMessage)
//     5  UInt8   flags (bit 0 = keyframe)
//     6  UInt8   picture orientation (CGImagePropertyOrientation, 1 = upright)
//     7  UInt8   reserved
//     8  UInt32  payload length
//    12  UInt64  capture time in ns (CLOCK_UPTIME_RAW, shared by app and extension)
//    20  UInt32  sequence number
//
//  Adapted from DashMirror (https://github.com/developer2013/dashmirror),
//  Copyright (c) 2026 DashMirror contributors, MIT License. See THIRD_PARTY_NOTICES.md.
//

import Darwin
import Foundation

/// Shared helpers: where the socket lives and a clock both processes agree on.
enum Mirror {
    /// The App Group folder, or nil if this build has no App Group.
    static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: MirrorConfig.appGroup)
    }

    /// Path of the Unix socket between extension and app. `sun_path` holds only 104 bytes: on the
    /// iPhone the App Group path is short enough; in the simulator it sits deep in the Mac's user
    /// folder, so the socket uses /tmp there (the extension doesn't run in the simulator anyway).
    static var socketPath: String? {
        #if targetEnvironment(simulator)
        return "/tmp/carmirror.sock"
        #else
        return containerURL?.appendingPathComponent("mirror.sock").path
        #endif
    }

    /// Monotonic clock in nanoseconds, the same in every process on the device.
    static func now() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }
}

/// Message types.
enum MirrorMessage: UInt8 {
    /// Extension → app: SPS/PPS, sent before every keyframe.
    case parameterSets = 1
    /// Extension → app: one H.264 frame (AVCC: length-prefixed NAL units).
    case frame = 2
    /// App → extension: please send a keyframe now (e.g. the car screen just appeared).
    case requestKeyframe = 10
    /// App → extension: target size, frame rate and bitrate (MirrorSettings).
    case configure = 11
}

/// The 24-byte message header.
struct MirrorHeader: Equatable {
    /// Header size in bytes.
    static let size = 24
    /// The bytes "MRR1" read as a little-endian UInt32.
    static let magic: UInt32 = 0x3152_524D
    /// Flag bit marking a keyframe.
    static let keyframeFlag: UInt8 = 1

    var type: MirrorMessage
    var flags: UInt8 = 0
    var orientation: UInt8 = 1
    var length: UInt32 = 0
    var timestamp: UInt64 = 0
    var sequence: UInt32 = 0

    /// True for frames that can be decoded on their own.
    var isKeyframe: Bool { flags & Self.keyframeFlag != 0 }

    /// Writes the header into the first 24 bytes of `buffer`.
    func write(to buffer: UnsafeMutableRawBufferPointer) {
        buffer.storeBytes(of: Self.magic.littleEndian, toByteOffset: 0, as: UInt32.self)
        buffer.storeBytes(of: type.rawValue, toByteOffset: 4, as: UInt8.self)
        buffer.storeBytes(of: flags, toByteOffset: 5, as: UInt8.self)
        buffer.storeBytes(of: orientation, toByteOffset: 6, as: UInt8.self)
        buffer.storeBytes(of: UInt8(0), toByteOffset: 7, as: UInt8.self)
        buffer.storeBytes(of: length.littleEndian, toByteOffset: 8, as: UInt32.self)
        buffer.storeBytes(of: timestamp.littleEndian, toByteOffset: 12, as: UInt64.self)
        buffer.storeBytes(of: sequence.littleEndian, toByteOffset: 20, as: UInt32.self)
    }

    /// The header as 24 bytes.
    var bytes: [UInt8] {
        var bytes = [UInt8](repeating: 0, count: Self.size)
        bytes.withUnsafeMutableBytes { write(to: $0) }
        return bytes
    }
}

extension MirrorHeader {
    /// Reads a header. Nil for a wrong magic number or an unknown type: the stream is then
    /// corrupt and the connection is dropped (both sides are always built together).
    init?(_ buffer: UnsafeRawBufferPointer) {
        guard buffer.count >= Self.size,
              UInt32(littleEndian: buffer.loadUnaligned(fromByteOffset: 0, as: UInt32.self)) == Self.magic,
              let type = MirrorMessage(rawValue: buffer[4]) else { return nil }
        self.init(type: type,
                  flags: buffer[5],
                  orientation: buffer[6],
                  length: UInt32(littleEndian: buffer.loadUnaligned(fromByteOffset: 8, as: UInt32.self)),
                  timestamp: UInt64(littleEndian: buffer.loadUnaligned(fromByteOffset: 12, as: UInt64.self)),
                  sequence: UInt32(littleEndian: buffer.loadUnaligned(fromByteOffset: 20, as: UInt32.self)))
    }
}

/// What the encoder should produce. The app sends the car display's pixel size as soon as it
/// knows it, so the phone screen is scaled to the car before encoding (saves memory and bytes).
struct MirrorSettings: Equatable, CustomStringConvertible {
    /// Longest and shortest side of the target picture, in pixels.
    var maxLongSide: Int
    var maxShortSide: Int
    /// Frames per second.
    var frameRate: Int
    /// Bits per second.
    var bitrate: Int

    /// Used until the app reports the car display's size.
    static let standard = MirrorSettings(maxLongSide: 1920, maxShortSide: 1080,
                                         frameRate: MirrorConfig.frameRate, bitrate: MirrorConfig.bitrate)

    /// For logs.
    var description: String { "max \(maxLongSide)x\(maxShortSide), \(frameRate) fps, \(bitrate / 1_000_000) Mbit/s" }

    /// 4 × UInt32: long side, short side, frame rate, bitrate.
    var payload: Data {
        var data = Data(capacity: 16)
        for value in [maxLongSide, maxShortSide, frameRate, bitrate] {
            withUnsafeBytes(of: UInt32(clamping: value).littleEndian) { data.append(contentsOf: $0) }
        }
        return data
    }
}

extension MirrorSettings {
    /// Reads settings sent by the app, with safe minimums against nonsense values.
    init?(payload: UnsafeRawBufferPointer) {
        guard payload.count >= 16 else { return nil }
        func value(_ index: Int) -> Int {
            Int(UInt32(littleEndian: payload.loadUnaligned(fromByteOffset: index * 4, as: UInt32.self)))
        }
        self.init(maxLongSide: max(value(0), 16), maxShortSide: max(value(1), 16),
                  frameRate: max(value(2), 1), bitrate: max(value(3), 500_000))
    }
}

/// SPS/PPS as a payload: [UInt8 NAL length size][UInt8 count], then per set [UInt16 length][bytes].
enum ParameterSets {
    /// Packs the parameter sets.
    static func encode(_ sets: [Data], nalLength: UInt8) -> Data {
        var data = Data([nalLength, UInt8(clamping: sets.count)])
        for set in sets {
            withUnsafeBytes(of: UInt16(clamping: set.count).littleEndian) { data.append(contentsOf: $0) }
            data.append(set)
        }
        return data
    }

    /// Unpacks them; nil if the payload is truncated.
    static func decode(_ buffer: UnsafeRawBufferPointer) -> (sets: [Data], nalLength: Int32)? {
        guard buffer.count >= 2, let base = buffer.baseAddress else { return nil }
        let nalLength = Int32(buffer[0])
        var offset = 2
        var sets: [Data] = []
        for _ in 0..<Int(buffer[1]) {
            guard offset + 2 <= buffer.count else { return nil }
            let length = Int(UInt16(littleEndian: buffer.loadUnaligned(fromByteOffset: offset, as: UInt16.self)))
            offset += 2
            guard offset + length <= buffer.count else { return nil }
            sets.append(Data(bytes: base + offset, count: length))
            offset += length
        }
        return (sets, nalLength)
    }
}

/// Thin wrapper around BSD sockets. Deliberately blocking: each connection has its own reader
/// thread and writes go through a serial queue. SO_NOSIGPIPE is set, because otherwise writing
/// to a closed connection would kill the whole process with SIGPIPE.
enum UnixSocket {
    /// A Unix socket address for `path`, or nil if the path is too long.
    static func address(_ path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return address
    }

    /// Connects `fd` to the socket at `path`.
    static func connect(_ fd: Int32, path: String) -> Bool {
        guard var address = address(path) else { return false }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        return result == 0
    }

    /// Creates the listening socket (removing a stale socket file first). Returns its fd.
    static func listen(path: String) -> Int32? {
        guard var address = address(path) else { return nil }
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, Darwin.listen(fd, 4) == 0 else {
            close(fd)
            return nil
        }
        return fd
    }

    /// Sets SO_NOSIGPIPE and optional buffer sizes and send timeout.
    static func configure(_ fd: Int32, sendBuffer: Int32? = nil, receiveBuffer: Int32? = nil, sendTimeout: Int? = nil) {
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        if var size = sendBuffer {
            setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &size, socklen_t(MemoryLayout<Int32>.size))
        }
        if var size = receiveBuffer {
            setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &size, socklen_t(MemoryLayout<Int32>.size))
        }
        if let seconds = sendTimeout {
            var timeout = timeval(tv_sec: seconds, tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        }
    }

    /// Reads exactly `buffer.count` bytes. False if the other side closed or an error occurred.
    static func readExactly(_ fd: Int32, _ buffer: UnsafeMutableRawBufferPointer) -> Bool {
        guard var pointer = buffer.baseAddress else { return true }
        var remaining = buffer.count
        while remaining > 0 {
            let count = Darwin.recv(fd, pointer, remaining, 0)
            if count > 0 {
                pointer += count
                remaining -= count
            } else if count < 0, errno == EINTR {
                continue
            } else {
                return false
            }
        }
        return true
    }

    /// Writes all bytes. False also on a send timeout: then part of a message may be out, the
    /// stream is no longer readable, and the caller must drop the connection.
    static func writeAll(_ fd: Int32, _ buffer: UnsafeRawBufferPointer) -> Bool {
        guard var pointer = buffer.baseAddress else { return true }
        var remaining = buffer.count
        while remaining > 0 {
            let count = Darwin.send(fd, pointer, remaining, 0)
            if count > 0 {
                pointer += count
                remaining -= count
            } else if count < 0, errno == EINTR {
                continue
            } else {
                return false
            }
        }
        return true
    }
}
