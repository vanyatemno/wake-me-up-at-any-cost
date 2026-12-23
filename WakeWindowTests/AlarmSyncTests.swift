import Foundation
import Testing
@testable import WakeWindow

struct AlarmSyncTests {
    private typealias F = Fixture

    // MARK: Which mornings matter

    @Test func theNextMorningsComeFromThePlan() {
        let mornings = AlarmSync.mornings(plan: F.plan(), shifts: [:], stored: [:], checkIns: [:], limit: 4,
                                          now: F.time(22, 20, 0), calendar: F.calendar)
        #expect(mornings.keys.sorted() == ["2026-12-23", "2026-12-24", "2026-12-25", "2026-12-26"])
    }

    @Test func aMorningStaysForAnHourAfterItsDeadline() {
        func ids(at now: Date) -> [String] {
            AlarmSync.mornings(plan: F.plan(), shifts: [:], stored: [:], checkIns: [:], limit: 1, now: now,
                               calendar: F.calendar).keys.sorted()
        }
        #expect(ids(at: F.time(22, 8, 29)) == ["2026-12-22"])
        #expect(ids(at: F.time(22, 8, 31)) == ["2026-12-23"])
    }

    @Test func aTestRunStaysNextToThePlan() {
        let test = Morning.testRun(now: F.time(22, 20, 0))
        let mornings = AlarmSync.mornings(plan: F.plan(), shifts: [:], stored: F.byID(test), checkIns: [:], limit: 1,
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
            AlarmSync.mornings(plan: plan, shifts: [:], stored: F.byID(F.morning(23)), checkIns: [:], limit: 1,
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
        #expect(AlarmSync.missed(stored: mornings, checkIns: [:], now: now).isEmpty, "the past isn't filled in")
    }

    // MARK: A morning underway

    /// What becomes of Tuesday's 07:00 to 07:30 morning once the plan is `plan`.
    private func tuesday(_ plan: WakePlan, checkIns: [String: CheckIn] = [:], at now: Date) -> Morning? {
        AlarmSync.mornings(plan: plan, shifts: [:], stored: F.byID(F.morning(22)), checkIns: checkIns, limit: 4,
                           now: now, calendar: F.calendar)["2026-12-22"]
    }

    private var plansThatWouldStopIt: [WakePlan] {
        var off = F.plan(), otherDays = F.plan()
        off.isEnabled = false
        otherDays.weekdays = [2, 4]
        return [off, otherDays, F.plan(hour: 6), F.plan(window: 15)]
    }

    @Test func changingThePlanDoesNotStopRingingAlarms() {
        for plan in plansThatWouldStopIt {
            #expect(tuesday(plan, at: F.time(22, 7, 12)) == F.morning(22))
        }
    }

    @Test func thePlanAppliesBeforeTheFirstRingAndAfterTheCheck() {
        for now in [F.time(22, 6, 59), F.time(22, 7, 12)] {
            let solved = now < F.time(22, 7, 0) ? [:] : F.solved(F.checkIn(F.morning(22), at: now))
            #expect(tuesday(plansThatWouldStopIt[0], checkIns: solved, at: now) == nil)
            #expect(tuesday(F.plan(hour: 10), checkIns: solved, at: now)?.start == F.time(22, 10, 0))
        }
    }

    @Test func aLateCheckInKeepsItsDeadline() {
        #expect(tuesday(F.plan(hour: 6), at: F.time(22, 8, 0)) == F.morning(22))
        #expect(tuesday(F.plan(hour: 6), at: F.time(22, 8, 31)) == nil)
    }

    /// Picked at 07:10, and the app may not run again before 09:00. So the new window is set right
    /// away, next to the one that's ringing.
    @Test func aLaterWindowOnTheSameDayIsSetAtOnce() {
        let ringing = F.morning(22), later = F.morning(22, plan: F.plan(hour: 9))
        var mornings = F.byID(ringing)
        for now in [F.time(22, 7, 10), F.time(22, 7, 45)] {
            mornings = AlarmSync.mornings(plan: F.plan(hour: 9), shifts: [:], stored: mornings, checkIns: [:],
                                          limit: 1, now: now, calendar: F.calendar)
            #expect(mornings.count == 2)
            #expect(tuesday(F.plan(hour: 9), at: now)?.start == later.start)
            #expect(DueCheck.morning(in: mornings, checkIns: [:], now: now) == ringing)
        }

        // What's left of the first window at 07:10.
        var scheduled = F.scheduled(ringing).filter { $0.planned.fireDate >= F.time(22, 7, 10) }
        mornings = AlarmSync.armed(mornings, scheduled: scheduled, now: F.time(22, 7, 10))
        #expect(mornings[later.id]?.armedAt == nil, "only the first window has alarms")
        let changes = AlarmSync.changes(mornings: mornings, checkIns: [:], scheduled: scheduled,
                                        live: F.live(scheduled), now: F.time(22, 7, 10))
        #expect(changes.kept == scheduled && changes.cancel.isEmpty)
        #expect(changes.add == later.alarms)

        // Solving the check stops the first window only.
        scheduled += F.scheduled(later)
        let solved = F.solved(F.checkIn(ringing, at: F.time(22, 7, 12)))
        let after = AlarmSync.changes(mornings: mornings, checkIns: solved, scheduled: scheduled,
                                      live: F.live(scheduled), now: F.time(22, 7, 12))
        #expect(after.kept.map(\.planned) == later.alarms)
    }

    /// 07:00 was ignored, 08:00 was picked at 07:40 and rings by now, and at 08:07 the plan changes
    /// again. Whatever it becomes, both windows ring until their check is solved.
    @Test func everyWindowUnderwayOnADayStays() {
        let first = F.morning(22), second = F.morning(22, plan: F.plan(hour: 8), armedAt: F.time(22, 7, 40))
        var off = F.plan(hour: 8)
        off.isEnabled = false
        // Under several keys, since the order of a dictionary is random.
        for key in 0..<20 {
            func starts(_ plan: WakePlan) -> [Date] {
                AlarmSync.mornings(plan: plan, shifts: [:], stored: ["first \(key)": first, "second \(key)": second],
                                   checkIns: [:], limit: 1, now: F.time(22, 8, 7), calendar: F.calendar)
                    .values.filter { $0.id == first.id }.map(\.start).sorted()
            }
            #expect(starts(F.plan(hour: 9)) == [first.start, second.start, F.time(22, 9, 0)])
            #expect(starts(F.plan(hour: 8)) == [first.start, second.start])
            #expect(starts(off) == [first.start, second.start])
        }
    }

    @Test func aMorningThatHasNotRungIsNotUnderway() {
        let onLate = F.morning(22, armedAt: F.time(22, 7, 12))   // first ring at 07:15
        #expect(!AlarmSync.isUnderway(onLate, checkIns: [:], now: F.time(22, 7, 13)))
        #expect(AlarmSync.isUnderway(onLate, checkIns: [:], now: F.time(22, 7, 15)))
    }

    // MARK: Carrying the changes out

    private struct Full: Error {}
    private struct Refused: Error {}

    /// Runs changes against an AlarmKit with room for `room` alarms, and logs what happens to it.
    @MainActor
    private func carryOut(old: [ScheduledAlarm], new: Morning, room: Int = 100,
                          refusing: Int? = nil) async -> (log: [String], failed: [PlannedAlarm]) {
        var log: [String] = [], count = old.count
        let changes = AlarmSync.Changes(kept: [], cancel: old.map(\.alarmID), add: new.alarms)
        let failed = await AlarmSync.carryOut(changes) { planned in
            if planned.index == refusing { throw Refused() }
            guard count < room else { throw Full() }
            count += 1
            log.append("add")
        } cancel: { _ in
            count -= 1
            log.append("cancel")
        } isFull: { $0 is Full }
        return (log, failed.map(\.alarm))
    }

    @Test func newAlarmsAreSetBeforeOldOnesGo() async {
        let old = F.scheduled(F.morning(23)), new = F.morning(23, plan: F.plan(hour: 6))
        let result = await carryOut(old: old, new: new)
        #expect(result.log == Array(repeating: "add", count: 7) + Array(repeating: "cancel", count: 7))
        #expect(result.failed.isEmpty)
    }

    @Test func oldAlarmsMakeRoomWhenThereIsNoneLeft() async {
        let old = F.scheduled(F.morning(23)), new = F.morning(23, plan: F.plan(hour: 6))
        let result = await carryOut(old: old, new: new, room: 9)
        #expect(result.log.prefix(2) == ["add", "add"])
        #expect(result.log.filter { $0 == "add" }.count == 7)
        #expect(result.log.filter { $0 == "cancel" }.count == 7)
        #expect(result.failed.isEmpty)
    }

    @Test func oneRefusedAlarmDoesNotStopTheOthers() async {
        let result = await carryOut(old: [], new: F.morning(23), refusing: 2)
        #expect(result.failed.map(\.index) == [2])
        #expect(result.log.count == 6)
    }

    @Test @MainActor func leavingTheAppSyncsAnEditRightAway() async throws {
        let model = WakeModel(storage: try StorageTests.temporary())
        model.plan.wakeHour = 6
        #expect(model.isSyncWaiting)
        await model.finishWaitingSync()
        #expect(!model.isSyncWaiting)
    }

    // MARK: - Missing alarms

    @Test func alarmsThatCouldNotBeSetAreCounted() {
        let morning = Fixture.morning(23)
        let some = Array(Fixture.scheduled(morning).prefix(5))
        #expect(AlarmSync.shortfalls(mornings: Fixture.byID(morning), checkIns: [:], scheduled: some,
                                     now: Fixture.time(22, 20, 0))
                == [morning.id: AlarmSync.Shortfall(set: 5, expected: 7)])
    }

