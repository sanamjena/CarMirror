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

final class PhoneModel: ObservableObject {
    @Published var broadcasting = FrameChannel.shared.isBroadcastActive
    private var observer: DarwinObserver?

    init() {
        observer = DarwinObserver(name: MirrorConfig.stateNotification) { [weak self] in
            self?.broadcasting = FrameChannel.shared.isBroadcastActive
        }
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

struct MirrorTabView: View {
    @StateObject private var model = PhoneModel()

    var body: some View {
        VStack(spacing: 24) {
            Text("CarMirror").font(.largeTitle.bold())
            Label(model.broadcasting ? "Sharing screen" : "Not sharing",
                  systemImage: model.broadcasting ? "dot.radiowaves.left.and.right" : "pause.circle")
                .foregroundStyle(model.broadcasting ? Color.green : Color.secondary)
            BroadcastPicker().frame(width: 80, height: 80)
            Text("Tap the button, choose CarMirror, then Start Broadcast. Open CarMirror on your car's CarPlay screen. The mirror pauses automatically while the car is moving.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("Allow location (required)") { DrivingMonitor.shared.requestAuthorization() }
                .buttonStyle(.borderedProminent)
        }
        .padding()
    }
}

struct BroadcastPicker: UIViewRepresentable {
    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 80, height: 80))
        picker.preferredExtension = MirrorConfig.broadcastExtensionID
        picker.showsMicrophoneButton = false
        return picker
    }
    func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {}
}
