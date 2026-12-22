import Foundation
import Testing
@testable import WakeWindow

@MainActor
struct ScreenLightTests {
    /// A screen at 30 % brightness.
    private final class Screen {
        var brightness: CGFloat = 0.3
        var staysOn = false
        lazy var light = ScreenLight(brightness: { self.brightness }, setBrightness: { self.brightness = $0 },
                                     keepAwake: { self.staysOn = $0 })
    }

    @Test func itGoesBackToTheUsersBrightness() {
        let screen = Screen(), check = UUID()
        screen.light.turnUp(for: check)
        screen.light.turnUp(for: check)
        #expect(screen.brightness == 1 && screen.staysOn)
        screen.light.turnOff(for: check)
        #expect(screen.brightness == 0.3 && !screen.staysOn)
    }

    /// The new check appears before the old one is gone.
    @Test func aCheckThatReplacesAnotherKeepsTheLight() {
        let screen = Screen(), old = UUID(), new = UUID()
        screen.light.turnUp(for: old)
        screen.light.turnUp(for: new)
        screen.light.turnOff(for: old)
        #expect(screen.brightness == 1 && screen.staysOn)
        screen.light.turnOff(for: new)
        #expect(screen.brightness == 0.3 && !screen.staysOn)
    }
}
