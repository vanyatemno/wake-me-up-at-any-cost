import AppIntents
import Foundation

/// Runs when the user taps "I'm up" on a ringing alarm.
/// It opens the app on the wake-up check and stops the ringing: AlarmKit leaves an alarm with a
/// button of its own ringing until the app stops it. Until the check is solved, the rest of the
/// morning's alarms stay scheduled.
nonisolated struct ImUpIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "I'm up"
    static let supportedModes: IntentModes = .foreground

    func perform() async throws -> some IntentResult {
        await WakeModel.shared.imUpTapped()
        return .result()
    }
}
