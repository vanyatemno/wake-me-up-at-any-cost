import Foundation
import Testing
@testable import WakeWindow

struct TimeZoneTests {
    private static let london = TimeZone(identifier: "Europe/London")!
    private static var londonCalendar: Calendar {
        var calendar = Fixture.calendar
        calendar.timeZone = london
        return calendar
    }

    // MARK: - Fixed moment or time on the clock

    @Test func tomorrowsAlarmFollowsTheClock() {
        #expect(AlarmSync.canFollowClock(Fixture.time(23, 7, 0), now: Fixture.time(22, 23, 0), calendar: Fixture.calendar))
        #expect(AlarmSync.canFollowClock(Fixture.time(23, 7, 0), now: Fixture.time(22, 8, 0), calendar: Fixture.calendar))
    }

    /// AlarmKit would ring the next 07:00, a day (or two) early.
    @Test func anAlarmADayOrMoreAheadIsSetForAFixedMoment() {
        #expect(!AlarmSync.canFollowClock(Fixture.time(23, 7, 0), now: Fixture.time(22, 7, 0), calendar: Fixture.calendar))
        #expect(!AlarmSync.canFollowClock(Fixture.time(23, 7, 0), now: Fixture.time(22, 6, 0), calendar: Fixture.calendar))
        #expect(!AlarmSync.canFollowClock(Fixture.time(24, 7, 0), now: Fixture.time(22, 23, 0), calendar: Fixture.calendar))
    }

    /// Set too late, it would ring tomorrow.
    @Test func anAlarmAMinuteAheadIsSetForAFixedMoment() {
        #expect(!AlarmSync.canFollowClock(Fixture.time(23, 7, 0), now: Fixture.time(23, 6, 59, 30), calendar: Fixture.calendar))
    }

    @Test func aTestRunIsSetForAFixedMoment() {
        let test = Fixture.testRun(at: Fixture.time(22, 20, 0, 17))
        #expect(test.fireDates.allSatisfy { !AlarmSync.canFollowClock($0, now: Fixture.time(22, 20, 0, 17), calendar: Fixture.calendar) })
    }

    // MARK: - Replacing fixed alarms

    @Test func aFixedAlarmIsReplacedOnceItCanFollowTheClock() {
        let morning = Fixture.morning(23)
        let fixed = Fixture.scheduled(morning).map { ScheduledAlarm(alarmID: $0.alarmID, planned: $0.planned) }
        let early = AlarmSync.changes(mornings: Fixture.byID(morning), checkIns: [:], scheduled: fixed,
                                      live: Fixture.live(fixed), now: Fixture.time(22, 6, 0), calendar: Fixture.calendar)
        #expect(early.add.isEmpty)

        let evening = AlarmSync.changes(mornings: Fixture.byID(morning), checkIns: [:], scheduled: fixed,
                                        live: Fixture.live(fixed), now: Fixture.time(22, 20, 0), calendar: Fixture.calendar)
        #expect(evening.add == morning.alarms)
        // The old one goes only once the new one is set.
        #expect(evening.kept == fixed)
        #expect(evening.cancel.isEmpty)
    }

    @Test func anAlarmThatFollowsTheClockStays() {
        let morning = Fixture.morning(23)
        let scheduled = Fixture.scheduled(morning)
        let changes = AlarmSync.changes(mornings: Fixture.byID(morning), checkIns: [:], scheduled: scheduled,
                                        live: Fixture.live(scheduled), now: Fixture.time(22, 20, 0), calendar: Fixture.calendar)
        #expect(changes == AlarmSync.Changes(kept: scheduled, cancel: [], add: []))
    }

    // MARK: - Another time zone

    private static func relocated(_ morning: Morning, scheduled: [ScheduledAlarm], alerting: ScheduledAlarm? = nil,
                                  checkIns: [String: CheckIn] = [:], to timeZone: TimeZone,
                                  now: Date) -> (mornings: [String: Morning], scheduled: [ScheduledAlarm]) {
        AlarmSync.relocated(mornings: Fixture.byID(morning), scheduled: scheduled, checkIns: checkIns,
                            live: Fixture.live(scheduled, alerting: alerting), to: timeZone, now: now)
    }