    @Test func aCompleteOrSolvedMorningMissesNothing() {
        let morning = Fixture.morning(23)
        let evening = Fixture.time(22, 20, 0)
        #expect(AlarmSync.shortfalls(mornings: Fixture.byID(morning), checkIns: [:],
                                     scheduled: Fixture.scheduled(morning), now: evening).isEmpty)
        let solved = Fixture.solved(Fixture.checkIn(morning, at: Fixture.time(23, 7, 1)))
        #expect(AlarmSync.shortfalls(mornings: Fixture.byID(morning), checkIns: solved, scheduled: [],
                                     now: Fixture.time(23, 7, 2)).isEmpty)
    }

    /// Switched on at 7:12: 7:15 to 7:30 are set, and the three before that were never possible.
    @Test func alarmsThatAreAlreadyOverAreNotMissing() {
        let morning = Fixture.morning(23, armedAt: Fixture.time(23, 7, 12))
        let rest = Fixture.scheduled(morning).filter { $0.planned.fireDate > Fixture.time(23, 7, 12) }
        #expect(AlarmSync.shortfalls(mornings: Fixture.byID(morning), checkIns: [:], scheduled: rest,
                                     now: Fixture.time(23, 7, 12)).isEmpty)
    }

    // MARK: - Several alarms ringing

    @Test func onlyTheLatestRingingAlarmGoesOn() {
        let alarms = Fixture.scheduled(Fixture.morning(22))
        #expect(AlarmSync.superseded(scheduled: alarms.reversed(), alerting: [alarms[0].alarmID, alarms[1].alarmID, alarms[2].alarmID])
                == [alarms[0].alarmID, alarms[1].alarmID])
        #expect(AlarmSync.superseded(scheduled: alarms, alerting: [alarms[1].alarmID]).isEmpty)
        #expect(AlarmSync.superseded(scheduled: alarms, alerting: []).isEmpty)
    }

    // MARK: - Missed mornings

    @Test func aMorningNobodyCheckedInForIsMissed() {
        let morning = Fixture.morning(22)
        #expect(AlarmSync.missed(stored: Fixture.byID(morning), checkIns: [:], now: Fixture.time(22, 8, 30)).isEmpty,
                "a late check-in still counts")
        let missed = AlarmSync.missed(stored: Fixture.byID(morning), checkIns: [:], now: Fixture.time(22, 8, 31))
        #expect(missed == [CheckIn.missed(morning)])
        // Once recorded, it isn't recorded again.
        #expect(AlarmSync.missed(stored: Fixture.byID(morning), checkIns: Fixture.solved(missed[0]),
                                 now: Fixture.time(22, 8, 32)).isEmpty)
    }

    /// The app wasn't opened for days: the three mornings it had set are missed.
    @Test func everyMorningThatRangIsMissed() {
        let stored = Fixture.byID(Fixture.morning(18), Fixture.morning(19), Fixture.morning(20))
        let missed = AlarmSync.missed(stored: stored, checkIns: [:], now: Fixture.time(22, 12, 0))
        #expect(Set(missed.map(\.morningID)) == ["2026-12-18", "2026-12-19", "2026-12-20"])
    }

    @Test func aMorningThatDidNotRingIsNotMissed() {
        var never = Fixture.morning(22)
        never.armedAt = nil
        let tooLate = Fixture.morning(22, armedAt: Fixture.time(22, 7, 40))
        let solved = Fixture.solved(Fixture.checkIn(Fixture.morning(22), at: Fixture.time(22, 8, 0)))
        let noon = Fixture.time(22, 12, 0)
        #expect(AlarmSync.missed(stored: Fixture.byID(never), checkIns: [:], now: noon).isEmpty)
        #expect(AlarmSync.missed(stored: Fixture.byID(tooLate), checkIns: [:], now: noon).isEmpty)
        #expect(AlarmSync.missed(stored: Fixture.byID(Fixture.morning(22)), checkIns: solved, now: noon).isEmpty)
        #expect(AlarmSync.missed(stored: Fixture.byID(Fixture.testRun(at: Fixture.time(22, 7, 0))), checkIns: [:], now: noon).isEmpty)
    }

    // MARK: - Alarms no longer allowed

    /// The permission is taken away at 07:10, while the 22nd rings. It's still gone at 09:00.
    @Test func aMorningThatRangBeforeThePermissionWentIsMissed() {
        let yesterday = Fixture.morning(21), today = Fixture.morning(22), tomorrow = Fixture.morning(23)
        let first = AlarmSync.withoutPermission(mornings: Fixture.byID(yesterday, today, tomorrow),
                                                scheduled: Fixture.scheduled(yesterday, today, tomorrow),
                                                checkIns: [:], now: Fixture.time(22, 7, 10))
        #expect(first.missed.isEmpty)
        #expect(first.mornings.values.filter { $0.armedAt != nil } == [today])

        func later(checkIns: [String: CheckIn] = [:]) -> (mornings: [String: Morning], missed: [CheckIn]) {
            AlarmSync.withoutPermission(mornings: first.mornings, scheduled: [], checkIns: checkIns, now: Fixture.time(22, 9, 0))
        }
        #expect(later().missed == [CheckIn.missed(today)])
        #expect(later().mornings.values.allSatisfy { $0.armedAt == nil })
        #expect(later(checkIns: Fixture.solved(Fixture.checkIn(today, at: Fixture.time(22, 8, 0)))).missed.isEmpty)
        // Tomorrow never rang.
        #expect(AlarmSync.missed(stored: later().mornings, checkIns: [:], now: Fixture.time(24, 12, 0)).isEmpty)
    }

    /// The app only finds out at 09:00. With every alarm on record, the permission may have been
    /// gone since the night before. Without the first one's, a sync after 07:00 saw that it rang.
    @Test func aMorningThatMayNotHaveRungIsNotMissed() {
        let today = Fixture.morning(22), alarms = Fixture.scheduled(today)
        func missed(_ scheduled: [ScheduledAlarm]) -> [CheckIn] {
            AlarmSync.withoutPermission(mornings: Fixture.byID(today), scheduled: scheduled, checkIns: [:],
                                        now: Fixture.time(22, 9, 0)).missed
        }
        #expect(missed(alarms).isEmpty)
        #expect(missed(Array(alarms.dropFirst())) == [CheckIn.missed(today)])
    }
}
