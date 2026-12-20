import AppIntents
import Foundation

/// The two moves the lock-screen banner and the below-minimum notification offer.
nonisolated enum BannerMove: String, AppEnum {
    /// First alarm at now + the minimum sleep ("Sleep 6 h").
    case minimumSleep
    /// The whole window 30 minutes later ("+30 min").
    case plus30

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Alarm move"
    static let caseDisplayRepresentations: [BannerMove: DisplayRepresentation] = [
        .minimumSleep: "Sleep the minimum",
        .plus30: "30 minutes later",
    ]
}

/// A button on the lock-screen banner. It moves the upcoming morning's alarms, just for that
/// morning, without opening the app.
///
/// The widget extension compiles this type so it can build the buttons, but iOS runs a
/// `LiveActivityIntent` in the app's process, which owns the alarms. So the real work only
/// exists in the app build.
///
/// Not marked `nonisolated` like `ImUpIntent`: with `@Parameter` properties that trips a
/// compiler warning. It's nonisolated anyway, because `AppIntent` is `Sendable` and such
/// conformances never pick up the MainActor default.
struct MoveAlarmIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Move the next alarm"
    static let description = IntentDescription("Moves the next morning's alarms later, just for that morning.")
    static let supportedModes: IntentModes = .background
    /// Only makes sense from the banner, which knows the morning.
    static let isDiscoverable = false

    @Parameter(title: "Move")
    var move: BannerMove

    @Parameter(title: "Morning")
    var morningID: String

    init() {}

    init(move: BannerMove, morningID: String) {
        self.move = move
        self.morningID = morningID
    }

    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        // A button from an older banner (another morning) changes nothing.
        await WakeModel.shared.handleBannerMove(move, morningID: morningID)
        #endif
        return .result()
    }
}