    /// Kyiv to London overnight: 07:00 is two hours later there.
    @Test func aMorningKeepsItsTimeOnTheClock() throws {
        let morning = Fixture.morning(23)
        let relocated = Self.relocated(morning, scheduled: Fixture.scheduled(morning), to: Self.london,
                                       now: Fixture.time(23, 2, 0))
        let inLondon = try #require(relocated.mornings[morning.id])
        #expect(inLondon.start == Fixture.time(23, 9, 0))
        #expect(inLondon.deadline == Fixture.time(23, 9, 30))
        #expect(inLondon.armedAt == morning.armedAt)
        #expect(relocated.scheduled.map(\.planned) == inLondon.alarms)
        // The plan gives the same morning there, so nothing has to be set again.
        let planned = Fixture.plan().mornings(endingAfter: Fixture.time(23, 2, 0), limit: 1, calendar: Self.londonCalendar)
        #expect(planned.map(\.start) == [inLondon.start])

        // At 07:10 Kyiv time nothing has rung yet; at 07:10 London time it has.
        #expect(!AlarmSync.isUnderway(inLondon, checkIns: [:], now: Fixture.time(23, 7, 10)))
        #expect(AlarmSync.isUnderway(inLondon, checkIns: [:], now: Fixture.time(23, 9, 10)))
    }

    @Test func fixedAlarmsAndTestRunsStayWhereTheyAre() {
        let morning = Fixture.morning(23)
        let fixed = Fixture.scheduled(morning).map { ScheduledAlarm(alarmID: $0.alarmID, planned: $0.planned) }
        let test = Fixture.testRun(at: Fixture.time(22, 20, 0))
        let relocated = Self.relocated(test, scheduled: fixed, to: Self.london, now: Fixture.time(22, 20, 0))
        #expect(relocated.scheduled == fixed)
        #expect(relocated.mornings == Fixture.byID(test))
    }

