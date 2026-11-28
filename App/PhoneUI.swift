import SwiftUI
import ReplayKit

final class PhoneSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = UIHostingController(rootView: RootTabView())
        window.makeKeyAndVisible()
        self.window = window
    }
}

struct RootTabView: View {
    var body: some View {
        TabView {
            MirrorTabView().tabItem { Label("Mirror", systemImage: "rectangle.on.rectangle") }
            IPTVRootView().tabItem { Label("IPTV", systemImage: "tv") }
        }
    }
}

/// Screen sharing is "on" only if the extension says so AND frames are still arriving,
/// so a crashed extension doesn't leave the status stuck on.
final class MirrorStatusModel: ObservableObject {
    @Published private(set) var isSharing = false
    private var observer: DarwinObserver?
    private var timer: Timer?

    init() {
        refresh()
        observer = DarwinObserver(name: MirrorConfig.stateNotification) { [weak self] in self?.refresh() }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.refresh() }
    }

    deinit { timer?.invalidate() }

    private func refresh() {
        let channel = FrameChannel.shared
        let framesFresh = channel.latestFrameAge.map { $0 < 5 } ?? true  // no frame yet = just started
        let sharing = channel.isBroadcastActive && framesFresh
        if sharing != isSharing { isSharing = sharing }
    }
}

/// Owns the system broadcast picker so a normal SwiftUI button can open it.
final class BroadcastPickerController: ObservableObject {
    let pickerView: RPSystemBroadcastPickerView = {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        picker.preferredExtension = MirrorConfig.broadcastExtensionID
        picker.showsMicrophoneButton = false
        return picker
    }()

    func present() {
        for case let button as UIButton in pickerView.subviews { button.sendActions(for: .allTouchEvents) }
    }
}

private struct BroadcastPickerHost: UIViewRepresentable {
    let controller: BroadcastPickerController
    func makeUIView(context: Context) -> RPSystemBroadcastPickerView { controller.pickerView }
    func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {}
}

struct MirrorTabView: View {
    @StateObject private var status = MirrorStatusModel()
    @StateObject private var picker = BroadcastPickerController()
    @ObservedObject private var driving = DrivingMonitor.shared
    @ObservedObject private var car = CarConnection.shared
    @ObservedObject private var playback = PlaybackCenter.shared

    var body: some View {
        NavigationStack {
            List {
                Section {
                    StatusRow(title: "CarPlay", symbol: "car",
                              value: car.isConnected ? "Connected" : "Not connected", isOK: car.isConnected)
                        .accessibilityIdentifier("status-carplay")
                    StatusRow(title: "Screen sharing", symbol: "rectangle.on.rectangle",
                              value: status.isSharing ? "On" : "Off", isOK: status.isSharing)
                        .accessibilityIdentifier("status-sharing")
                    StatusRow(title: "Location", symbol: "location", value: locationText, isOK: driving.isAuthorized)
                        .accessibilityIdentifier("status-location")
                } header: {
                    Text("Status")
                } footer: {
                    if playback.state != .idle {
                        Text("IPTV is playing, so the car screen shows TV instead of your iPhone screen.")
                    }
                }

                Section {
                    Button { picker.present() } label: {
                        Label(status.isSharing ? "Stop sharing" : "Start sharing screen",
                              systemImage: status.isSharing ? "stop.circle.fill" : "record.circle")
                            .font(.headline)
                    }
                    .accessibilityIdentifier("shareButton")
                } footer: {
                    Text("In the window that opens, choose CarMirror, then tap Start Broadcast.")
                }

                if !driving.isAuthorized {
                    Section {
                        if driving.isDenied {
                            Button("Open Settings") {
                                if let url = URL(string: UIApplication.openSettingsURLString) {
                                    UIApplication.shared.open(url)
                                }
                            }
                        } else {
                            Button("Allow location access") { driving.requestAuthorization() }
                        }
                    } footer: {
                        Text("CarMirror uses your speed to show video only while parked. Without location access the car screen stays blank.")
                    }
                }

                Section("How to use") {
                    StepRow(number: 1, text: "Connect your iPhone to CarPlay.")
                    StepRow(number: 2, text: "Open CarMirror on the car screen.")
                    StepRow(number: 3, text: "Start sharing here, or pick a channel in the IPTV tab.")
                    StepRow(number: 4, text: "Video pauses while driving and comes back when you park.")
                }
            }
            .navigationTitle("Mirror")
            .background(BroadcastPickerHost(controller: picker).frame(width: 1, height: 1).opacity(0.01))
        }
    }

    private var locationText: String {
        if driving.isAuthorized { return "Allowed" }
        return driving.isDenied ? "Denied" : "Not set"
    }
}

struct StatusRow: View {
    let title: String
    let symbol: String
    let value: String
    let isOK: Bool

    var body: some View {
        HStack {
            Label(title, systemImage: symbol)
            Spacer()
            Text(value).foregroundStyle(isOK ? Color.green : Color.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

struct StepRow: View {
    let number: Int
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .font(.subheadline.bold())
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.accentColor.opacity(0.15)))
            Text(text)
        }
        .accessibilityElement(children: .combine)
    }
}
