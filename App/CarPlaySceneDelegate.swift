//
//  CarPlaySceneDelegate.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  Connects CarMirror to the car's CarPlay screen. It registers as a CarPlay navigation
//  app (the only kind allowed to draw its own pixels), puts MirrorViewController in the
//  car window, and adds the car-screen controls:
//  - a "TV" button that opens a menu of Live TV, Movies, Series and For You (Trakt),
//  - playback buttons: previous, play/pause, next and stop.
//  CarPlay doesn't pass taps on the video itself to navigation apps, so all touch
//  control goes through these CarPlay buttons and list screens.
//

import CarPlay
import Combine

/// Delegate for the CarPlay scene, created by iOS when the phone connects to CarPlay.
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    /// Pushes and pops CarPlay screens (templates).
    private var interfaceController: CPInterfaceController?
    /// The car's window, kept so it stays alive while connected.
    private var carWindow: CPWindow?
    /// The root "map" template that hosts our buttons.
    private var mapTemplate: CPMapTemplate?
    /// Re-draws the playback buttons when playback changes.
    private var playbackSubscription: AnyCancellable?

    /// The car connected: set up the window, the root template and the buttons.
    func templateApplicationScene(_ scene: CPTemplateApplicationScene,
                                  didConnect interfaceController: CPInterfaceController,
                                  to window: CPWindow) {
        self.interfaceController = interfaceController
        carWindow = window
        window.rootViewController = MirrorViewController()

        let mapTemplate = CPMapTemplate()
        // Keep the navigation bar visible so the TV button is always reachable
        // (by default CarPlay hides it after a few seconds without interaction).
        mapTemplate.automaticallyHidesNavigationBar = false
        mapTemplate.leadingNavigationBarButtons = [
            CPBarButton(title: "TV") { [weak self] _ in self?.showMenu() }
        ]
        self.mapTemplate = mapTemplate
        interfaceController.setRootTemplate(mapTemplate, animated: false, completion: nil)

        // Any change to state, pause or queue position can change which buttons apply.
        let playback = PlaybackCenter.shared
        playbackSubscription = Publishers.MergeMany(
            playback.$state.map { _ in () }.eraseToAnyPublisher(),
            playback.$isPaused.map { _ in () }.eraseToAnyPublisher(),
            playback.$queueIndex.map { _ in () }.eraseToAnyPublisher()
        )
        // @Published emits before the new value is stored, so read it on the next main-queue turn.
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in self?.updateMapButtons() }
        CarConnection.shared.isConnected = true
    }

    /// The car disconnected: tear everything down.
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

    // MARK: - Playback buttons

    /// Shows previous / play-pause / next / stop while IPTV is loading, playing or failed
    /// (CarPlay allows up to four map buttons). Previous and next are greyed out at the
    /// ends of the queue.
    private func updateMapButtons() {
        guard let mapTemplate else { return }
        let playback = PlaybackCenter.shared
        guard playback.state != .idle else {
            mapTemplate.mapButtons = []
            return
        }
        let previous = mapButton("backward.fill", enabled: playback.hasPrevious) { playback.previous() }
        let playPause = mapButton(playback.isPaused ? "play.fill" : "pause.fill",
                                  enabled: playback.state.isActive) { playback.togglePause() }
        let next = mapButton("forward.fill", enabled: playback.hasNext) { playback.next() }
        let stop = mapButton("stop.fill", enabled: true) { playback.stop() }
        mapTemplate.mapButtons = [previous, playPause, next, stop]
    }

    /// Makes one map button with an SF Symbol.
    private func mapButton(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> CPMapButton {
        let button = CPMapButton { _ in action() }
        button.image = UIImage(systemName: symbol)
        button.isEnabled = enabled
        return button
    }

    // MARK: - TV menu

    /// Opens the top-level TV menu.
    private func showMenu() {
        let iptvSignedIn = IPTVModel.shared.account != nil
        let rows = CarMenu.root(signedInToIPTV: iptvSignedIn, signedInToTrakt: TraktAccount.shared.isSignedIn)
        pushList(title: "TV") { rows }
    }

    /// Pushes a list screen that shows "Loading…" until `load` returns its rows, or the
    /// error message if it throws.
    private func pushList(title: String, load: @escaping () async throws -> [CarMenuRow]) {
        guard let interfaceController else { return }
        let template = CPListTemplate(title: title, sections: [section([CarMenuRow(title: "Loading…", action: .none)])])
        interfaceController.pushTemplate(template, animated: true, completion: nil)
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let rows = CarMenu.limited(try await load(), to: CPListTemplate.maximumItemCount)
                template.updateSections([self.section(rows)])
            } catch {
                template.updateSections([self.section([CarMenuRow(title: "Couldn't load",
                                                                  detail: error.localizedDescription, action: .none)])])
            }
        }
    }

    /// Converts rows into a CarPlay list section, wiring each row's tap to `perform`.
    private func section(_ rows: [CarMenuRow]) -> CPListSection {
        CPListSection(items: rows.map { row in
            let item = CPListItem(text: row.title, detailText: row.detail)
            if row.action == .none {
                item.handler = { _, completion in completion() }
            } else {
                item.accessoryType = .disclosureIndicator
                item.handler = { [weak self] _, completion in
                    self?.perform(row.action)
                    completion()
                }
            }
            return item
        })
    }

    /// Carries out a row's action: opens the next list, or plays and returns to the video.
    private func perform(_ action: CarMenuAction) {
        guard let account = IPTVModel.shared.account else { return }
        let client = XtreamClient(account: account)
        switch action {
        case .openSection(let section):
            pushList(title: section.title) { CarMenu.categories(try await client.categories(section), in: section) }
        case .openCategory(let section, let category):
            pushList(title: category?.name ?? "All \(section.title)") {
                CarMenu.streams(try await client.streams(section, categoryID: category?.id), in: section, client: client)
            }
        case .openSeries(let series):
            pushList(title: series.name) {
                CarMenu.episodes(try await client.seriesInfo(seriesID: series.id), of: series, client: client)
            }
        case .openForYou:
            pushList(title: "For You") {
                let store = SuggestionsStore.shared
                await store.load(account: account)
                switch store.state {
                case .loaded(let recommended, let watchlist):
                    return CarMenu.suggestions(recommended: recommended, watchlist: watchlist, client: client)
                case .failed(let message):
                    return [CarMenuRow(title: "Couldn't load suggestions", detail: message, action: .none)]
                case .idle, .loading:
                    return [CarMenuRow(title: "Loading…", action: .none)]
                }
            }
        case .play(let queue, let index):
            PlaybackCenter.shared.play(queue, startAt: index)
            // Go back to the video so the driver (when parked) sees what started.
            interfaceController?.popToRootTemplate(animated: true, completion: nil)
        case .none:
            break
        }
    }
}
