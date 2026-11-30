//
//  MirrorReceiver.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 30 November 2026
//
//  Purpose:
//  The app's side of the mirror socket: listens on the Unix socket in the App Group, accepts
//  the broadcast extension's connection, reads its messages on a dedicated thread and passes
//  them on. Also sends control messages back (keyframe requests, settings). A new connection
//  replaces the old one (e.g. after the user restarts the broadcast).
//
//  Adapted from DashMirror (https://github.com/developer2013/dashmirror),
//  Copyright (c) 2026 DashMirror contributors, MIT License. See THIRD_PARTY_NOTICES.md.
//

import Darwin
import Foundation

/// Server end of the mirror socket.
final class MirrorReceiver {
    /// Each message, on the reader thread. The payload is only valid during the call.
    var onMessage: ((_ client: Int, _ header: MirrorHeader, _ payload: UnsafeRawBufferPointer) -> Void)?
    /// A client connected (true) or disconnected (false), on a background thread.
    var onClient: ((_ client: Int, _ connected: Bool) -> Void)?

    private let path: String
    private let writeQueue = DispatchQueue(label: "mirror.receiver.write", qos: .userInitiated)
    private var listenFD: Int32 = -1
    /// Only touched on `writeQueue`.
    private var clientFD: Int32 = -1
    private var clientID = 0
    /// Only touched on the accept thread.
    private var nextID = 1

    /// Creates a receiver for the socket at `path`.
    init(path: String) {
        self.path = path
    }

    /// Starts listening. Returns an error description, or nil on success.
    func start() -> String? {
        guard let fd = UnixSocket.listen(path: path) else {
            let reason = "Socket \(path): \(String(cString: strerror(errno)))"
            MirrorLog.write("Receiver error – \(reason)")
            return reason
        }
        listenFD = fd
        let thread = Thread { [weak self] in self?.acceptLoop() }
        thread.name = "mirror.receiver.accept"
        thread.qualityOfService = .userInitiated
        thread.start()
        MirrorLog.write("Receiver listening: \(path)")
        return nil
    }

    /// Sends a control message to the connected extension, if any.
    func send(_ type: MirrorMessage, payload: Data = Data()) {
        writeQueue.async { [self] in
            guard clientFD >= 0 else { return }
            let header = MirrorHeader(type: type, length: UInt32(payload.count))
            let fd = clientFD
            let sent = header.bytes.withUnsafeBytes { UnixSocket.writeAll(fd, $0) }
                && payload.withUnsafeBytes { UnixSocket.writeAll(fd, $0) }
            if !sent { MirrorLog.write("Receiver: control message \(type) not delivered") }
        }
    }

    /// Accepts connections forever; a new one replaces the previous one.
    private func acceptLoop() {
        while true {
            let fd = Darwin.accept(listenFD, nil, nil)
            guard fd >= 0 else {
                if errno == EINTR || errno == ECONNABORTED { continue }
                MirrorLog.write("Receiver error: accept – \(String(cString: strerror(errno)))")
                Thread.sleep(forTimeInterval: 1)
                continue
            }
            UnixSocket.configure(fd, receiveBuffer: 2 << 20, sendTimeout: 1)
            let id = nextID
            nextID += 1
            let previous: Int32 = writeQueue.sync {
                let old = clientFD
                clientFD = fd
                clientID = id
                return old
            }
            // Its reader thread ends and closes the fd.
            if previous >= 0 { Darwin.shutdown(previous, SHUT_RDWR) }
            onClient?(id, true)
            let reader = Thread { [weak self] in self?.readLoop(fd: fd, id: id) }
            reader.name = "mirror.receiver.read"
            reader.qualityOfService = .userInteractive
            reader.start()
        }
    }

    /// Reads messages from one client into a reusable buffer until it disconnects.
    private func readLoop(fd: Int32, id: Int) {
        var head = [UInt8](repeating: 0, count: MirrorHeader.size)
        var capacity = 512 * 1024
        var buffer = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: 16)
        defer { buffer.deallocate() }
        while true {
            guard head.withUnsafeMutableBytes({ UnixSocket.readExactly(fd, $0) }) else { break }
            guard let header = head.withUnsafeBytes({ MirrorHeader($0) }) else {
                MirrorLog.write("Receiver error: unknown header – disconnecting")
                break
            }
            let length = Int(header.length)
            guard length <= 16 << 20 else {
                MirrorLog.write("Receiver error: message too large (\(length) bytes)")
                break
            }
            if length > capacity {
                buffer.deallocate()
                capacity = max(length, capacity * 2)
                buffer = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: 16)
            }
            let payload = UnsafeMutableRawBufferPointer(start: buffer, count: length)
            guard UnixSocket.readExactly(fd, payload) else { break }
            onMessage?(id, header, UnsafeRawBufferPointer(payload))
        }
        let wasCurrent: Bool = writeQueue.sync {
            guard clientID == id else { return false }
            clientFD = -1
            return true
        }
        close(fd)
        if wasCurrent { onClient?(id, false) }
    }
}
