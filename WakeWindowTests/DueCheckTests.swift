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
        let test = Morning.testRun(startingIn: 60, now: F.time(22, 20, 0))
        #expect(due(test, at: F.time(22, 20, 0, 59)) == nil)
        #expect(due(test, at: F.time(22, 20, 1))?.id == test.id)
    }

    @Test func aSolvedMorningIsNotDue() {
        let solved = [morning.id: F.checkIn(morning, at: F.time(22, 7, 5))]
        #expect(due(morning, checkIns: solved, at: F.time(22, 7, 10)) == nil)
    }
}
