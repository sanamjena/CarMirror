//
//  PhoneUI.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  The iPhone side of the app. It creates the phone window and the two tabs
//  (Mirror and IPTV), and contains the whole Mirror tab: a live Status section
//  (CarPlay, screen sharing, location), the "Start sharing screen" button that
//  opens Apple's broadcast picker, the location-permission prompt and short
//  how-to steps. The IPTV tab itself lives in App/IPTV/IPTVViews.swift.
//
import SwiftUI
import ReplayKit

/// Creates the window on the iPhone's own screen.
///
/// Registered in Info.plist (project.yml) for the normal
/// `UIWindowSceneSessionRoleApplication` role; the car screen has its own delegate
/// (CarPlaySceneDelegate). UIKit is the host and the content is SwiftUI.
final class PhoneSceneDelegate: UIResponder, UIWindowSceneDelegate {
    /// The phone window. Must be kept here, or it would be freed and vanish.
    var window: UIWindow?

    /// Called by iOS when the phone scene is created (app launch, or reopening).
    ///
    /// - Parameters:
    ///   - scene: The new scene; expected to be a `UIWindowScene`.
    ///   - session: Scene session info (unused).
    ///   - connectionOptions: Launch details such as URLs or shortcuts (unused).
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        // Only window scenes can host a UIWindow; ignore anything else.
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        // UIHostingController wraps the SwiftUI view tree so UIKit can display it.
        window.rootViewController = UIHostingController(rootView: RootTabView())
        // Make it the key window (receives input) and show it.
        window.makeKeyAndVisible()
        self.window = window
    }
}

/// The phone's top-level UI: a tab bar with Mirror and IPTV.
struct RootTabView: View {
    /// Two tabs, each with a title and SF Symbol in the tab bar. The labels
    /// "Mirror" and "IPTV" are also what the UI tests tap.
    var body: some View {
        TabView {
            MirrorTabView().tabItem { Label("Mirror", systemImage: "rectangle.on.rectangle") }
            IPTVRootView().tabItem { Label("IPTV", systemImage: "tv") }
            SettingsView().tabItem { Label("Settings", systemImage: "gearshape") }
        }
    }
}

/// Screen sharing is "on" only if the extension says so AND frames are still arriving,
/// so a crashed extension doesn't leave the status stuck on.
///
/// If the extension is killed (for example for using too much memory) it never gets
/// to clear the "broadcast active" flag, so the flag alone can't be trusted
/// (docs/UX_AUDIT.md, M2). Main thread only.
final class MirrorStatusModel: ObservableObject {
    /// Whether to show "Screen sharing: On". `private(set)`: views read it, only this class writes it.
    @Published private(set) var isSharing = false
    /// Hears "broadcast started/stopped" from the extension for an instant update.
    private var observer: DarwinObserver?
    /// Re-checks every 2 s, which catches a crashed extension (frames stop, no notification).
    private var timer: Timer?

    /// Computes the initial value, then starts listening and polling.
    init() {
        refresh()
        // The handler runs on the main queue (DarwinObserver guarantees it).
        observer = DarwinObserver(name: MirrorConfig.stateNotification) { [weak self] in self?.refresh() }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.refresh() }
    }

    /// Stops the timer; the run loop would otherwise keep it firing.
    deinit { timer?.invalidate() }

    /// Recomputes `isSharing` from the shared flag and the age of the latest frame.
    private func refresh() {
        let channel = FrameChannel.shared
        // Frames count as fresh if the newest is under 5 s old. No frame at all counts
        // as fresh too: setBroadcastActive(true) deletes old frames, so right after
        // starting there is briefly no file yet.
        let framesFresh = channel.latestFrameAge.map { $0 < 5 } ?? true  // no frame yet = just started
        let sharing = channel.isBroadcastActive && framesFresh
        // Only assign when it changed, so SwiftUI isn't asked to redraw every 2 s for nothing.
        if sharing != isSharing { isSharing = sharing }
    }
}

/// Owns the system broadcast picker so a normal SwiftUI button can open it.
///
/// iOS only lets a broadcast be started through Apple's own
/// `RPSystemBroadcastPickerView`, a small round button with no public "open" method.
/// To use our own big, labelled button instead (docs/UX_AUDIT.md, M1), the picker is
/// kept nearly invisible in the view hierarchy and its internal button is pressed in code.
final class BroadcastPickerController: ObservableObject {
    /// The single picker instance. Created once in a closure so it can be configured inline.
    let pickerView: RPSystemBroadcastPickerView = {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        // Show only CarMirror's extension in the sheet, not every broadcast app installed.
        picker.preferredExtension = MirrorConfig.broadcastExtensionID
        // Hide the microphone toggle; the mirror never uses audio.
        picker.showsMicrophoneButton = false
        return picker
    }()

    /// Opens the system "Screen Broadcast" sheet, as if the user had tapped the picker.
    ///
    /// The picker's tappable control is an internal `UIButton` subview. Sending it touch
    /// events triggers its action, which presents the sheet. This relies on the picker's
    /// private view layout, which Apple could change. Main thread only.
    func present() {
        for case let button as UIButton in pickerView.subviews { button.sendActions(for: .allTouchEvents) }
    }
}

