//
//  FrameChannel.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026 (updated 30 November 2026 for the H.264 mirror)
//
//  Purpose:
//  Shares the "is the screen broadcast running?" flag between the broadcast extension
//  and the app through the App Group, and announces changes with a Darwin notification.
//  The video itself no longer goes through here: since the H.264 mirror it travels over
//  a Unix socket (see MirrorProtocol.swift / MirrorSender.swift / MirrorReceiver.swift).
//

import Foundation

/// Broadcast state shared between the extension and the app.
final class FrameChannel {
    /// The single instance used by both processes (each process has its own copy,
    /// backed by the same App Group defaults).
    static let shared = FrameChannel()

    /// Shared defaults in the App Group, or the app's own defaults if the group is
    /// missing (e.g. unsigned simulator builds), so the app still runs.
    private let defaults: UserDefaults

    private init() {
        defaults = UserDefaults(suiteName: MirrorConfig.appGroup) ?? .standard
    }

    /// True while the extension says a broadcast is running.
    var isBroadcastActive: Bool { defaults.bool(forKey: "broadcastActive") }

    /// Called by the extension when the broadcast starts or stops.
    func setBroadcastActive(_ active: Bool) {
        defaults.set(active, forKey: "broadcastActive")
        post(MirrorConfig.stateNotification)
    }

    /// Clears the flag (used by UI tests via `-resetState`).
    func reset() {
        defaults.set(false, forKey: "broadcastActive")
    }

    /// Posts a system-wide Darwin notification that the other process observes.
    private func post(_ name: String) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName(name as CFString), nil, nil, true)
    }
}

/// Observes a cross-process Darwin notification; handler runs on the main queue.
final class DarwinObserver {
    /// The notification name being observed.
    private let name: String
    /// Called on the main queue each time the notification is posted.
    private let handler: () -> Void

    /// Starts observing `name`.
    init(name: String, handler: @escaping () -> Void) {
        self.name = name
        self.handler = handler
        // Darwin notifications use a C callback that can't capture Swift context, so
        // `self` is passed as an opaque pointer and recovered inside the callback.
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            { _, observer, _, _, _ in
                guard let observer else { return }
                let me = Unmanaged<DarwinObserver>.fromOpaque(observer).takeUnretainedValue()
                // Callbacks can arrive on any thread; UI code expects the main queue.
                DispatchQueue.main.async { me.handler() }
            },
            name as CFString, nil, .deliverImmediately)
    }

    /// Stops observing, so the callback never fires with a dangling pointer.
    deinit {
        CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                           Unmanaged.passUnretained(self).toOpaque(),
                                           CFNotificationName(name as CFString), nil)
    }
}
