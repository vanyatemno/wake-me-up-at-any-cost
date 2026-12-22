import Foundation
import Testing
@testable import WakeWindow

struct AlarmSyncTests {
    private typealias F = Fixture

    // MARK: Which mornings matter

    @Test func theNextMorningsComeFromThePlan() {
        let mornings = AlarmSync.mornings(plan: F.plan(), shifts: [:], stored: [:], limit: 4,
                                          now: F.time(22, 20, 0), calendar: F.calendar)
        #expect(mornings.keys.sorted() == ["2026-12-23", "2026-12-24", "2026-12-25", "2026-12-26"])
    }

    @Test func aMorningStaysForAnHourAfterItsDeadline() {
        func ids(at now: Date) -> [String] {
            AlarmSync.mornings(plan: F.plan(), shifts: [:], stored: [:], limit: 1, now: now,
                               calendar: F.calendar).keys.sorted()
        }
        #expect(ids(at: F.time(22, 8, 29)) == ["2026-12-22"])
        #expect(ids(at: F.time(22, 8, 31)) == ["2026-12-23"])
    }

    @Test func aTestRunStaysNextToThePlan() {
        let test = Morning.testRun(now: F.time(22, 20, 0))
        let mornings = AlarmSync.mornings(plan: F.plan(), shifts: [:], stored: F.byID(test), limit: 1,
                                          now: F.time(22, 20, 1), calendar: F.calendar)
        #expect(mornings.count == 2)
        #expect(mornings[test.id] == test)
    }

    // MARK: Which alarms change

    @Test func missingAlarmsAreAddedSoonestFirst() {
        let morning = F.morning(23)
        let changes = AlarmSync.changes(mornings: F.byID(morning), checkIns: [:], scheduled: [], live: [],
                                        now: F.time(22, 20, 0))
        #expect(changes.add == morning.alarms)
        #expect(changes.kept.isEmpty && changes.cancel.isEmpty)
    }

    @Test func alarmsThatStillFitAreLeftAlone() {
        let morning = F.morning(23)
        let alarms = F.scheduled(morning)
        let changes = AlarmSync.changes(mornings: F.byID(morning), checkIns: [:], scheduled: alarms,
                                        live: F.live(alarms), now: F.time(22, 20, 0))
        #expect(changes == AlarmSync.Changes(kept: alarms, cancel: [], add: []))
    }

    @Test func alarmsThatNoLongerFitAreReplaced() {
        let old = F.scheduled(F.morning(23))
        let new = F.morning(23, plan: F.plan(hour: 6))
        let changes = AlarmSync.changes(mornings: F.byID(new), checkIns: [:], scheduled: old,
                                        live: F.live(old), now: F.time(22, 20, 0))
        #expect(Set(changes.cancel) == Set(old.map(\.alarmID)))
        #expect(changes.add == new.alarms)
    }

    @Test func theRingingAlarmIsNeverCancelled() {
        let alarms = F.scheduled(F.morning(22))
        // The plan is gone, but 07:00 is ringing.
        let changes = AlarmSync.changes(mornings: [:], checkIns: [:], scheduled: alarms,
                                        live: F.live(alarms, alerting: alarms[0]), now: F.time(22, 7, 0, 20))
        #expect(changes.kept == [alarms[0]])
        #expect(!changes.cancel.contains(alarms[0].alarmID))
        #expect(changes.cancel.count == 6)
    }

    @Test func unknownAlarmsAreCancelled() {
        let leftover = AlarmSync.LiveAlarm(id: UUID(), isAlerting: false)
        let changes = AlarmSync.changes(mornings: [:], checkIns: [:], scheduled: [], live: [leftover],
                                        now: F.time(22, 20, 0))
        #expect(changes.cancel == [leftover.id])
    }

    @Test func aSolvedMorningNeedsNoAlarms() {
        let morning = F.morning(22)
        let alarms = F.scheduled(morning)
        let changes = AlarmSync.changes(mornings: F.byID(morning),
                                        checkIns: F.solved(F.checkIn(morning, at: F.time(22, 7, 2))),
                                        scheduled: alarms, live: F.live(alarms), now: F.time(22, 7, 2))
        #expect(changes.add.isEmpty && changes.kept.isEmpty)
        #expect(changes.cancel.count == alarms.count)
    }

