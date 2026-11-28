import Foundation

/// Passes frames and broadcast state between the extension and the app via the App Group.
final class FrameChannel {
    static let shared = FrameChannel()

    private let containerURL: URL
    private let defaults: UserDefaults
    private var frameURL: URL { containerURL.appendingPathComponent("frame.jpg") }

    private init() {
        guard let url = FileManager.default.containerURL(
                forSecurityApplicationGroupIdentifier: MirrorConfig.appGroup),
              let defaults = UserDefaults(suiteName: MirrorConfig.appGroup) else {
            fatalError("App Group \(MirrorConfig.appGroup) is not configured for this target")
        }
        containerURL = url
        self.defaults = defaults
    }

    func publish(frame data: Data) {
        try? data.write(to: frameURL, options: .atomic)
        post(MirrorConfig.frameNotification)
    }

    func latestFrame() -> Data? { try? Data(contentsOf: frameURL) }

    var isBroadcastActive: Bool { defaults.bool(forKey: "broadcastActive") }

    func setBroadcastActive(_ active: Bool) {
        defaults.set(active, forKey: "broadcastActive")
        post(MirrorConfig.stateNotification)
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
