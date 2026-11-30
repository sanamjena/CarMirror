//
//  TouchForwarder.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 30 November 2026
//
//  Purpose:
//  "Touch in the car" (experimental, off by default, video mode only). Passes taps on the car
//  screen to the iPhone as if a finger touched the iPhone, so the app in front reacts.
//
//  How: TouchBridge (a Rust library, TouchBridge/) connects through LocalDevVPN (10.7.0.1) to
//  this iPhone's own developer services — the ones Xcode uses — with a pairing file, starts the
//  screen stream iOS requires, and sends touchscreen reports to hid.universalhidservice.
//  This class manages that connection: reading the pairing file, connecting, retrying with
//  back-off, port discovery, and plain-language status for Settings.
//
//  Requirements and risks (see README → Touch in the car): Developer Mode, a mounted Developer
//  Disk Image (again after every iPhone restart, from a Mac), LocalDevVPN running, Wi-Fi or
//  mobile data off, and a pairing file that gives full developer access to the iPhone.
//  Without TouchBridge built in (scripts/build-touchbridge.sh), this compiles to a stub.
//
//  Adapted from DashMirror (https://github.com/developer2013/dashmirror),
//  Copyright (c) 2026 DashMirror contributors, MIT License. See THIRD_PARTY_NOTICES.md.
//  Changes: ObservableObject instead of @Observable (iOS 16), English-only messages.
//

import Combine
import Foundation
import UIKit
#if TOUCHBRIDGE
import TouchBridge
#endif

/// Manages the touch connection to the iPhone (main thread).
@MainActor
final class TouchForwarder: ObservableObject {
    /// The one forwarder.
    static let shared = TouchForwarder()

    /// Connection phase.
    enum Phase: Equatable {
        case off, connecting, ready, failed
    }

    /// LocalDevVPN routes this address back into the iPhone itself.
    static let host = "10.7.0.1"

    /// True when this build contains TouchBridge (device builds after scripts/build-touchbridge.sh).
    static var isBuiltIn: Bool {
        #if TOUCHBRIDGE
        return true
        #else
        return false
        #endif
    }

    /// Where the pairing file is kept: Application Support, protected and excluded from backups.
    static var pairingFileURL: URL {
        URL.applicationSupportDirectory.appendingPathComponent("Touch", isDirectory: true)
            .appendingPathComponent("pairingFile.plist")
    }

    /// Where scripts/make-pairing-file.sh drops the file (the app's Documents); moved on next start.
    static var incomingPairingFileURL: URL { URL.documentsDirectory.appendingPathComponent("pairingFile.plist") }

    /// The user's switch in Settings (remembered).
    @Published var enabled = UserDefaults.standard.bool(forKey: "touchForwarding") {
        didSet {
            guard enabled != oldValue else { return }
            UserDefaults.standard.set(enabled, forKey: "touchForwarding")
            if enabled {
                retryCount = 0
                connect()
            } else {
                stop()
            }
        }
    }
    /// Current phase and a status line for Settings.
    @Published private(set) var phase: Phase = .off
    @Published private(set) var status = ""

    /// True when taps can be sent right now.
    var isActive: Bool { enabled && phase == .ready }
    /// True if a pairing file is in place.
    var hasPairingFile: Bool { FileManager.default.fileExists(atPath: Self.pairingFileURL.path) }

    private var poll: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    private var retryCount = 0
    private var searchedPort = false
    private var discovering = false
    /// The Remote Pairing port (launch argument -TouchForwardingPort N forces one).
    private var port: UInt16 = {
        let forced = UserDefaults.standard.integer(forKey: "TouchForwardingPort")
        return (1...65535).contains(forced) ? UInt16(forced) : RemotePairingPort.standard
    }()

    private init() {
        // Back in the foreground (e.g. the car window returned): retry at once.
        NotificationCenter.default.addObserver(forName: UIScene.willEnterForegroundNotification, object: nil,
                                               queue: .main) { _ in
            Task { @MainActor in TouchForwarder.shared.wake() }
        }
    }

    /// Called at launch: adopt a newly copied pairing file and reconnect if touch is on.
    func resume() {
        Self.adoptIncomingPairingFile()
        if enabled { connect() }
    }

    /// Reconnect from scratch (Settings button).
    func reconnect() {
        guard enabled else { return }
        retryCount = 0
        stopBridge()
        Task {
            try? await Task.sleep(nanoseconds: 600_000_000)
            if enabled { connect() }
        }
    }

    /// Sends one touch: `contact` true = finger down/moving at `point`, false = lifted.
    /// `point` is in fractions 0…1 of the portrait iPhone screen.
    func send(contact: Bool, at point: CGPoint) {
        #if TOUCHBRIDGE
        guard isActive else { return }
        let (x, y) = Self.reportCoordinates(for: point)
        _ = touchbridge_touch(contact ? 1 : 0, x, y)
        #endif
    }

    /// Touchscreen reports use 0…65535 per axis.
    nonisolated static func reportCoordinates(for point: CGPoint) -> (x: UInt16, y: UInt16) {
        func scale(_ value: CGFloat) -> UInt16 { UInt16((min(max(value, 0), 1) * 65535).rounded()) }
        return (scale(point.x), scale(point.y))
    }

    // MARK: Connection

