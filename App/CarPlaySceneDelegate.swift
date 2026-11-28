//
//  CarPlaySceneDelegate.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  Handles the CarPlay screen. iOS calls this delegate when the iPhone is plugged
//  into (or wirelessly joins) a CarPlay car and the user opens CarMirror there.
//  Because the app is registered as a CarPlay *navigation* app, CarPlay hands it a
//  CPWindow it may draw its own pixels in; this file puts MirrorViewController in
//  that window and shows a Stop button while IPTV is active.
//

import CarPlay
import Combine

/// Connects as a CarPlay navigation app: the CPWindow is ours to draw on.
///
/// Registered in Info.plist (project.yml) under the
/// `CPTemplateApplicationSceneSessionRoleApplication` scene role, so iOS creates it
/// for the car display. Normal CarPlay apps may only show Apple's templates
/// (lists, grids); navigation apps also get a `CPWindow` for drawing a map. CarMirror
/// uses that window to show the mirrored phone screen or IPTV video instead of a map.
/// All callbacks arrive on the main thread.
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    /// CarPlay's controller for the template stack (the system UI layered over our window).
    /// Kept so the root template stays alive while connected.
    private var interfaceController: CPInterfaceController?
    /// The car-screen window we draw into. Held strongly while CarPlay is connected.
    private var carWindow: CPWindow?
    /// The root template. A navigation app must show a `CPMapTemplate`; it is left
    /// empty (no map) and only used to host the Stop map button.
    private var mapTemplate: CPMapTemplate?
    /// Subscription to IPTV playback state, used to show or hide the Stop button.
    /// Setting it to nil cancels the subscription.
    private var playbackSubscription: AnyCancellable?

    /// Called when the car screen connects and CarMirror is opened on it.
    ///
    /// - Parameters:
    ///   - scene: The CarPlay scene (unused directly).
    ///   - interfaceController: Used to set the root template.
    ///   - window: The car display's window; we put our own view controller in it.
    ///
    /// Side effects: builds the car UI, starts observing playback state and marks
    /// CarPlay as connected so the phone's Mirror tab shows "Connected".
    func templateApplicationScene(_ scene: CPTemplateApplicationScene,
                                  didConnect interfaceController: CPInterfaceController,
                                  to window: CPWindow) {
        // Keep references; CarPlay doesn't retain these for us.
        self.interfaceController = interfaceController
        carWindow = window
        // Our view controller fills the car window and decides what to draw
        // (mirror frames, IPTV video or a status message).
        window.rootViewController = MirrorViewController()

        // A navigation app must have a map template as its root. It draws nothing
        // itself; our view controller's pixels show through underneath it.
        let mapTemplate = CPMapTemplate()
        // Hide the template's navigation bar when it isn't being used, so it
        // covers as little of the video as possible.
        mapTemplate.automaticallyHidesNavigationBar = true
        self.mapTemplate = mapTemplate
        // No animation: this is the first and only template, shown at connection.
        interfaceController.setRootTemplate(mapTemplate, animated: false, completion: nil)

        // Watch IPTV playback so the car screen gets a Stop button while a channel is
        // loading, playing or has failed. `$state` is the @Published publisher; it
        // emits the current value right away and then every change.
        playbackSubscription = PlaybackCenter.shared.$state
            // Deliver on the main queue: CarPlay templates must be updated on the main
            // thread, and this also runs the sink after the new value has been stored.
            .receive(on: DispatchQueue.main)
            // `[weak self]` avoids a retain cycle (self owns the subscription, which owns the closure).
            .sink { [weak self] state in self?.updateMapButtons(for: state) }
        // Tell the phone UI that a car screen is attached (shown in the Status section).
        CarConnection.shared.isConnected = true
    }

    /// Called when the car screen goes away (unplugged, car off, or app closed on CarPlay).
    ///
    /// Releases everything created in `didConnect` so the view controller, its timers
    /// and observers are freed and nothing keeps drawing to a window that no longer exists.
    func templateApplicationScene(_ scene: CPTemplateApplicationScene,
                                  didDisconnect interfaceController: CPInterfaceController,
                                  from window: CPWindow) {
        // Phone's Status section switches back to "Not connected".
        CarConnection.shared.isConnected = false
        // Cancel the playback subscription.
        playbackSubscription = nil
        // Drop the view controller so its deinit runs (stops its refresh timer).
        window.rootViewController = nil
        carWindow = nil
        mapTemplate = nil
        self.interfaceController = nil
    }

    /// A Stop button on the car screen while IPTV is loading, playing or failed.
    ///
    /// - Parameter state: The current IPTV playback state.
    ///
    /// Main thread only (called from the main-queue sink above). With `.idle` the
    /// buttons are removed so the mirror is unobstructed.
    private func updateMapButtons(for state: PlaybackState) {
        // The template is nil after disconnect; nothing to update then.
        guard let mapTemplate else { return }
        // Nothing playing: no buttons.
        guard state != .idle else {
            mapTemplate.mapButtons = []
            return
        }
        // Map buttons are the only tappable controls a map template offers over the
        // video. Tapping this one stops IPTV, and the car screen goes back to the mirror.
        let stop = CPMapButton { _ in PlaybackCenter.shared.stop() }
        // SF Symbol so it looks like a standard CarPlay control.
        stop.image = UIImage(systemName: "stop.fill")
        // Replace (not append) so repeated state changes never add duplicate buttons.
        mapTemplate.mapButtons = [stop]
    }
}
