import UIKit

/// The time iOS gives the app to finish something after it left the screen. Every use asks for its
/// own: leaving twice in a row must not end the time the first one still needs.
@MainActor
final class ExtraTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(for name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) {
            // Called on the main thread when the time is up. iOS stops an app that doesn't end it.
            MainActor.assumeIsolated { self.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