    /// Moves a pairing file from Documents (visible in the Files app) to Application Support,
    /// with file protection and excluded from backups, because it works like a key to the iPhone.
    private static func adoptIncomingPairingFile() {
        let fm = FileManager.default
        let incoming = incomingPairingFileURL
        guard fm.fileExists(atPath: incoming.path) else { return }
        var target = pairingFileURL
        do {
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
            try fm.moveItem(at: incoming, to: target)
            try fm.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                 ofItemAtPath: target.path)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try target.setResourceValues(values)
            MirrorLog.write("Touch: new pairing file adopted (removed from Documents)")
        } catch {
            MirrorLog.write("Touch: pairing file not adopted – \(error)")
        }
    }

    /// Retry right away after coming back to the foreground.
    private func wake() {
        guard enabled, !discovering, phase == .failed || phase == .off else { return }
        retryCount = 0
        connect()
    }

    /// Switches touch off.
    private func stop() {
        retry?.cancel()
        retry = nil
        retryCount = 0
        stopBridge()
        set(.off, "")
    }

    /// Starts TouchBridge (or explains why it can't).
    private func connect() {
        retry?.cancel()
        retry = nil
        #if TOUCHBRIDGE
        Self.adoptIncomingPairingFile()
        let path = Self.pairingFileURL.path
        guard FileManager.default.fileExists(atPath: path) else {
            set(.failed, "Pairing file missing. See \"Touch in the car\" in the README.")
            return
        }
        let result = touchbridge_start(path, Self.host, port)
        // -2: already running; polling continues.
        if result == -2 { return }
        guard result == 0 else {
            set(.failed, "touchbridge_start \(result)")
            return
        }
        set(.connecting, "Connecting…")
        startPolling()
        #else
        set(.failed, "Not built into this version. See \"Touch in the car\" in the README.")
        #endif
    }

    /// Stops TouchBridge and polling.
    private func stopBridge() {
        #if TOUCHBRIDGE
        touchbridge_stop()
        #endif
        poll?.cancel()
        poll = nil
    }

    /// Updates phase and status, logging failures once.
    private func set(_ newPhase: Phase, _ text: String) {
        guard newPhase != phase || text != status else { return }
        if newPhase == .failed { MirrorLog.write("Touch: failed – \(text.replacingOccurrences(of: "\n", with: " | "))") }
        phase = newPhase
        status = text
    }

    /// Retries after 3, 5, 10, 20, then every 30 seconds.
    private func scheduleRetry() {
        let delays: [UInt64] = [3, 5, 10, 20, 30]
        let seconds = delays[min(retryCount, delays.count - 1)]
        retryCount += 1
        retry?.cancel()
        retry = Task { [weak self] in
            try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
            guard !Task.isCancelled, let self, self.enabled, self.phase == .failed else { return }
            self.connect()
        }
    }

    #if TOUCHBRIDGE
    /// Polls TouchBridge's state twice a second until ready, failed or stopped.
    private func startPolling() {
        poll?.cancel()
        poll = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                switch touchbridge_state() {
                case TB_READY:
                    if self.phase != .ready {
                        self.retryCount = 0
                        self.searchedPort = false
                        self.set(.ready, "Ready – taps go to the iPhone")
                    }
                case TB_FAILED:
                    self.handleFailure(step: touchbridge_step(), detail: Self.bridgeDetail())
                    return
                case TB_IDLE:
                    if self.phase != .off { self.set(.off, "") }
                    return
                default:
                    let text = Self.stepName(touchbridge_step()) + "…"
                    if self.phase != .connecting || self.status != text { self.set(.connecting, text) }
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    /// On a failed first connection, looks up the port via Bonjour once; otherwise retries.
    private func handleFailure(step: Int32, detail: String) {
        set(.failed, Self.failureText(step: step, detail: detail))
        guard enabled else { return }
        if step == TB_STEP_CONNECT, !searchedPort {
            searchedPort = true
            discovering = true
            Task {
                let found = await RemotePairingPort.discover()
                discovering = false
                guard enabled, phase == .failed else { return }
                if let found, found != port {
                    MirrorLog.write("Touch: Remote Pairing port via Bonjour: \(found) (was \(port))")
                    port = found
                    connect()
                } else {
                    scheduleRetry()
                }
            }
            return
        }
        guard !discovering else { return }
        scheduleRetry()
    }

    /// TouchBridge's last technical message (English).
    private static func bridgeDetail() -> String {
        var buffer = [CChar](repeating: 0, count: 512)
        _ = touchbridge_copy_status(&buffer, buffer.count)
        return buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
    }

    /// Plain-language name of a connection step.
    private static func stepName(_ step: Int32) -> String {
        switch step {
        case TB_STEP_PAIRING_FILE: return "Reading the pairing file"
        case TB_STEP_CONNECT: return "Connecting through LocalDevVPN"
        case TB_STEP_VERIFY: return "Checking the pairing"
        case TB_STEP_TUNNEL: return "Opening the tunnel"
        case TB_STEP_SERVICES: return "Reading the iPhone's services"
        case TB_STEP_SCREEN_STREAM: return "Starting the screen stream"
        case TB_STEP_TOUCH_SERVICE: return "Connecting the touch service"
        default: return "Connecting"
        }
    }

    /// What failed, a hint on what to do, and the technical detail.
    private static func failureText(step: Int32, detail: String) -> String {
        let headline = step == TB_STEP_RUNNING ? "Connection lost." : "\(stepName(step)) failed."
        let hint: String?
        switch step {
        case TB_STEP_CONNECT, TB_STEP_RUNNING:
            hint = "Is LocalDevVPN on? Without Wi-Fi, mobile data must be off."
        case TB_STEP_PAIRING_FILE, TB_STEP_VERIFY:
            hint = "Create the pairing file again (scripts/make-pairing-file.sh)."
        case TB_STEP_SCREEN_STREAM, TB_STEP_TOUCH_SERVICE:
            hint = "Is the Developer Disk Image mounted? After restarting the iPhone, mount it again from a Mac."
        default:
            hint = nil
        }
        return [headline, hint, detail.isEmpty ? nil : detail].compactMap { $0 }.joined(separator: "\n")
    }
    #endif
}
