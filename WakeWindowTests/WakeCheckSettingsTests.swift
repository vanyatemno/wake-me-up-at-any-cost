import Foundation
import Testing
@testable import WakeWindow

struct WakeCheckSettingsTests {
    @Test func missingValuesFallBackToTheDefaults() throws {
        let settings = try Self.decode("{}")
        #expect(settings == WakeCheckSettings())
        #expect(settings.method == .keypad)
        #expect(settings.allowsKeypadFallback)
    }

    @Test func anUnknownMethodFallsBackToTheKeypad() throws {
        let settings = try Self.decode(#"{"method": "telepathy", "allowsKeypadFallback": false}"#)
        #expect(settings.method == .keypad)
        #expect(!settings.allowsKeypadFallback)
    }

    @Test func aWrongTypeFallsBackToTheDefault() throws {
        let settings = try Self.decode(#"{"method": "fingers", "allowsKeypadFallback": "yes"}"#)
        #expect(settings.method == .fingers)
        #expect(settings.allowsKeypadFallback)
    }

    @Test func valuesSurviveASaveAndLoad() throws {
        let saved = WakeCheckSettings(method: .fingers, allowsKeypadFallback: false)
        let data = try JSONEncoder().encode(saved)
        #expect(try JSONDecoder().decode(WakeCheckSettings.self, from: data) == saved)
    }

    private static func decode(_ json: String) throws -> WakeCheckSettings {
        try JSONDecoder().decode(WakeCheckSettings.self, from: Data(json.utf8))
    }
}
