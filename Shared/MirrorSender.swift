//
//  MirrorSender.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 30 November 2026
//
//  Purpose:
//  The extension's side of the socket. MirrorSender connects to the app's Unix socket
//  (retrying every 0.5 s while the app isn't listening), writes messages on a serial queue
//  and reads the app's control messages (keyframe requests, settings). MirrorStreamer ties
//  the encoder to the sender: encoded frames go out, control messages come back in.
//
//  Adapted from DashMirror (https://github.com/developer2013/dashmirror),
//  Copyright (c) 2026 DashMirror contributors, MIT License. See THIRD_PARTY_NOTICES.md.
//

import CoreVideo
import Darwin
import Foundation

/// Client end of the mirror socket.
final class MirrorSender {
    /// Control message from the app (on the reader thread).
    var onControl: ((MirrorHeader, Data) -> Void)?
    /// Called after connecting / disconnecting.
    var onConnect: (() -> Void)?
    var onDisconnect: (() -> Void)?

    /// One connection; `closed` is only touched on `writeQueue`.
    private final class Connection {
        let fd: Int32
        var closed = false
        init(fd: Int32) { self.fd = fd }
    }

    private let path: String
    private let writeQueue = DispatchQueue(label: "mirror.sender.write", qos: .userInteractive)
    private let connectQueue = DispatchQueue(label: "mirror.sender.connect", qos: .utility)
    private let lock = NSLock()
    private var connection: Connection?
    private var timer: DispatchSourceTimer?
    /// Only touched on `writeQueue`.
    private var sequence: UInt32 = 0
    /// Messages queued but not yet written (guarded by `lock`).
    private var pending = 0

    /// Creates a sender for the socket at `path`.
    init(path: String) {
        self.path = path
    }

    /// True while connected to the app.
    var isConnected: Bool { lock.withLock { connection != nil } }
    /// Messages still waiting to be written; the encoder skips frames when this grows.
    var backlog: Int { lock.withLock { pending } }

    /// Starts trying to connect every 0.5 s.
    func start() {
        lock.withLock {
            guard timer == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: connectQueue)
            timer.schedule(deadline: .now(), repeating: .milliseconds(500))
            timer.setEventHandler { [weak self] in self?.connectIfNeeded() }
            timer.resume()
            self.timer = timer
        }
    }

    /// Stops connecting and closes the connection.
    func stop() {
        let current: Connection? = lock.withLock {
            timer?.cancel()
            timer = nil
            return connection
        }
        if let current { Darwin.shutdown(current.fd, SHUT_RDWR) }
    }

    /// Queues one message. Dropped silently while not connected.
    func send(_ type: MirrorMessage, flags: UInt8 = 0, orientation: UInt8 = 1, timestamp: UInt64 = 0,
              payload: Data = Data()) {
        guard let connection = lock.withLock({ connection }) else { return }
        lock.withLock { pending += 1 }
        writeQueue.async { [self] in
            defer { lock.withLock { pending -= 1 } }
            guard !connection.closed else { return }
            sequence &+= 1
            let header = MirrorHeader(type: type, flags: flags, orientation: orientation,
                                      length: UInt32(payload.count), timestamp: timestamp, sequence: sequence)
            let sent = header.bytes.withUnsafeBytes { UnixSocket.writeAll(connection.fd, $0) }
                && payload.withUnsafeBytes { UnixSocket.writeAll(connection.fd, $0) }
            if !sent {
                // A half-written message makes the stream unreadable: drop and reconnect.
                MirrorLog.write("Send failed – reconnecting")
                connection.closed = true
                Darwin.shutdown(connection.fd, SHUT_RDWR)
            }
        }
    }

    /// Timer tick: connect if not connected.
    private func connectIfNeeded() {
        guard lock.withLock({ self.connection == nil && self.timer != nil }) else { return }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        UnixSocket.configure(fd, sendBuffer: 1 << 20, sendTimeout: 2)
        guard UnixSocket.connect(fd, path: path) else {
            close(fd)
            return
        }
        let connection = Connection(fd: fd)
        lock.withLock { self.connection = connection }
        MirrorLog.write("Connected to the app")
        let reader = Thread { [weak self] in self?.readLoop(connection) }
        reader.name = "mirror.sender.read"
        reader.qualityOfService = .userInitiated
        reader.start()
        onConnect?()
    }

    /// Reads control messages until the connection ends, then cleans up.
    private func readLoop(_ connection: Connection) {
        var head = [UInt8](repeating: 0, count: MirrorHeader.size)
        while true {
            guard head.withUnsafeMutableBytes({ UnixSocket.readExactly(connection.fd, $0) }),
                  let header = head.withUnsafeBytes({ MirrorHeader($0) }),
                  header.length <= 64 * 1024 else { break }
            var payload = Data(count: Int(header.length))
            if header.length > 0 {
                guard payload.withUnsafeMutableBytes({ UnixSocket.readExactly(connection.fd, $0) }) else { break }
            }
            onControl?(header, payload)
        }
        lock.withLock { if self.connection === connection { self.connection = nil } }
        writeQueue.async {
            connection.closed = true
            close(connection.fd)
        }
        MirrorLog.write("Disconnected from the app")
        onDisconnect?()
    }
}

/// Encoder + sender: what the broadcast extension runs.
final class MirrorStreamer {
    let encoder: MirrorEncoder
    let sender: MirrorSender

    /// Nil if there's no socket path (App Group missing from the entitlements).
    init?(settings: MirrorSettings = .standard) {
        guard let path = Mirror.socketPath else {
            MirrorLog.write("No socket path – is the App Group \(MirrorConfig.appGroup) in the entitlements?")
            return nil
        }
        let encoder = MirrorEncoder(settings: settings)
        let sender = MirrorSender(path: path)
        self.encoder = encoder
        self.sender = sender
        // Parameter sets go first, so the app can build the decoder before the keyframe.
        encoder.onOutput = { output in
            if let sets = output.parameterSets {
                sender.send(.parameterSets, payload: ParameterSets.encode(sets, nalLength: output.nalLength))
            }
            sender.send(.frame, flags: output.keyframe ? MirrorHeader.keyframeFlag : 0,
                        orientation: output.orientation, timestamp: output.captureTime, payload: output.data)
        }
        // A fresh connection needs a keyframe to start decoding.
        sender.onConnect = { encoder.requestKeyframe() }
        sender.onControl = { header, payload in
            switch header.type {
            case .requestKeyframe:
                encoder.requestKeyframe()
            case .configure:
                if let settings = payload.withUnsafeBytes({ MirrorSettings(payload: $0) }) { encoder.update(settings) }
            default:
                break
            }
        }
    }

    /// Starts connecting to the app.
    func start() { sender.start() }

    /// Stops everything.
    func stop() {
        sender.stop()
        encoder.invalidate()
    }

    /// Encodes and sends one screen frame (only while connected).
    func push(_ pixelBuffer: CVPixelBuffer, orientation: UInt8, captureTime: UInt64) {
        guard sender.isConnected else { return }
        encoder.encode(pixelBuffer, orientation: orientation, captureTime: captureTime, backlog: sender.backlog)
    }
}
