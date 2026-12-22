import Foundation
import Testing
@testable import WakeWindow

struct WakePlanTests {
    private typealias F = Fixture

    private func ids(_ plan: WakePlan, after date: Date, shifts: [String: Int] = [:]) -> [String] {
        plan.mornings(endingAfter: date, limit: 2, shifts: shifts, calendar: F.calendar).map(\.id)
    }

    @Test func aWindowPastMidnightStaysUntilItEnds() {
        let late = F.plan(hour: 23, minute: 30, window: 180, interval: 15)   // 23:30 to 02:30
        #expect(ids(late, after: F.time(23, 0, 1)) == ["2026-12-22", "2026-12-23"])
        #expect(ids(late, after: F.time(23, 2, 29)) == ["2026-12-22", "2026-12-23"])
        #expect(ids(late, after: F.time(23, 2, 31)) == ["2026-12-23", "2026-12-24"])
    }

    @Test func aMorningMovedPastMidnightStaysUntilItEnds() {
        let plan = F.plan(hour: 22, minute: 30)   // moved to 01:30 to 02:00
        let mornings = plan.mornings(endingAfter: F.time(23, 0, 1), limit: 1, shifts: ["2026-12-22": 180],
                                     calendar: F.calendar)
        #expect(mornings.first?.id == "2026-12-22")
        #expect(mornings.first?.start == F.time(23, 1, 30))
    }

    @Test func anOrdinaryMorningIsNotOfferedAgainTheNextDay() {
        #expect(ids(F.plan(), after: F.time(23, 0, 1)) == ["2026-12-23", "2026-12-24"])
    }

    // MARK: Times that can't be set

    @Test func tooManyAlarmsKeepTheLastTimesThatWorked() {
        var plan = F.plan(window: 90)   // every 5 minutes: 19 alarms
        plan.weekdays = [3]
        let ringing = plan.ringing(fallback: F.plan())
        #expect(!plan.hasValidTimes)
        #expect(ringing.alarmOffsets == F.plan().alarmOffsets)
        #expect(ringing.weekdays == [3], "the days still apply")
        #expect(plan.notice(ringing: ringing)?.contains("your last alarms stay set") == true)
    }

    @Test func switchingOffStillAppliesToThem() {
        var plan = F.plan(window: 1_400)
        plan.isEnabled = false
        let ringing = plan.ringing(fallback: F.plan())
        #expect(!ringing.isEnabled)
        #expect(plan.notice(ringing: ringing) == plan.problem)
    }

    @Test func noDaysMeansNothingRings() {
        var plan = F.plan()
        plan.weekdays = []
        let ringing = plan.ringing(fallback: F.plan())
        #expect(ringing.problem != nil)
        #expect(plan.notice(ringing: ringing) == "Pick at least one day. Nothing will ring until then.")
    }

    @Test func aPlanThatWorksIsUsedAsItIs() {
        #expect(F.plan(hour: 6).ringing(fallback: F.plan()) == F.plan(hour: 6))
        #expect(F.plan().notice(ringing: F.plan()) == nil)
    }

    @Test @MainActor func theLastTimesSurviveARelaunch() throws {
        let storage = try StorageTests.temporary()
        storage.save(F.plan(), key: "plan")
        WakeModel(storage: storage).plan.windowMinutes = 90
        let relaunched = WakeModel(storage: storage)
        #expect(relaunched.plan.windowMinutes == 90)
        #expect(relaunched.ringingPlan == F.plan())
    }
}
