import Foundation
@testable import WakeWindow

/// Times and mornings the tests share. Everything is in one fixed time zone, so results don't
/// depend on where the tests run. 2026-12-22 is a Tuesday.
enum Fixture {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Kyiv")!
        return calendar
    }()

    /// A time in December 2026.
    static func time(_ day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute, second: second))!
    }

    /// Every day, 07:00 to 07:30, ringing every 5 minutes.
    static func plan(hour: Int = 7, minute: Int = 0, window: Int = 30, interval: Int = 5) -> WakePlan {
        WakePlan(wakeHour: hour, wakeMinute: minute, windowMinutes: window, intervalMinutes: interval,
                 weekdays: Set(1...7))
    }

    /// The plan's morning on that day of December 2026. Its alarms were set the evening before,
    /// unless `armedAt` says otherwise.
    static func morning(_ day: Int, plan: WakePlan = plan(), shifts: [String: Int] = [:], armedAt: Date? = nil) -> Morning {
        var morning = plan.mornings(endingAfter: time(day, 0, 0), limit: 1, shifts: shifts, calendar: calendar)[0]
        morning.armedAt = armedAt ?? time(day - 1, 20, 0)
        return morning
    }

    static func testRun(at now: Date) -> Morning {
        var test = Morning.testRun(startingIn: 60, now: now)
        test.armedAt = now
        return test
    }

    static func byID(_ mornings: Morning...) -> [String: Morning] {
        Dictionary(uniqueKeysWithValues: mornings.map { ($0.id, $0) })
    }

    static func checkIn(_ morning: Morning, at date: Date) -> CheckIn {
        CheckIn(morningID: morning.id, at: date, deadline: morning.deadline, isTest: morning.isTest)
    }

    static func solved(_ checkIns: CheckIn...) -> [String: CheckIn] {
        Dictionary(uniqueKeysWithValues: checkIns.map { ($0.id, $0) })
    }

    /// Every alarm of the mornings, as if each had been scheduled to follow the clock.
    static func scheduled(_ mornings: Morning...) -> [ScheduledAlarm] {
        mornings.flatMap(\.alarms).map {
            ScheduledAlarm(alarmID: UUID(), planned: $0, utcOffset: calendar.timeZone.secondsFromGMT(for: $0.fireDate))
        }
    }

    /// What AlarmKit reports for alarms that are all still set.
    static func live(_ alarms: [ScheduledAlarm], alerting: ScheduledAlarm? = nil) -> [AlarmSync.LiveAlarm] {
        alarms.map { AlarmSync.LiveAlarm(id: $0.alarmID, isAlerting: $0 == alerting) }
    }
}
