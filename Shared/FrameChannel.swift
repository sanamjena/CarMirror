import Foundation

/// Passes frames and broadcast state between the extension and the app via the App Group.
final class FrameChannel {
    static let shared = FrameChannel()

    private let containerURL: URL
    private let defaults: UserDefaults
    /// True when the App Group container isn't available (e.g. unsigned simulator builds).
    /// The app still runs, but the extension and app can't share frames.
    let isUsingFallbackStorage: Bool
    private var frameURL: URL { containerURL.appendingPathComponent("frame.jpg") }

    private init() {
        if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: MirrorConfig.appGroup) {
            containerURL = url
            isUsingFallbackStorage = false
        } else {
            containerURL = FileManager.default.temporaryDirectory
            isUsingFallbackStorage = true
        }
        defaults = UserDefaults(suiteName: MirrorConfig.appGroup) ?? .standard
    }

    func publish(frame data: Data) {
        try? data.write(to: frameURL, options: .atomic)
        post(MirrorConfig.frameNotification)
    }

    func latestFrame() -> Data? { try? Data(contentsOf: frameURL) }

    /// Seconds since the last frame was written, or nil if there is no frame.
    var latestFrameAge: TimeInterval? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: frameURL.path),
              let date = attrs[.modificationDate] as? Date else { return nil }
        return Date().timeIntervalSince(date)
    }

    var isBroadcastActive: Bool { defaults.bool(forKey: "broadcastActive") }

    func setBroadcastActive(_ active: Bool) {
        if active { try? FileManager.default.removeItem(at: frameURL) }  // drop frames from older sessions
        defaults.set(active, forKey: "broadcastActive")
        post(MirrorConfig.stateNotification)
    }

    func reset() {
        try? FileManager.default.removeItem(at: frameURL)
        defaults.set(false, forKey: "broadcastActive")
    }

    private func post(_ name: String) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName(name as CFString), nil, nil, true)
    }
}

/// Observes a cross-process Darwin notification; handler runs on the main queue.
final class DarwinObserver {
    private let name: String
    private let handler: () -> Void

    init(name: String, handler: @escaping () -> Void) {
        self.name = name
        self.handler = handler
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            { _, observer, _, _, _ in
                guard let observer else { return }
                let me = Unmanaged<DarwinObserver>.fromOpaque(observer).takeUnretainedValue()
                DispatchQueue.main.async { me.handler() }
            },
            name as CFString, nil, .deliverImmediately)
    }

    deinit {
        CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                           Unmanaged.passUnretained(self).toOpaque(),
                                           CFNotificationName(name as CFString), nil)
    }
}