    @Test func anAlarmAboutToRingIsNotCancelled() {
        let morning = F.morning(22)
        let deadline = F.scheduled(morning).suffix(1).map { $0 }
        for now in [F.time(22, 7, 29, 56), F.time(22, 7, 30, 1)] {   // due in 4 s, and just due
            let changes = AlarmSync.changes(mornings: F.byID(morning), checkIns: [:], scheduled: deadline,
                                            live: F.live(deadline), now: now)
            #expect(changes == AlarmSync.Changes(kept: deadline, cancel: [], add: []))
        }
    }

    @Test func anAlarmDueInSecondsIsNotAdded() {
        let morning = F.morning(22)
        let changes = AlarmSync.changes(mornings: F.byID(morning), checkIns: [:], scheduled: [], live: [],
                                        now: F.time(22, 7, 24, 56))
        #expect(changes.add.map(\.fireDate) == [F.time(22, 7, 30)])
    }

    @Test func aNewAlarmLaterOnACheckedInDayRings() {
        let early = F.solved(F.checkIn(F.morning(22), at: F.time(22, 6, 40)))
        let later = F.morning(22, plan: F.plan(hour: 9))
        let changes = AlarmSync.changes(mornings: F.byID(later), checkIns: early, scheduled: [], live: [],
                                        now: F.time(22, 6, 41))
        #expect(changes.add == later.alarms)
    }

    // MARK: Armed mornings

    @Test func aMorningIsArmedOnceItHasAlarms() {
        let now = F.time(22, 20, 0)
        var tomorrow = F.morning(23), later = F.morning(24)
        tomorrow.armedAt = nil
        later.armedAt = nil
        let armed = AlarmSync.armed(F.byID(tomorrow, later), scheduled: F.scheduled(tomorrow), now: now)
        #expect(armed[tomorrow.id]?.armedAt == now)
        #expect(armed[later.id]?.armedAt == nil, "its alarms weren't set")
        // A later sync doesn't move it.
        let again = AlarmSync.armed(armed, scheduled: F.scheduled(tomorrow), now: F.time(22, 21, 0))
        #expect(again[tomorrow.id]?.armedAt == now)
    }

    @Test func newTimesDisarmAMorning() {
        func armedAt(_ plan: WakePlan) -> Date? {
            AlarmSync.mornings(plan: plan, shifts: [:], stored: F.byID(F.morning(23)), limit: 1,
                               now: F.time(22, 21, 0), calendar: F.calendar)["2026-12-23"]?.armedAt
        }
        #expect(armedAt(F.plan()) == F.time(22, 20, 0))
        #expect(armedAt(F.plan(hour: 8)) == nil)
    }

    /// Mornings saved before `armedAt` existed.
    @Test func olderSavedMorningsStillLoad() throws {
        let json = #"{"id":"2026-12-23","start":0,"deadline":1800,"fireDates":[0,1800],"isTest":false}"#
        #expect(try JSONDecoder().decode(Morning.self, from: Data(json.utf8)).armedAt == nil)
    }

    /// The first ring after updating the app opens it with what the old version saved.
    @Test func alarmsSetBeforeTheUpdateStillAskForACheck() {
        func saved(_ day: Int) -> Morning {
            var morning = F.morning(day)
            morning.armedAt = nil
            return morning
        }
        let yesterday = saved(21), today = saved(22), tomorrow = saved(23)
        let now = F.time(22, 7, 0, 5)
        let mornings = AlarmSync.armedBeforeUpdate(F.byID(yesterday, today, tomorrow),
                                                   scheduled: F.scheduled(yesterday, today), now: now)
        #expect(DueCheck.morning(in: mornings, checkIns: [:], now: now)?.id == today.id)
        #expect(mornings[tomorrow.id] == tomorrow, "it has no alarms")
    }
}
