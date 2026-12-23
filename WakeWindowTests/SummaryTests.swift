import Foundation
import Testing
@testable import WakeWindow

/// What the cards show at a given time, for an app that's left open.
@MainActor
struct SummaryTests {
    private static func model() throws -> WakeModel {
        let storage = try StorageTests.temporary()
        storage.save(Fixture.plan(), key: "plan")
        // Without a time zone, or the model would move them to the same times in this Mac's zone.
        let mornings = [23, 24].map { day in
            var morning = Fixture.morning(day)
            morning.utcOffset = nil
            return morning
        }
        storage.save(Dictionary(uniqueKeysWithValues: mornings.map { ($0.id, $0) }), key: "mornings")
        return WakeModel(storage: storage)
    }

    @Test func theCardsMoveOnToTheNextMorning() throws {
        let model = try Self.model()
        func next(_ now: Date) -> Int? { model.nextMorning(at: now).map { Fixture.calendar.component(.day, from: $0.start) } }
        #expect(next(Fixture.time(22, 23, 59)) == 23)
        #expect(next(Fixture.time(23, 0, 1)) == 23)
        #expect(next(Fixture.time(23, 7, 29)) == 23, "still ringing")
        #expect(next(Fixture.time(23, 7, 30)) == 24)
        #expect(next(Fixture.time(24, 7, 30)) == nil)
    }

    @Test func theNextNightBeginsWithTheFirstAlarm() throws {
        let model = try Self.model()
        #expect(model.tonight(at: Fixture.time(23, 6, 59))?.wake == Fixture.time(23, 7, 0))
        #expect(model.tonight(at: Fixture.time(23, 7, 0))?.wake == Fixture.time(24, 7, 0))
        #expect(model.tonight(at: Fixture.time(24, 7, 0)) == nil)
    }

    /// Friday evening with the next alarm on Monday: 49 hours to bedtime is Sunday's business.
    @Test func aBedtimeMoreThanADayOffIsDaysAway() {
        let monday = SleepNight(morningID: "2026-12-28", wake: Fixture.time(28, 7, 0), goal: SleepGoal())
        #expect(monday.isDaysAway(at: Fixture.time(25, 22, 0)))
        #expect(monday.isDaysAway(at: Fixture.time(26, 22, 59)))
        #expect(!monday.isDaysAway(at: Fixture.time(26, 23, 0)))
        #expect(!monday.isDaysAway(at: Fixture.time(27, 23, 30)))
    }
}
