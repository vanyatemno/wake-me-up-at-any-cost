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

    // MARK: - The check on screen

    private func next(open: Morning?, replacingSolved: Bool = false, _ mornings: Morning...,
                      checkIns: [String: CheckIn] = [:], at now: Date) -> Morning? {
        DueCheck.next(open: open, replacingSolved: replacingSolved,
                      in: Dictionary(uniqueKeysWithValues: mornings.map { ($0.id, $0) }), checkIns: checkIns, now: now)
    }

    @Test func aDueCheckOpensAndStays() {
        #expect(next(open: nil, morning, at: F.time(22, 7, 5)) == morning)
        #expect(next(open: morning, morning, at: F.time(22, 8, 30)) == morning)
        #expect(next(open: nil, morning, at: F.time(22, 5, 0)) == nil)
    }

    /// Left open overnight: yesterday's check closes, or today's takes its place.
    @Test func anUnsolvedCheckClosesWhenItsMorningIsOver() {
        let today = F.morning(23)
        #expect(next(open: morning, morning, at: F.time(22, 8, 31)) == nil)
        #expect(next(open: morning, today, at: F.time(22, 21, 0)) == nil)
        #expect(next(open: morning, today, at: F.time(23, 7, 0)) == today)
    }

    @Test func aSolvedCheckStaysUntilTheNextOneIsNeeded() {
        let today = F.morning(23)
        let solved = F.solved(F.checkIn(morning, at: F.time(22, 7, 5)))
        #expect(next(open: morning, today, checkIns: solved, at: F.time(23, 7, 0)) == morning)
        #expect(next(open: morning, replacingSolved: true, today, checkIns: solved, at: F.time(23, 7, 0)) == today)
        #expect(next(open: morning, replacingSolved: true, today, checkIns: solved, at: F.time(22, 21, 0)) == morning)
    }

    /// Two windows on one day have the same id, so only the times tell the new check apart.
    @Test func aSecondWindowOnTheSameDayReplacesTheSolvedOne() {
        let later = F.morning(22, plan: F.plan(hour: 9), armedAt: F.time(22, 7, 40))
        let solved = F.solved(F.checkIn(morning, at: F.time(22, 7, 5)))
        #expect(next(open: morning, replacingSolved: true, later, checkIns: solved, at: F.time(22, 9, 0)) == later)
    }

    /// "+30 min" on the banner while the check is open early, at 06:50.
    @Test func anOpenCheckFollowsAMove() {
        let quarterLater = F.morning(22, shifts: ["2026-12-22": 15])
        #expect(next(open: morning, quarterLater, at: F.time(22, 6, 50)) == quarterLater)
        let hourLater = F.morning(22, shifts: ["2026-12-22": 60])
        #expect(next(open: morning, hourLater, at: F.time(22, 6, 50)) == nil)
        #expect(next(open: nil, hourLater, at: F.time(22, 7, 30)) == hourLater)
    }

    /// The first window waits for its check, and a later one is set.
    @Test func anOpenCheckIsNotMistakenForALaterWindow() {
        let later = F.morning(22, plan: F.plan(hour: 9), armedAt: F.time(22, 7, 40))
        #expect(DueCheck.next(open: morning, replacingSolved: false,
                              in: [later.id: later, later.id + "|underway": morning], checkIns: [:],
                              now: F.time(22, 7, 45)) == morning)
    }

    @Test func onlyAMovedCheckKeepsItsProgress() {
        func continues(as next: Morning, checkIns: [String: CheckIn] = [:], at now: Date) -> Bool {
            DueCheck.continues(morning, as: next, checkIns: checkIns, now: now)
        }
        #expect(continues(as: F.morning(22, shifts: ["2026-12-22": 15]), at: F.time(22, 6, 50)))
        // 08:45 rings with the 07:00 check still open. That one could be solved until 08:30.
        let second = F.morning(22, plan: F.plan(hour: 8, minute: 45), armedAt: F.time(22, 7, 40))
        #expect(!continues(as: second, at: F.time(22, 8, 45)))
        #expect(!continues(as: second, checkIns: F.solved(F.checkIn(morning, at: F.time(22, 7, 45))), at: F.time(22, 8, 20)))
        #expect(!continues(as: F.morning(23), at: F.time(22, 8, 0)))
    }

    // MARK: - What a solved check answers for

    /// 07:00 was ignored, and 08:00 was picked at 07:40.
    @Test func aSolvedCheckAnswersForEarlierWindowsThatDay() {
        let second = F.morning(22, plan: F.plan(hour: 8), armedAt: F.time(22, 7, 40))
        let mornings = [second.id: second, "first": morning, "tomorrow": F.morning(23),
                        "test": F.testRun(at: F.time(22, 7, 0))]
        func answered(by solved: Morning, checkIns: [String: CheckIn] = [:], at now: Date) -> [Morning] {
            DueCheck.answered(by: solved, in: mornings, checkIns: checkIns, now: now)
        }
        #expect(answered(by: second, at: F.time(22, 8, 2)) == [second, morning])
        // The later window still has to ring.
        #expect(answered(by: morning, at: F.time(22, 8, 2)) == [morning])
        // At 08:31 the first is missed, and it can't be solved twice.
        #expect(answered(by: second, at: F.time(22, 8, 31)) == [second])
        let solved = F.solved(F.checkIn(morning, at: F.time(22, 7, 45)))
        #expect(answered(by: second, checkIns: solved, at: F.time(22, 8, 2)) == [second])
        // A test run says nothing about the morning.
        let test = F.testRun(at: F.time(22, 8, 0))
        #expect(answered(by: test, at: F.time(22, 8, 2)) == [test])
    }

    // MARK: - Several due at once

    /// A window of 07:00 to 07:30 whose check was put off, and one from 08:00 set after it.
    @Test func theMorningThatRangLastGoesFirst() {
        let later = F.morning(22, plan: F.plan(hour: 8), armedAt: F.time(22, 7, 40))
        let both = [later.id: later, later.id + "|underway": morning]
        #expect(DueCheck.morning(in: both, checkIns: [:], now: F.time(22, 7, 50)) == morning)
        #expect(DueCheck.morning(in: both, checkIns: [:], now: F.time(22, 8, 0)) == later)
    }

    @Test func aPostponedCheckDoesNotHideAnother() {
        let test = F.testRun(at: F.time(22, 7, 10))
        let mornings = F.byID(morning, test)
        func next(postponed: String?, at now: Date) -> Morning? {
            DueCheck.next(open: nil, postponedID: postponed, replacingSolved: false, in: mornings, checkIns: [:], now: now)
        }
        #expect(next(postponed: nil, at: F.time(22, 7, 11)) == morning)
        #expect(next(postponed: morning.id, at: F.time(22, 7, 11)) == test)
        #expect(next(postponed: test.id, at: F.time(22, 7, 11)) == morning)
        #expect(next(postponed: morning.id, at: F.time(22, 7, 9)) == nil)
    }

    @Test func aRealMorningGoesBeforeATestRun() {
        let test = F.testRun(at: F.time(22, 6, 25))
        #expect(next(open: test, morning, test, at: F.time(22, 6, 28)) == test)
        #expect(next(open: test, morning, test, at: F.time(22, 6, 30)) == morning)
        #expect(next(open: morning, morning, test, at: F.time(22, 6, 30)) == morning)
    }

    /// Left open on the desk until its hour was over, then recorded as missed.
    @Test func aMissedCheckCloses() {
        let missed = CheckIn.missed(morning)
        #expect(next(open: morning, checkIns: [missed.id: missed], at: F.time(22, 8, 31)) == nil)
    }
}
