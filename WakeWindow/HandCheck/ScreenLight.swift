import UIKit

/// Full screen brightness while the fingers check's camera runs: the screen lights the hand in a
/// dark bedroom. The screen also stays on, since holding a pose isn't a touch.
///
/// Shared by every check: when one replaces another, the new one can turn the light up before the
/// old one turns it off. The brightness to go back to is therefore saved once, and set again when
/// nobody needs the light any more.
@MainActor
final class ScreenLight {
    static let shared = ScreenLight(
        brightness: { screen?.brightness },
        setBrightness: { screen?.brightness = $0 },
        keepAwake: { UIApplication.shared.isIdleTimerDisabled = $0 })

    private let brightness: () -> CGFloat?
    private let setBrightness: (CGFloat) -> Void
    private let keepAwake: (Bool) -> Void
    private var users: Set<UUID> = []
    private var savedBrightness: CGFloat?

    init(brightness: @escaping () -> CGFloat?, setBrightness: @escaping (CGFloat) -> Void,
         keepAwake: @escaping (Bool) -> Void) {
        self.brightness = brightness
        self.setBrightness = setBrightness
        self.keepAwake = keepAwake
    }

    func turnUp(for user: UUID) {
        users.insert(user)
        keepAwake(true)
        if savedBrightness == nil { savedBrightness = brightness() }
        setBrightness(1)
    }

    func turnOff(for user: UUID) {
        users.remove(user)
        guard users.isEmpty else { return }
        keepAwake(false)
        if let savedBrightness { setBrightness(savedBrightness) }
        savedBrightness = nil
    }

    private static var screen: UIScreen? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.screen
    }
}
