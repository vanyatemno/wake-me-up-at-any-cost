import Foundation
import Testing
@testable import WakeWindow

struct TestRunStatusTests {
    private static let started = Date(timeIntervalSinceReferenceDate: 800_000_000)
    /// Alarms at +60, +120 and +180 s.
    private static let test = Morning.testRun(startingIn: 60, now: started)

    @Test func beforeTheFirstAlarmItIsWaiting() {
        let status = TestRunStatus(Self.test, hasAlarms: true, isCheckedIn: false,
                                   now: Self.started.addingTimeInterval(10))
        #expect(status == .waiting(firstAlarm: Self.started.addingTimeInterval(60)))
    }

    @Test func fromTheFirstAlarmToTheLastItIsRinging() {
        for offset in [60.0, 90, 179] {
            let status = TestRunStatus(Self.test, hasAlarms: true, isCheckedIn: false,
                                       now: Self.started.addingTimeInterval(offset))
            #expect(status == .ringing(lastAlarm: Self.started.addingTimeInterval(180)), "at +\(offset) s")
        }
    }

    @Test func afterTheLastAlarmThereIsNothingToShow() {
        #expect(TestRunStatus(Self.test, hasAlarms: true, isCheckedIn: false,
                              now: Self.started.addingTimeInterval(180)) == nil)
    }

    @Test func aSolvedTestShowsNothing() {
        #expect(TestRunStatus(Self.test, hasAlarms: true, isCheckedIn: true,
                              now: Self.started.addingTimeInterval(10)) == nil)
    }

    @Test func aTestWithoutAlarmsShowsNothing() {
        // Scheduling failed or permission was refused: the card must not claim alarms are coming.
        #expect(TestRunStatus(Self.test, hasAlarms: false, isCheckedIn: false,
                              now: Self.started.addingTimeInterval(10)) == nil)
    }

    @Test func aRealMorningIsNotATestRun() {
        let real = Morning(id: "2026-12-22", start: Self.started.addingTimeInterval(60),
                           deadline: Self.started.addingTimeInterval(1_800),
                           fireDates: [Self.started.addingTimeInterval(60)], isTest: false)
        #expect(TestRunStatus(real, hasAlarms: true, isCheckedIn: false, now: Self.started) == nil)
    }
}
