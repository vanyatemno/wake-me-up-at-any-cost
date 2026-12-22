import Foundation
import Testing
@testable import WakeWindow

struct MorningShiftTests {
    private typealias F = Fixture

    @Test func anotherWakeUpTimeDropsTheMoves() {
        let moved = ["2026-12-23": 60]
        #expect(MorningShift.kept(moved, from: F.plan(), to: F.plan(hour: 6)).isEmpty)
        #expect(MorningShift.kept(moved, from: F.plan(), to: F.plan(minute: 15)).isEmpty)
    }

    @Test func otherChangesKeepTheMoves() {
        let moved = ["2026-12-23": 60]
        var fewerDays = F.plan()
        fewerDays.weekdays = [2, 3, 4]
        for plan in [F.plan(window: 45), F.plan(interval: 10), fewerDays] {
            #expect(MorningShift.kept(moved, from: F.plan(), to: plan) == moved)
        }
    }

    @Test @MainActor func pickingATimeRingsAtThatTime() throws {
        let storage = try StorageTests.temporary()
        storage.save(F.plan(), key: "plan")
        storage.save(["2026-12-23": 180], key: "shifts")
        let model = WakeModel(storage: storage)
        model.plan.wakeHour = 8
        #expect(model.shifts.isEmpty)
        #expect(storage.load([String: Int].self, key: "shifts") == [:])
        let mornings = model.plan.mornings(endingAfter: F.time(22, 20, 0), limit: 1, shifts: model.shifts,
                                           calendar: F.calendar)
        #expect(mornings.first?.start == F.time(23, 8, 0))
    }

    /// Every stop of the wheel changes the plan.
    @Test @MainActor func turningTheWheelBackKeepsTheMoves() async throws {
        let storage = try StorageTests.temporary(), moved = ["2026-12-23": 60]
        storage.save(F.plan(), key: "plan")
        storage.save(moved, key: "shifts")
        let model = WakeModel(storage: storage)
        for hour in [8, 9, 8] {
            model.plan.wakeHour = hour
            #expect(model.shifts.isEmpty)
        }
        model.plan.wakeHour = 7
        #expect(model.shifts == moved)
        #expect(storage.load([String: Int].self, key: "shifts") == moved)

        // Another visit: the move was dropped long ago.
        model.plan.wakeHour = 8
        await model.appEnteredBackground()
        model.plan.wakeHour = 7
        #expect(model.shifts.isEmpty)
    }
}
