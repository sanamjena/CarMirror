//
//  RemotePairingPort.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 30 November 2026
//
//  Purpose:
//  Finds the iPhone's Remote Pairing port via Bonjour ("_remotepairing._tcp") in case it isn't
//  the usual 49152. Used by TouchForwarder when connecting fails at the first step.
//
//  Adapted from DashMirror (https://github.com/developer2013/dashmirror),
//  Copyright (c) 2026 DashMirror contributors, MIT License. See THIRD_PARTY_NOTICES.md.
//

import Foundation
import Network

/// Remote Pairing port lookup.
enum RemotePairingPort {
    /// The port the iPhone normally uses.
    static let standard: UInt16 = 49152

    /// Browses Bonjour for up to `timeout` seconds; nil if nothing was found.
    static func discover(timeout: TimeInterval = 5) async -> UInt16? {
        await withCheckedContinuation { continuation in
            PortDiscovery(timeout: timeout) { continuation.resume(returning: $0) }.start()
        }
    }
}

/// One Bonjour browse + resolve; finishes exactly once.
private final class PortDiscovery {
    private let queue = DispatchQueue(label: "CarMirror.RemotePairingPort")
    private let timeout: TimeInterval
    private var finish: ((UInt16?) -> Void)?
    private var browser: NWBrowser?
    private var connection: NWConnection?

    init(timeout: TimeInterval, finish: @escaping (UInt16?) -> Void) {
        self.timeout = timeout
        self.finish = finish
    }

    /// TCP, including peer-to-peer interfaces (the loopback VPN advertises there).
    private static var parameters: NWParameters {
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = true
        return parameters
    }

    /// Starts browsing; gives up after `timeout`.
    func start() {
        queue.async { [self] in
            let browser = NWBrowser(for: .bonjour(type: "_remotepairing._tcp", domain: "local."), using: Self.parameters)
            self.browser = browser
            browser.browseResultsChangedHandler = { [self] results, _ in
                guard connection == nil else { return }
                let services = results.filter { result in
                    if case .service = result.endpoint { return true }
                    return false
                }
                // Prefer the loopback interface: that's this iPhone itself.
                let loopback = services.first { result in result.interfaces.contains { $0.name.hasPrefix("lo") } }
                guard let endpoint = (loopback ?? services.first)?.endpoint else { return }
                resolve(endpoint)
            }
            browser.stateUpdateHandler = { [self] state in
                if case .failed(let error) = state {
                    MirrorLog.write("Touch: Bonjour failed – \(error)")
                    done(nil)
                }
            }
            browser.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { [self] in done(nil) }
        }
    }

    /// Connects to the service just long enough to learn its port.
    private func resolve(_ endpoint: NWEndpoint) {
        let connection = NWConnection(to: endpoint, using: Self.parameters)
        self.connection = connection
        connection.pathUpdateHandler = { [self] path in
            if path.status == .satisfied { readPort(from: connection) }
        }
        connection.stateUpdateHandler = { [self] state in
            switch state {
            case .ready, .waiting: readPort(from: connection)
            case .failed: done(nil)
            default: break
            }
        }
        connection.start(queue: queue)
    }

    /// Reads the resolved port, if known yet.
    private func readPort(from connection: NWConnection) {
        if case .hostPort(_, let port)? = connection.currentPath?.remoteEndpoint {
            done(port.rawValue)
        }
    }

    /// Reports the result once and cleans up.
    private func done(_ port: UInt16?) {
        guard let finish else { return }
        self.finish = nil
        browser?.cancel()
        connection?.cancel()
        browser = nil
        connection = nil
        finish(port)
    }
}
