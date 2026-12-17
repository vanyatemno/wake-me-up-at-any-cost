import AppIntents
import Foundation

/// Runs when the user taps "I'm up" on a ringing alarm.
/// It opens the app, which then shows the wake-up check. Until that check is solved,
/// the rest of the morning's alarms stay scheduled.
nonisolated struct ImUpIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "I'm up"
    static let supportedModes: IntentModes = .foreground

    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: SharedKeys.imUpTappedAt)
        return .result()
    }
}
