import CarPlay
import Combine

/// Connects as a CarPlay navigation app: the CPWindow is ours to draw on.
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var interfaceController: CPInterfaceController?
    private var carWindow: CPWindow?
    private var mapTemplate: CPMapTemplate?
    private var playbackSubscription: AnyCancellable?

    func templateApplicationScene(_ scene: CPTemplateApplicationScene,
                                  didConnect interfaceController: CPInterfaceController,
                                  to window: CPWindow) {
        self.interfaceController = interfaceController
        carWindow = window
        window.rootViewController = MirrorViewController()

        let mapTemplate = CPMapTemplate()
        mapTemplate.automaticallyHidesNavigationBar = true
        self.mapTemplate = mapTemplate
        interfaceController.setRootTemplate(mapTemplate, animated: false, completion: nil)

        playbackSubscription = PlaybackCenter.shared.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in self?.updateMapButtons(for: state) }
        CarConnection.shared.isConnected = true
    }

    func templateApplicationScene(_ scene: CPTemplateApplicationScene,
                                  didDisconnect interfaceController: CPInterfaceController,
                                  from window: CPWindow) {
        CarConnection.shared.isConnected = false
        playbackSubscription = nil
        window.rootViewController = nil
        carWindow = nil
        mapTemplate = nil
        self.interfaceController = nil
    }

    /// A Stop button on the car screen while IPTV is loading, playing or failed.
    private func updateMapButtons(for state: PlaybackState) {
        guard let mapTemplate else { return }
        guard state != .idle else {
            mapTemplate.mapButtons = []
            return
        }
        let stop = CPMapButton { _ in PlaybackCenter.shared.stop() }
        stop.image = UIImage(systemName: "stop.fill")
        mapTemplate.mapButtons = [stop]
    }
}
