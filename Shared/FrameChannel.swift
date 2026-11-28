//
//  FrameChannel.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  The bridge between the two processes. The broadcast extension and the main app
//  run separately and cannot share memory, so the extension writes each frame as
//  frame.jpg in the shared App Group folder and posts a Darwin notification; the
//  app hears the notification and reads the file. A "broadcast active" flag is kept
//  in shared UserDefaults. Compiled into both the app and the extension.
//
import Foundation

/// Passes frames and broadcast state between the extension and the app via the App Group.
///
/// Each process (app and extension) gets its own `shared` instance; they talk only
/// through the files and defaults on disk plus Darwin notifications. Methods do
/// blocking file I/O on the caller's thread and keep no mutable in-memory state,
/// so they may be called from any thread.
final class FrameChannel {
    /// The single instance for this process. `private init` stops anyone making another.
    static let shared = FrameChannel()

    /// Folder where frame.jpg lives: the App Group container, or a temp folder as a fallback.
    private let containerURL: URL
    /// Where the broadcast-active flag is stored: the App Group's shared defaults
    /// suite when available, otherwise this process's standard defaults.
    private let defaults: UserDefaults
    /// True when the App Group container isn't available (e.g. unsigned simulator builds).
    /// The app still runs, but the extension and app can't share frames.
    let isUsingFallbackStorage: Bool
    /// Full path of the single frame file. Each new frame overwrites the previous one,
    /// so disk use stays at one JPEG no matter how long the broadcast runs.
    private var frameURL: URL { containerURL.appendingPathComponent("frame.jpg") }

    /// Finds the shared App Group folder, falling back to a temp folder if it is missing.
    ///
    /// The fallback exists because `containerURL(forSecurityApplicationGroupIdentifier:)`
    /// returns nil when the App Group entitlement is missing (unsigned or simulator
    /// builds, or a mistyped group ID). Earlier versions crashed at launch in that
    /// case (see docs/UX_AUDIT.md, R2); now the app keeps working on its own and
    /// only mirroring is unavailable.
    private init() {
        if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: MirrorConfig.appGroup) {
            // Normal case: a folder both processes can read and write.
            containerURL = url
            isUsingFallbackStorage = false
        } else {
            // No App Group: use this process's private temp folder. The other process
            // can't see it, but nothing crashes.
            containerURL = FileManager.default.temporaryDirectory
            isUsingFallbackStorage = true
        }
        // Shared defaults suite for the broadcast flag; `.standard` if the suite can't be created.
        defaults = UserDefaults(suiteName: MirrorConfig.appGroup) ?? .standard
    }

    /// Called by the extension: saves one JPEG frame and tells the app it is there.
    ///
    /// - Parameter data: The encoded JPEG bytes.
    ///
    /// Side effects: overwrites frame.jpg and posts `MirrorConfig.frameNotification`.
    /// Errors are ignored (`try?`): losing one frame is harmless, the next one follows shortly.
    func publish(frame data: Data) {
        // `.atomic` writes to a temporary file and then renames it into place, so the
        // app never reads a half-written JPEG while the extension is mid-write.
        try? data.write(to: frameURL, options: .atomic)
        post(MirrorConfig.frameNotification)
    }

    /// Called by the app: reads the most recent frame, or nil if there is none or it can't be read.
    /// Blocking file read, so the app calls it on a background queue.
    func latestFrame() -> Data? { try? Data(contentsOf: frameURL) }

    /// Seconds since the last frame was written, or nil if there is no frame.
    ///
    /// Uses the file's modification date, so it works across processes without any
    /// extra bookkeeping. The phone's Mirror tab uses it to spot a crashed extension.
    var latestFrameAge: TimeInterval? {
        // Read the file's attributes; fails (nil) when frame.jpg doesn't exist yet.
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: frameURL.path),
              let date = attrs[.modificationDate] as? Date else { return nil }
        return Date().timeIntervalSince(date)
    }

    /// Whether the extension says a broadcast is running, read from the shared defaults.
    var isBroadcastActive: Bool { defaults.bool(forKey: "broadcastActive") }

    /// Called by the extension when a broadcast starts (`true`) or finishes (`false`).
    ///
    /// Side effects: on start, deletes any old frame; stores the flag; posts
    /// `MirrorConfig.stateNotification` so the app refreshes right away.
    func setBroadcastActive(_ active: Bool) {
        // Deleting the old frame on start means the car screen never flashes a stale
        // image from a previous session, and the frame age restarts from "no frame".
        if active { try? FileManager.default.removeItem(at: frameURL) }  // drop frames from older sessions
        defaults.set(active, forKey: "broadcastActive")
        post(MirrorConfig.stateNotification)
    }

    /// Clears everything: deletes the frame and marks the broadcast as not active.
    ///
    /// Used by the `-resetState` launch argument (UI tests) to start from a blank state.
    /// Unlike `setBroadcastActive`, it posts no notification.
    func reset() {
        try? FileManager.default.removeItem(at: frameURL)
        defaults.set(false, forKey: "broadcastActive")
    }

    /// Posts a Darwin notification with the given name to every process on the device.
    ///
    /// Darwin notifications are the simplest cross-process signal on iOS, but they carry
    /// no payload (the object and userInfo arguments are ignored, hence `nil, nil`), so
    /// the actual data travels through the App Group file and defaults instead.
    /// The final `true` asks for immediate delivery.
    private func post(_ name: String) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName(name as CFString), nil, nil, true)
    }
}

/// Observes a cross-process Darwin notification; handler runs on the main queue.
///
/// A Swift-friendly wrapper around the C-level `CFNotificationCenter` API. Create one
/// and keep it alive for as long as you want to hear the notification; releasing it
/// (deinit) unregisters it automatically.
final class DarwinObserver {
    /// The notification name being observed (kept so deinit can unregister it).
    private let name: String
    /// The closure to run, on the main queue, each time the notification arrives.
    private let handler: () -> Void

    /// Starts observing immediately.
    ///
    /// - Parameters:
    ///   - name: The Darwin notification name, e.g. `MirrorConfig.frameNotification`.
    ///   - handler: Called on the main queue for each notification. Callers capture
    ///     `[weak self]` so the observer doesn't keep its owner alive.
    init(name: String, handler: @escaping () -> Void) {
        self.name = name
        self.handler = handler
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            // The callback below is a plain C function pointer, so it cannot capture
            // `self` like a Swift closure. Instead `self` is converted to a raw pointer
            // and passed as the "observer" value; CF hands it back to the callback.
            // `passUnretained` does not add a retain, so there is no retain cycle;
            // in exchange deinit must remove the observer before this object is freed.
            Unmanaged.passUnretained(self).toOpaque(),
            { _, observer, _, _, _ in
                // The raw pointer we registered above; nil should never happen.
                guard let observer else { return }
                // Turn the raw pointer back into our DarwinObserver object (without retaining it).
                let me = Unmanaged<DarwinObserver>.fromOpaque(observer).takeUnretainedValue()
                // Hop to the main queue: the handlers update UIKit views and @Published
                // properties, which must only be touched on the main thread.
                DispatchQueue.main.async { me.handler() }
            },
            // Darwin notifications ignore the `object` argument, so nil.
            name as CFString, nil, .deliverImmediately)
    }

    /// Unregisters from the Darwin center so CF never calls back with a pointer to a freed object.
    deinit {
        CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                           Unmanaged.passUnretained(self).toOpaque(),
                                           CFNotificationName(name as CFString), nil)
    }
}
