//
//  AppDelegate.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  The app's entry point. It has almost no work to do, because the windows are
//  created by the two scene delegates (PhoneSceneDelegate for the iPhone screen,
//  CarPlaySceneDelegate for the car screen) that Info.plist (generated from
//  project.yml) registers. In Debug builds it also reads the launch arguments
//  that the UI tests pass to start the app in a clean, offline-testable state.
//
import UIKit

/// The application delegate: the object iOS creates first when CarMirror launches.
///
/// `@main` marks this class as the program's entry point, so no `main.swift` file is needed.
/// It inherits from `UIResponder` (as all app delegates do) and adopts
/// `UIApplicationDelegate` to receive app-level lifecycle callbacks.
/// Window and UI setup is NOT done here: because the app uses scenes
/// (`UIApplicationSceneManifest` in Info.plist), iOS hands each screen (phone, CarPlay)
/// to its own scene delegate instead.
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    /// Called once on the main thread when the app process has finished launching.
    ///
    /// - Parameters:
    ///   - application: The shared `UIApplication` instance.
    ///   - launchOptions: Why the app was launched (unused here).
    /// - Returns: `true` to tell iOS the launch succeeded and it may continue.
    ///
    /// Side effects (Debug builds only): may wipe saved state or swap in a fake
    /// IPTV server, depending on the launch arguments described below.
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // Test hooks are compiled only into Debug builds, so a Release build can
        // never be told to delete the user's login or talk to a fake server.
        #if DEBUG
        // The command-line arguments the process was started with. Xcode schemes and
        // XCUITest (`app.launchArguments = ["-resetState", "-mockXtream"]` in
        // Tests/UI/CarMirrorUITests.swift) set these.
        let arguments = ProcessInfo.processInfo.arguments
        // "-resetState": start every UI test from a known blank state, as if the app
        // had just been installed, so results don't depend on an earlier run.
        if arguments.contains("-resetState") {
            // Remove any saved Xtream login (server, username, password) from the Keychain.
            CredentialStore.delete()
            // Delete the last mirrored frame and clear the "broadcast active" flag in the App Group.
            FrameChannel.shared.reset()
            // Forget any saved Trakt sign-in.
            KeychainStore.delete(service: TraktAccount.keychainService)
        }
        // "-mockXtream": route every Xtream Codes network request through an in-process
        // fake server (MockXtreamURLProtocol, login demo/demo), so UI tests run
        // offline and get the same predictable channels and categories every time.
        if arguments.contains("-mockXtream") {
            XtreamClient.defaultSession = MockXtreamURLProtocol.makeSession()
        }
        // "-mockTrakt": use fake Trakt keys and a fake Trakt server (MockTraktURLProtocol)
        // so sign-in and For You can be tested without a real Trakt account. Must run
        // before TraktAccount.shared is first used, which happens when the UI is built.
        if arguments.contains("-mockTrakt") {
            TraktConfig.override = (clientID: "mock-client-id", clientSecret: "mock-client-secret")
            TraktClient.defaultSession = MockTraktURLProtocol.makeSession()
        }
        #endif
        // Listen for the broadcast extension's video from the start, so the Mirror tab
        // knows when frames arrive even before a car is connected.
        MirrorHub.shared.start()
        // Pick up a pairing file copied in for "Touch in the car", and reconnect if it's on.
        TouchForwarder.shared.resume()
        // Nothing else to do here; the scene delegates build the UI.
        return true
    }
}
