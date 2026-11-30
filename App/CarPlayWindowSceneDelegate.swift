//
//  CarPlayWindowSceneDelegate.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 30 November 2026
//
//  Purpose:
//  The car screen in video mode (CARPLAY_MODE = video): a plain UIKit window under CarPlay's
//  window scene role "UIWindowSceneSessionRoleCarPlay". UIKit exports that role but doesn't name
//  it in Swift, so it appears only as text in Info.plist. iOS creates this scene only for apps
//  signed with both CarPlay Video and CarPlay Audio entitlements. Unlike a navigation app's
//  window, this one receives touches, which is what makes "Touch in the car" possible.
//  It hosts the same MirrorViewController as navigation mode, so the mirror, IPTV playback and
//  the driving lock behave the same. The TV menu and map buttons need CarPlay templates and
//  exist only in navigation mode.
//
//  Approach from DashMirror (https://github.com/developer2013/dashmirror), MIT; the window role
//  was found by rPlayAI/cafari-lite. See THIRD_PARTY_NOTICES.md.
//

import UIKit

/// Delegate for the video-mode CarPlay window.
final class CarPlayWindowSceneDelegate: UIResponder, UIWindowSceneDelegate {
    /// The car window, kept alive while connected.
    var window: UIWindow?

    /// The car connected: show the car screen.
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else {
            MirrorLog.write("CarPlay window: unexpected scene type \(type(of: scene))")
            return
        }
        let screen = windowScene.screen
        MirrorLog.write("CarPlay window connected: \(Int(screen.bounds.width))x\(Int(screen.bounds.height)) pt @\(screen.scale)x")
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = MirrorViewController()
        window.makeKeyAndVisible()
        self.window = window
        CarConnection.shared.isConnected = true
    }

    /// The car disconnected.
    func sceneDidDisconnect(_ scene: UIScene) {
        CarConnection.shared.isConnected = false
        window = nil
    }
}
