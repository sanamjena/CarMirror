import Combine

/// Whether a CarPlay screen is currently connected to this app.
final class CarConnection: ObservableObject {
    static let shared = CarConnection()
    @Published var isConnected = false
}
