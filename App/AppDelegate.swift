import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-resetState") {
            CredentialStore.delete()
            FrameChannel.shared.reset()
        }
        if arguments.contains("-mockXtream") {
            XtreamClient.defaultSession = MockXtreamURLProtocol.makeSession()
        }
        #endif
        return true
    }
}