    /// The clocks change during the night: same time zone, another offset at each end.
    @Test func daylightSavingMovesNothing() throws {
        let evening = try #require(Self.londonCalendar.date(from: DateComponents(year: 2027, month: 3, day: 27, hour: 20)))
        let mornings = Fixture.plan().mornings(endingAfter: evening, limit: 2, calendar: Self.londonCalendar)
        let stored = Dictionary(uniqueKeysWithValues: mornings.map { ($0.id, $0) })
        #expect(AlarmSync.relocated(mornings: stored, scheduled: [], checkIns: [:], live: [], to: Self.london,
                                    now: evening).mornings == stored)
    }

    /// Solved in Kyiv, then a flight west: it must not turn into a morning that's still ahead.
    @Test func aSolvedMorningStaysSolved() {
        let morning = Fixture.morning(23)
        let solved = Fixture.solved(Fixture.checkIn(morning, at: Fixture.time(23, 7, 5)))
        let relocated = Self.relocated(morning, scheduled: [], checkIns: solved, to: Self.london, now: Fixture.time(23, 8, 0))
        #expect(relocated.mornings == Fixture.byID(morning))
    }

    /// Kyiv to Dubai, two hours ahead. The phone finds out at 05:42 Kyiv time, 07:42 in Dubai: the
    /// window is over there, and none of its alarms rang.
    @Test func aMorningTheClockJumpedOverIsNotMissed() throws {
        let morning = Fixture.morning(23), dubai = try #require(TimeZone(identifier: "Asia/Dubai"))
        let landed = Fixture.time(23, 5, 42)
        let relocated = Self.relocated(morning, scheduled: Fixture.scheduled(morning), to: dubai, now: landed)
        let inDubai = try #require(relocated.mornings[morning.id])
        #expect(inDubai.start == Fixture.time(23, 5, 0))
        #expect(inDubai.firstRing == nil)
        #expect(DueCheck.morning(in: relocated.mornings, checkIns: [:], now: landed) == nil)
        #expect(AlarmSync.missed(stored: relocated.mornings, checkIns: [:], now: Fixture.time(23, 12, 0)).isEmpty)
    }

    /// Landing at 07:12 there: the rest of the window still rings, and asks for its check.
    @Test func theRestOfAWindowTheClockJumpedIntoStillCounts() throws {
        let morning = Fixture.morning(23), dubai = try #require(TimeZone(identifier: "Asia/Dubai"))
        let relocated = Self.relocated(morning, scheduled: Fixture.scheduled(morning), to: dubai, now: Fixture.time(23, 5, 12))
        #expect(relocated.mornings[morning.id]?.firstRing == Fixture.time(23, 5, 15))
    }

    /// The phone changed its clock during the night and rang on time. The app only finds out when
    /// it's opened at 07:06 there.
    @Test func alarmsThatRangOnTheNewClockStillCount() throws {
        let morning = Fixture.morning(23), dubai = try #require(TimeZone(identifier: "Asia/Dubai"))
        let left = Array(Fixture.scheduled(morning).dropFirst())   // 07:00 was stopped, 07:05 rings
        let relocated = Self.relocated(morning, scheduled: left, alerting: left[0], to: dubai, now: Fixture.time(23, 5, 6))
        #expect(relocated.mornings[morning.id]?.firstRing == Fixture.time(23, 5, 0))
    }

    // MARK: - Alarms set for a fixed moment, in another time zone

    private static func fixed(_ morning: Morning) -> [ScheduledAlarm] {
        morning.alarms.map { ScheduledAlarm(alarmID: UUID(), planned: $0) }
    }

    /// Set in Kyiv more than 23 hours ahead, and the app wasn't opened in Dubai. The first alarm
    /// rings at 07:00 Kyiv time, when it's 09:00 there.
    @Test func aFixedAlarmThatRingsAfterAFlightEastAsksForItsCheck() {
        let morning = Fixture.morning(23), dubai = Self.calendar(in: "Asia/Dubai")
        let alarms = Self.fixed(morning), rings = Fixture.time(23, 7, 0, 20)
        let relocated = Self.relocated(morning, scheduled: alarms, alerting: alarms[0], to: dubai.timeZone, now: rings)
        #expect(relocated.mornings == Fixture.byID(morning))
        #expect(DueCheck.morning(in: relocated.mornings, checkIns: [:], now: rings) == morning)
        #expect(AlarmSync.missed(stored: relocated.mornings, checkIns: [:], now: rings).isEmpty)

        let mornings = AlarmSync.mornings(plan: Fixture.plan(), shifts: [:], stored: relocated.mornings, checkIns: [:],
                                          limit: 2, now: rings, calendar: dubai)
        #expect(mornings[morning.id] == morning)
        let changes = AlarmSync.changes(mornings: Fixture.byID(morning), checkIns: [:], scheduled: relocated.scheduled,
                                        live: Fixture.live(alarms, alerting: alarms[0]), now: rings, calendar: dubai)
        #expect(changes.kept == alarms && changes.cancel.isEmpty)
    }

    /// That sync replaces the alarms that are left by ones that follow the clock in Dubai, and in
    /// the end none are left. The morning still rang at the old time.
    @Test func thatMorningStaysWhereItIsUntilItsCheckIsSolved() {
        let morning = Fixture.morning(23), dubai = Self.calendar(in: "Asia/Dubai")
        let replaced = morning.alarms.dropFirst().map {
            ScheduledAlarm(alarmID: UUID(), planned: $0, utcOffset: dubai.timeZone.secondsFromGMT(for: $0.fireDate))
        }
        for (alarms, now) in [(replaced, Fixture.time(23, 7, 1)), ([], Fixture.time(23, 7, 45))] {
            let relocated = Self.relocated(morning, scheduled: alarms, to: dubai.timeZone, now: now)
            #expect(relocated.mornings == Fixture.byID(morning))
            #expect(relocated.scheduled == alarms)
            #expect(DueCheck.morning(in: relocated.mornings, checkIns: [:], now: now) == morning)
        }
    }

    /// The other way, 07:00 in Kyiv is 05:00 in London: too early. The morning moves to 07:00 there.
    @Test func aFixedAlarmThatRingsAfterAFlightWestRingsAgainOnTime() {
        let morning = Fixture.morning(23), alarms = Self.fixed(morning)
        let relocated = Self.relocated(morning, scheduled: alarms, alerting: alarms[0], to: Self.london,
                                       now: Fixture.time(23, 7, 0, 20))
        #expect(relocated.mornings[morning.id]?.start == Fixture.time(23, 9, 0))
    }

    // MARK: - Sydney to Los Angeles, 19 hours back: the same day twice

    private static func calendar(in timeZone: String) -> Calendar {
        var calendar = Fixture.calendar
        calendar.timeZone = TimeZone(identifier: timeZone)!
        return calendar
    }
    private static let sydney = calendar(in: "Australia/Sydney")
    private static let losAngeles = calendar(in: "America/Los_Angeles")

    /// A time in December 2026 there.
    private static func time(_ day: Int, _ hour: Int, _ minute: Int, in calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    /// The 23rd's alarms were set in Sydney on the 22nd at 09:00. Los Angeles is at 06:15 on the
    /// 22nd, so the next 07:00 there is a day early.
    @Test func alarmsThatWouldRingADayEarlyAreSetAgain() throws {
        let set = Self.time(22, 9, 0, in: Self.sydney), landed = Self.time(22, 6, 15, in: Self.losAngeles)
        var morning = try #require(Fixture.plan().mornings(endingAfter: set, limit: 1, calendar: Self.sydney).first)
        morning.armedAt = set
        #expect(morning.id == "2026-12-23")
        #expect(morning.fireDates.allSatisfy { AlarmSync.canFollowClock($0, now: set, calendar: Self.sydney) })
        let scheduled = morning.alarms.map {
            ScheduledAlarm(alarmID: UUID(), planned: $0, utcOffset: Self.sydney.timeZone.secondsFromGMT(for: $0.fireDate))
        }

        let relocated = Self.relocated(morning, scheduled: scheduled, to: Self.losAngeles.timeZone, now: landed)
        let changes = AlarmSync.changes(mornings: relocated.mornings, checkIns: [:], scheduled: relocated.scheduled,
                                        live: Fixture.live(scheduled), now: landed, calendar: Self.losAngeles)
        #expect(changes.kept.isEmpty)
        #expect(Set(changes.cancel) == Set(scheduled.map(\.alarmID)))
        #expect(changes.add.map(\.fireDate) == stride(from: 0, through: 30, by: 5).map { Self.time(23, 7, $0, in: Self.losAngeles) })
        // More than 23 hours ahead, so this time for a fixed moment.
        #expect(!changes.add.contains { AlarmSync.canFollowClock($0.fireDate, now: landed, calendar: Self.losAngeles) })
    }

    /// Up at 07:05 in Sydney on the 22nd. In Los Angeles it's 06:15 on the 22nd again.
    @Test func aMorningSolvedInSydneyDoesNotRingAgainInLosAngeles() {
        func the22nd(hour: Int = 7, in calendar: Calendar) -> Morning {
            Fixture.plan(hour: hour).mornings(endingAfter: Self.time(22, 0, 0, in: calendar), limit: 1, calendar: calendar)[0]
        }
        func added(_ morning: Morning, checkIn: CheckIn) -> Int {
            AlarmSync.changes(mornings: Fixture.byID(morning), checkIns: Fixture.solved(checkIn), scheduled: [], live: [],
                              now: Self.time(22, 6, 15, in: Self.losAngeles), calendar: Self.losAngeles).add.count
        }
        let inSydney = the22nd(in: Self.sydney), inLosAngeles = the22nd(in: Self.losAngeles)
        #expect(inSydney.id == inLosAngeles.id)
        let solved = Fixture.checkIn(inSydney, at: Self.time(22, 7, 5, in: Self.sydney))
        #expect(solved.covers(inSydney))
        #expect(added(inLosAngeles, checkIn: solved) == 0)
        // A later time picked there is a new alarm, and a missed morning gets another chance.
        #expect(added(the22nd(hour: 9, in: Self.losAngeles), checkIn: solved) == 7)
        #expect(CheckIn.missed(inSydney).covers(inSydney))
        #expect(added(inLosAngeles, checkIn: .missed(inSydney)) == 7)
    }

    /// The whole trip: the 22nd is solved in Sydney, where the 23rd's alarms are set. After landing
    /// nothing rings on the 22nd, and the 23rd rings on the 23rd.
    @Test func onlyTheNextMorningIsSetAgainInLosAngeles() {
        let solvedAt = Self.time(22, 9, 0, in: Self.sydney), landed = Self.time(22, 6, 15, in: Self.losAngeles)
        let inSydney = Fixture.plan().mornings(endingAfter: Self.time(22, 0, 0, in: Self.sydney), limit: 2, calendar: Self.sydney)
        let stored = Dictionary(uniqueKeysWithValues: inSydney.map { ($0.id, $0) })
        let scheduled = inSydney[1].alarms.map {
            ScheduledAlarm(alarmID: UUID(), planned: $0, utcOffset: Self.sydney.timeZone.secondsFromGMT(for: $0.fireDate))
        }
        let checkIns = Fixture.solved(Fixture.checkIn(inSydney[0], at: solvedAt.addingTimeInterval(-2 * 60 * 60)))

        let relocated = AlarmSync.relocated(mornings: AlarmSync.armed(stored, scheduled: scheduled, now: solvedAt),
                                            scheduled: scheduled, checkIns: checkIns, live: Fixture.live(scheduled),
                                            to: Self.losAngeles.timeZone, now: landed)
        let mornings = AlarmSync.mornings(plan: Fixture.plan(), shifts: [:], stored: relocated.mornings, checkIns: checkIns,
                                          limit: 2, now: landed, calendar: Self.losAngeles)
        #expect(mornings.keys.sorted() == ["2026-12-22", "2026-12-23"])
        let changes = AlarmSync.changes(mornings: mornings, checkIns: checkIns, scheduled: relocated.scheduled,
                                        live: Fixture.live(scheduled), now: landed, calendar: Self.losAngeles)
        #expect(changes.kept.isEmpty && changes.cancel.count == 7)
        #expect(changes.add == mornings["2026-12-23"]?.alarms)
        #expect(changes.add.first?.fireDate == Self.time(23, 7, 0, in: Self.losAngeles))
    }
}
