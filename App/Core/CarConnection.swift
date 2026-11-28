//
//  CarConnection.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  A tiny shared flag that says whether a CarPlay display is attached right now.
//  The CarPlay scene delegate flips it on connect/disconnect, and the phone UI
//  observes it to show a "Connected / Not connected" status row.
//

// Combine provides `ObservableObject` and `@Published`, which let SwiftUI views
// re-render automatically when the value below changes.
import Combine

/// Whether a CarPlay screen is currently connected to this app.
///
/// - Why it exists: the CarPlay scene and the iPhone UI live in different scenes,
///   so they need a single shared source of truth for "is the car attached?".
/// - Threading: written by `CarPlaySceneDelegate` on the main thread and read by
///   SwiftUI on the main thread, so no extra locking is needed.
final class CarConnection: ObservableObject {
    /// The one app-wide instance (singleton) so every scene reads the same flag.
    static let shared = CarConnection()
    /// `true` while a CarPlay display is connected. Starts `false` because the app
    /// usually launches on the phone before any car is plugged in. Publishing a
    /// change notifies all observing SwiftUI views.
    @Published var isConnected = false
}
