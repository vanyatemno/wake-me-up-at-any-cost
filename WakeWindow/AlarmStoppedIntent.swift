import AppIntents
import Foundation

/// Runs when the user stops a ringing alarm, without opening the app. The night is over then, so
/// its banner goes and the next night's can be asked for: iOS lets the app start a Live Activity
/// here, which it otherwise can't in the background. Best effort: iOS only promises to run it on
/// an unlocked phone.
nonisolated struct AlarmStoppedIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Alarm stopped"
    static let supportedModes: IntentModes = .background
    /// Only makes sense from the alarm.
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await WakeModel.shared.alarmStopped()
        return .result()
    }
}
