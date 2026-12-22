import Foundation
import Testing
@testable import WakeWindow

@MainActor
struct FirstLaunchTests {
    @Test func aNewInstallStartsSwitchedOff() throws {
        let storage = try StorageTests.temporary()
        #expect(!WakeModel(storage: storage).plan.isEnabled)
        // Still off the second time, when other data has been saved.
        storage.save([String: Morning](), key: "mornings")
        #expect(!WakeModel(storage: storage).plan.isEnabled)
    }

    @Test func aPlanNeverEditedInAnOlderVersionStaysOn() throws {
        // Older versions saved the mornings, but the plan only once it was edited.
        let storage = try StorageTests.temporary(old: ["mornings": JSONEncoder().encode([String: Morning]())])
        #expect(WakeModel(storage: storage).plan == WakePlan())
        #expect(WakeModel(storage: storage).plan.isEnabled)
    }

    @Test func aSavedPlanIsUsedAsItIs() throws {
        let storage = try StorageTests.temporary()
        storage.save(Fixture.plan(hour: 5), key: "plan")
        #expect(WakeModel(storage: storage).plan == Fixture.plan(hour: 5))
    }
}
