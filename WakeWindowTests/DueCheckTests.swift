import Foundation
import Testing
@testable import WakeWindow

struct DueCheckTests {
    private typealias F = Fixture
    private let morning = F.morning(22)

    private func due(_ mornings: Morning..., checkIns: [String: CheckIn] = [:], at now: Date) -> Morning? {
        DueCheck.morning(in: Dictionary(uniqueKeysWithValues: mornings.map { ($0.id, $0) }), checkIns: checkIns, now: now)
    }

    @Test func itOpensHalfAnHourBeforeTheFirstAlarm() {
        #expect(due(morning, at: F.time(22, 6, 29)) == nil)
        #expect(due(morning, at: F.time(22, 6, 30))?.id == morning.id)
    }

    @Test func itClosesAnHourAfterTheDeadline() {
        #expect(due(morning, at: F.time(22, 8, 30))?.id == morning.id)
        #expect(due(morning, at: F.time(22, 8, 31)) == nil)
    }

    @Test func aTestRunOpensAtItsFirstAlarm() {
        let test = F.testRun(at: F.time(22, 20, 0))
        #expect(due(test, at: F.time(22, 20, 0, 59)) == nil)
        #expect(due(test, at: F.time(22, 20, 1))?.id == test.id)
    }

    @Test func aSolvedMorningIsNotDue() {
        let solved = F.solved(F.checkIn(morning, at: F.time(22, 7, 5)))
        #expect(due(morning, checkIns: solved, at: F.time(22, 7, 10)) == nil)
    }

    @Test func aMorningWithoutAlarmsIsNotDue() {
        // First launch at 07:50: the 07:00 window ended at 07:30, and nothing ever rang.
        var never = morning
        never.armedAt = nil
        #expect(due(never, at: F.time(22, 7, 50)) == nil)
    }

    @Test func anAlarmSetForSoonOpensWhenItRings() {
        let soon = F.morning(22, armedAt: F.time(22, 6, 50))
        #expect(due(soon, at: F.time(22, 6, 51)) == nil)
        #expect(due(soon, at: F.time(22, 7, 0))?.id == soon.id)
    }

    @Test func alarmsSwitchedOnMidWindowOpenAtTheirFirstRing() {
        let late = F.morning(22, armedAt: F.time(22, 7, 12))
        #expect(due(late, at: F.time(22, 7, 13)) == nil)
        #expect(due(late, at: F.time(22, 7, 15))?.id == late.id)
        // Switched on after the last alarm: nothing to solve.
        #expect(due(F.morning(22, armedAt: F.time(22, 7, 40)), at: F.time(22, 7, 41)) == nil)
    }
}