/// Puts the controller's UIKit picker view into the SwiftUI hierarchy.
///
/// The picker must be in a window for its button to present the sheet, so it is
/// attached as a background of the Mirror tab (see `MirrorTabView.body`).
private struct BroadcastPickerHost: UIViewRepresentable {
    /// Owner of the picker view; the same instance is returned every time.
    let controller: BroadcastPickerController
    /// Returns the existing picker rather than creating a new one, so `present()`
    /// presses the button of the picker that is actually on screen.
    func makeUIView(context: Context) -> RPSystemBroadcastPickerView { controller.pickerView }
    /// Nothing changes over time, so there is nothing to update.
    func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {}
}

/// The Mirror tab: status, the share button, location permission and how-to steps.
///
/// Redraws automatically whenever any of the observed objects publishes a change.
struct MirrorTabView: View {
    /// Screen-sharing status. `@StateObject`: created once and owned by this view.
    @StateObject private var status = MirrorStatusModel()
    /// The hidden broadcast picker. `@StateObject` so the same picker survives redraws.
    @StateObject private var picker = BroadcastPickerController()
    /// GPS/location state. `@ObservedObject` because the shared singleton is owned elsewhere.
    @ObservedObject private var driving = DrivingMonitor.shared
    /// Whether a CarPlay screen is connected (set by CarPlaySceneDelegate).
    @ObservedObject private var car = CarConnection.shared
    /// IPTV playback state, used for the "IPTV is playing" footer.
    @ObservedObject private var playback = PlaybackCenter.shared

    /// The tab's content: a grouped list in a navigation stack.
    var body: some View {
        NavigationStack {
            List {
                // Status: each row shows a value in green when OK, grey otherwise
                // (colour plus text, so it doesn't depend on colour alone).
                // The accessibility identifiers let UI tests find each row.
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
                    // IPTV takes priority on the car screen; explain why the mirror isn't showing.
                    if playback.state != .idle {
                        Text("IPTV is playing, so the car screen shows TV instead of your iPhone screen.")
                    }
                }

                // The main action. One button both starts and stops: the system sheet it
                // opens offers "Start Broadcast" or "Stop Broadcast" as appropriate.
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

                // Shown only when location isn't allowed: the car screen stays blank without it.
                if !driving.isAuthorized {
                    Section {
                        // Once denied, iOS won't ask again; the user must change it in Settings.
                        if driving.isDenied {
                            Button("Open Settings") {
                                // Opens this app's page in the Settings app.
                                if let url = URL(string: UIApplication.openSettingsURLString) {
                                    UIApplication.shared.open(url)
                                }
                            }
                        } else {
                            // Not decided yet: show the system permission prompt.
                            Button("Allow location access") { driving.requestAuthorization() }
                        }
                    } footer: {
                        Text("CarMirror uses your speed to show video only while parked. Without location access the car screen stays blank.")
                    }
                }

                // Numbered steps for first-time users.
                Section("How to use") {
                    StepRow(number: 1, text: "Connect your iPhone to CarPlay.")
                    StepRow(number: 2, text: "Open CarMirror on the car screen.")
                    StepRow(number: 3, text: "Start sharing here, or pick a channel in the IPTV tab.")
                    StepRow(number: 4, text: "Video pauses while driving and comes back when you park.")
                }
            }
            .navigationTitle("Mirror")
            // Host the real broadcast picker behind the list: 1×1 pt and almost transparent
            // so the user never sees it, but still in the window (opacity 0.01, not 0 or
            // hidden) so its button can present the system sheet when `present()` is called.
            .background(BroadcastPickerHost(controller: picker).frame(width: 1, height: 1).opacity(0.01))
        }
    }

    /// Text for the Location status row: "Allowed", "Denied" or "Not set".
    private var locationText: String {
        if driving.isAuthorized { return "Allowed" }
        return driving.isDenied ? "Denied" : "Not set"
    }
}

/// One row of the Status section: icon and title on the left, a coloured value on the right.
struct StatusRow: View {
    /// Row name, e.g. "CarPlay".
    let title: String
    /// SF Symbol name shown next to the title.
    let symbol: String
    /// Current value, e.g. "Connected".
    let value: String
    /// Green value when true, grey (secondary) when false.
    let isOK: Bool

    /// The row layout.
    var body: some View {
        HStack {
            Label(title, systemImage: symbol)
            // Pushes the value to the trailing edge.
            Spacer()
            Text(value).foregroundStyle(isOK ? Color.green : Color.secondary)
        }
        // VoiceOver reads the row as one item, e.g. "CarPlay, Connected".
        .accessibilityElement(children: .combine)
    }
}

/// One numbered step in "How to use": a number in a tinted circle, then the text.
struct StepRow: View {
    /// The step number shown in the circle.
    let number: Int
    /// The instruction text.
    let text: String

    /// The row layout.
    var body: some View {
        // Align on the first text baseline so the number lines up with the first
        // line of a wrapped instruction.
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .font(.subheadline.bold())
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.accentColor.opacity(0.15)))
            Text(text)
        }
        // VoiceOver reads "1, Connect your iPhone to CarPlay." as one element.
        .accessibilityElement(children: .combine)
    }
}
