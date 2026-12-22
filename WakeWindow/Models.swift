import Foundation
import AlarmKit

// MARK: - What the user sets up

/// The user's wake-up plan: when the alarms start, and the latest time they must be out of bed.
nonisolated struct WakePlan: Codable, Equatable {
    var isEnabled: Bool = true
    var wakeHour: Int = 7
    var wakeMinute: Int = 0
    /// Minutes from the first alarm to the deadline ("must be up by").
    var windowMinutes: Int = 30
    /// Minutes between alarms inside the window.
    var intervalMinutes: Int = 5
    /// Calendar weekdays: 1 = Sunday … 7 = Saturday. Default: Monday–Friday.
    var weekdays: Set<Int> = [2, 3, 4, 5, 6]

    static let windowRange = 5...180
    static let intervalChoices = [2, 3, 5, 10, 15]
    static let maxAlarmsPerMorning = 15

    /// The plan when none has been saved. A new install starts switched off, so allowing alarms
    /// doesn't set any the user never chose. Before that rule, an untouched plan was on but never
    /// saved: with other saved data around, it was in use and stays on.
    static func unsaved(hasOtherData: Bool) -> WakePlan {
        WakePlan(isEnabled: hasOtherData)
    }

    var isWindowValid: Bool { Self.windowRange.contains(windowMinutes) }

    /// Minutes after the wake-up time at which the phone rings. The last one is always the deadline.
    var alarmOffsets: [Int] {
        guard isWindowValid, intervalMinutes > 0 else { return [] }
        var offsets = Array(stride(from: 0, to: windowMinutes, by: intervalMinutes))
        // Don't ring twice in a row one minute apart right before the deadline.
        if offsets.count > 1, let last = offsets.last, windowMinutes - last < 2 {
            offsets.removeLast()
        }
        offsets.append(windowMinutes)
        return offsets
    }

    /// Whether the window and the interval give a chain of alarms that can be set.
    var hasValidTimes: Bool { isWindowValid && alarmOffsets.count <= Self.maxAlarmsPerMorning }

    /// The plan that really rings. Times that can't be set don't take the alarms away: the last
    /// ones that could (`fallback`) stay, on this plan's days and with its switch.
    func ringing(fallback: WakePlan?) -> WakePlan {
        guard !hasValidTimes, var ringing = fallback else { return self }
        ringing.isEnabled = isEnabled
        ringing.weekdays = weekdays
        return ringing
    }

    var problem: String? {
        if !isWindowValid {
            return "The deadline must be between 5 minutes and 3 hours after the wake-up time."
        }
        if weekdays.isEmpty {
            return "Pick at least one day."
        }
        if alarmOffsets.count > Self.maxAlarmsPerMorning {
            return "That's \(alarmOffsets.count) alarms. Ring less often or shorten the window (max \(Self.maxAlarmsPerMorning))."
        }
        return nil
    }

    /// The mornings this plan applies to whose deadline is after `date`, soonest first.
    /// `shifts` holds one-day moves (morning id → minutes later). A move shifts the whole window,
    /// first alarm, deadline and every alarm in between, but the id stays the planned day so
    /// check-ins and history still match.
    func mornings(endingAfter date: Date, limit: Int, shifts: [String: Int] = [:],
                  calendar: Calendar = .current) -> [Morning] {
        guard isEnabled, problem == nil else { return [] }
        var result: [Morning] = []
        let firstDay = calendar.startOfDay(for: date)
        // From the day before: a late window, or one moved later, can end after midnight. One day
        // back is enough, since a window and a move are at most 3 hours each.
        for dayOffset in -1..<15 where result.count < limit {
            guard let day = calendar.date(byAdding: .day, value: dayOffset, to: firstDay),
                  weekdays.contains(calendar.component(.weekday, from: day)),
                  let planned = calendar.date(bySettingHour: wakeHour, minute: wakeMinute, second: 0, of: day)
            else { continue }
            let id = Morning.key(for: day, calendar: calendar)
            let start = planned.addingTimeInterval(Double(MorningShift.sanitized(shifts[id] ?? 0)) * 60)
            guard let deadline = calendar.date(byAdding: .minute, value: windowMinutes, to: start),
                  deadline > date
            else { continue }
            let fireDates = alarmOffsets.compactMap { calendar.date(byAdding: .minute, value: $0, to: start) }
            result.append(Morning(id: id, start: start, deadline: deadline, fireDates: fireDates, isTest: false,
                                  utcOffset: calendar.timeZone.secondsFromGMT(for: start)))
        }
        return result
    }
}

// MARK: - Moving one morning ("just this morning")

/// How the user wants to move the upcoming morning. Every move shifts the whole window.
nonisolated enum MorningMove: Equatable {
    /// First alarm at now + the minimum sleep, rounded up to 5 minutes.
    case minimumSleep
    /// This much later than it is now. Adds to an earlier move.
    case later(minutes: Int)
    /// First alarm at this time (the custom-time picker). The planned time undoes the move.
    case to(Date)
}

/// The upcoming morning and its move, as the move sheet shows it.
nonisolated struct UpcomingMove: Equatable {
    /// The morning's times after the move.
    let morning: Morning
    /// The first alarm as the plan has it.
    let plannedStart: Date
    /// 0 when not moved.
    let shiftMinutes: Int
    /// The range a custom first-alarm time can take.
    let earliestStart: Date
    let latestStart: Date

    var isMoved: Bool { shiftMinutes > 0 }
}

/// The math behind a one-day move. Pure functions, so they can be tested without AlarmKit.
nonisolated enum MorningShift {
    /// The furthest a morning can move: 3 hours, like the longest wake-up window.
    static let maxMinutes = 180
    /// "Sleep 6 h" rounds the new first alarm up to the next 5 minutes.
    static let roundingMinutes = 5

    enum Limit: Equatable {
        /// Hit the 3-hour cap or the next morning's first alarm.
        case latest
        /// The planned time has passed, so the alarm can't go back that far.
        case earliest
    }

    enum Outcome: Equatable {
        /// The total move, in minutes after the planned first alarm. `limit` is set when the
        /// request was clamped.
        case shift(minutes: Int, limit: Limit?)
        /// `.minimumSleep` when the current first alarm already leaves the minimum.
        case alreadyEnoughSleep
    }

    /// What a quick move would do, for its button.
    enum Preview: Equatable {
        /// The first alarm would ring then. `atLimit`: later isn't possible, so it's less than asked.
        case moves(to: Date, atLimit: Bool)
        /// The alarm is already as late as it goes, at this time.
        case alreadyAtLimit(Date)
        /// The current first alarm already leaves the minimum sleep.
        case enoughSleep

        var date: Date? {
            if case .moves(let date, _) = self { return date }
            return nil
        }
    }

    static func preview(_ move: MorningMove, currentShift: Int, plannedStart: Date, nextPlannedStart: Date?,
                        minimumSleepMinutes: Int, now: Date) -> Preview {
        switch resolve(move, currentShift: currentShift, plannedStart: plannedStart, nextPlannedStart: nextPlannedStart,
                       minimumSleepMinutes: minimumSleepMinutes, now: now) {
        case .alreadyEnoughSleep:
            return .enoughSleep
        case .shift(let minutes, let limit):
            let date = plannedStart.addingTimeInterval(Double(minutes) * 60)
            if minutes == currentShift { return .alreadyAtLimit(date) }
            return .moves(to: date, atLimit: limit == .latest)
        }
    }

    /// The moves that survive a change of plan. A move is counted from the planned time, so picking
    /// another time drops them all: "an hour later than 7:00" says nothing about 6:00.
    static func kept(_ shifts: [String: Int], from old: WakePlan, to new: WakePlan) -> [String: Int] {
        old.wakeHour == new.wakeHour && old.wakeMinute == new.wakeMinute ? shifts : [:]
    }

    /// Stored values are trusted only within 0…3 h.
    static func sanitized(_ minutes: Int) -> Int {
        min(max(minutes, 0), maxMinutes)
    }

    /// The total moves a morning can have: never earlier than planned, at most 3 h later,
    /// still before the next morning's first alarm and, once the planned time has passed,
    /// still in the future.
    static func allowedRange(plannedStart: Date, nextPlannedStart: Date?, now: Date) -> ClosedRange<Int> {
        var upper = maxMinutes
        if let nextPlannedStart {
            let gap = Int((nextPlannedStart.timeIntervalSince(plannedStart) / 60).rounded(.up))
            upper = min(upper, gap - 1)
        }
        upper = max(upper, 0)
        var lower = 0
        if plannedStart <= now {
            lower = Int((now.timeIntervalSince(plannedStart) / 60).rounded(.down)) + 1
        }
        return min(lower, upper)...upper
    }

    /// Works out the new total move for `move`. `currentShift` is the move already applied.
    static func resolve(_ move: MorningMove, currentShift: Int, plannedStart: Date,
                        nextPlannedStart: Date?, minimumSleepMinutes: Int, now: Date) -> Outcome {
        let requested: Int
        switch move {
        case .minimumSleep:
            let target = roundedUp(now.addingTimeInterval(Double(minimumSleepMinutes) * 60))
            let currentStart = plannedStart.addingTimeInterval(Double(currentShift) * 60)
            guard target > currentStart else { return .alreadyEnoughSleep }
            // Rounded up: the alarm must never ring before the minimum is reached.
            requested = Int((target.timeIntervalSince(plannedStart) / 60).rounded(.up))
        case .later(let minutes):
            requested = currentShift + max(0, minutes)
        case .to(let date):
            requested = Int((date.timeIntervalSince(plannedStart) / 60).rounded())
        }
        let range = allowedRange(plannedStart: plannedStart, nextPlannedStart: nextPlannedStart, now: now)
        if requested > range.upperBound { return .shift(minutes: range.upperBound, limit: .latest) }
        if requested < range.lowerBound {
            // Asking for less than "not moved" isn't a clamp worth reporting.
            return .shift(minutes: range.lowerBound, limit: range.lowerBound > 0 ? .earliest : nil)
        }
        return .shift(minutes: requested, limit: nil)
    }

    /// Rounds up to the next multiple of `step` minutes on the clock. Time zones are offset from
    /// UTC by multiples of 15 minutes, so rounding the absolute time lands on clock marks too.
    static func roundedUp(_ date: Date, toMinutes step: Int = roundingMinutes) -> Date {
        let seconds = Double(step * 60)
        return Date(timeIntervalSinceReferenceDate: (date.timeIntervalSinceReferenceDate / seconds).rounded(.up) * seconds)
    }
}

// MARK: - One morning's chain of alarms

nonisolated struct Morning: Codable, Hashable, Identifiable {
    /// "2026-12-18" for a real morning, "test-<timestamp>" for a test run.
    let id: String
    let start: Date
    let deadline: Date
    let fireDates: [Date]
    let isTest: Bool
    /// When the first of its alarms was really set. Nil before that, and again once its times
    /// change. Optional, so mornings saved before it existed still load.
    var armedAt: Date?
    /// The time zone its times were worked out in: seconds from UTC at `start`. Nil for a test run,
    /// which is a fixed number of seconds away in any time zone, and in older saved data.
    var utcOffset: Int?

    /// The first alarm that could ring, or nil when none was set in time. Later than `start` when
    /// the alarms were set (or switched on) in the middle of the window.
    var firstRing: Date? {
        armedAt.flatMap { armedAt in fireDates.first { $0 > armedAt } }
    }

    /// Minutes after `start` at which the alarms ring, and the window's length, for the timeline.
    var alarmOffsets: [Int] { fireDates.map { Int(($0.timeIntervalSince(start) / 60).rounded()) } }
    var windowMinutes: Int { Int((deadline.timeIntervalSince(start) / 60).rounded()) }

    /// The whole window this much later. Its alarms count as set all along: the sync that follows
    /// a move only changes their times.
    func moved(byMinutes minutes: Int) -> Morning {
        let seconds = Double(minutes) * 60
        return Morning(id: id, start: start.addingTimeInterval(seconds), deadline: deadline.addingTimeInterval(seconds),
                       fireDates: fireDates.map { $0.addingTimeInterval(seconds) }, isTest: isTest,
                       armedAt: armedAt, utcOffset: utcOffset)
    }

    /// Every alarm of the chain, first to last.
    var alarms: [PlannedAlarm] {
        fireDates.enumerated().map { index, date in
            PlannedAlarm(morningID: id, fireDate: date, deadline: deadline, index: index, total: fireDates.count)
        }
    }

    /// By window, not only by day: one day can have two.
    func owns(_ alarm: PlannedAlarm) -> Bool {
        alarm.morningID == id && alarm.deadline == deadline
    }

    static func key(for day: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func testRun(startingIn seconds: TimeInterval = 60, now: Date = .now) -> Morning {
        let first = now.addingTimeInterval(seconds)
        let dates = [first, first.addingTimeInterval(60), first.addingTimeInterval(120)]
        return Morning(id: "test-\(Int(now.timeIntervalSince1970))",
                       start: first, deadline: dates[2], fireDates: dates, isTest: true)
    }
}

/// Where a test run is, for the Alarm tab's test card.
nonisolated enum TestRunStatus: Equatable {
    /// Scheduled: the first alarm rings at this time.
    case waiting(firstAlarm: Date)
    /// The alarms are ringing, until the last one at this time.
    case ringing(lastAlarm: Date)

    /// Nil when there's nothing to show: not a test, no alarms scheduled for it, already solved,
    /// or past its last alarm.
    init?(_ morning: Morning, hasAlarms: Bool, isCheckedIn: Bool, now: Date) {
        guard morning.isTest, hasAlarms, !isCheckedIn, now < morning.deadline else { return nil }
        self = now < morning.start ? .waiting(firstAlarm: morning.start) : .ringing(lastAlarm: morning.deadline)
    }
}

/// One alarm the app wants AlarmKit to ring.
nonisolated struct PlannedAlarm: Codable, Hashable {
    let morningID: String
    let fireDate: Date
    let deadline: Date
    let index: Int   // position in the morning's chain, 0-based
    let total: Int

    var isFirst: Bool { index == 0 }
    var isDeadline: Bool { index == total - 1 }
    var minutesToDeadline: Int { max(0, Int((deadline.timeIntervalSince(fireDate) / 60).rounded())) }
    /// Used to tell whether an alarm already scheduled still matches the plan.
    var key: String { "\(morningID)|\(Int(fireDate.timeIntervalSince1970))|\(index)/\(total)" }
}

nonisolated struct ScheduledAlarm: Codable, Hashable {
    let alarmID: UUID
    let planned: PlannedAlarm
    /// Seconds from UTC when it rings, for an alarm that follows the phone's clock ("07:00,
    /// wherever I am"). Nil for one set for a fixed moment.
    var utcOffset: Int?
}

// MARK: - Check-ins (proof the user got up)

nonisolated struct CheckIn: Codable, Hashable, Identifiable {
    let morningID: String
    /// When the check was solved. The deadline, when it never was.
    let at: Date
    let deadline: Date
    let isTest: Bool
    /// When the window began: its first alarm, or the check-in if that was earlier. Optional, so
    /// older check-ins still load.
    private var start: Date?
    /// The morning's time zone, in seconds from UTC. Optional too.
    private var utcOffset: Int?
    /// True when the check was never solved. Optional too.
    private var missed: Bool?

    /// The morning's check was solved at `date`.
    init(_ morning: Morning, at date: Date) {
        morningID = morning.id
        at = date
        deadline = morning.deadline
        isTest = morning.isTest
        start = min(morning.start, date)
        utcOffset = morning.utcOffset
    }

    /// The record of a morning whose alarms rang and whose check nobody solved.
    static func missed(_ morning: Morning) -> CheckIn {
        var checkIn = CheckIn(morning, at: morning.deadline)
        checkIn.missed = true
        // It answers for those alarms only. The same time further west, on the same date, still
        // rings: the user isn't known to be up.
        checkIn.utcOffset = nil
        return checkIn
    }

    var wasMissed: Bool { missed ?? false }

    /// One per wake-up window. A day can have a second one, when the plan was changed to ring
    /// again later that day.
    var id: String { "\(morningID)|\(Int(deadline.timeIntervalSince1970))" }

    /// Whether this check-in answers for `morning`: the same day, and a window that overlaps the
    /// one it was made in. One that begins after that one's deadline is a new alarm and must ring.
    /// One that was over before it began needs a check-in of its own, or was missed.
    ///
    /// Before and after on the clock, not in time: after a flight west the same 07:00 comes once more.
    func covers(_ morning: Morning) -> Bool {
        guard morningID == morning.id else { return false }
        var delay: TimeInterval = 0
        if let utcOffset, let there = morning.utcOffset { delay = TimeInterval(there - utcOffset) }
        return morning.start.addingTimeInterval(delay) <= deadline
            && (start ?? .distantPast) <= morning.deadline.addingTimeInterval(delay)
    }

    var wasOnTime: Bool { !wasMissed && at <= deadline }
    /// Positive = minutes before the deadline, negative = minutes late.
    var minutesBeforeDeadline: Int { Int(deadline.timeIntervalSince(at) / 60) }
}

nonisolated extension Dictionary where Key == String, Value == CheckIn {
    func covers(_ morning: Morning) -> Bool {
        values.contains { $0.covers(morning) }
    }

    /// Whether the morning's check was really solved, not recorded as missed.
    func solves(_ morning: Morning) -> Bool {
        values.contains { !$0.wasMissed && $0.covers(morning) }
    }

    /// The check-ins worth keeping: two years of them, so the streak has room to grow.
    func recent(at now: Date) -> [String: CheckIn] {
        let cutoff = now.addingTimeInterval(-2 * 365 * 24 * 60 * 60)
        return filter { $0.value.at > cutoff }
    }

    /// Real check-ins, newest first, with the missed mornings. Test runs don't count. One check can
    /// answer for two windows of a day: the later one comes first.
    var history: [CheckIn] {
        values.filter { !$0.isTest }.sorted { ($0.at, $0.deadline) > ($1.at, $1.deadline) }
    }

    /// The most recent days in a row on which every check-in was before the deadline.
    var onTimeStreak: Int {
        Set(history.prefix(while: \.wasOnTime).map(\.morningID))
            .subtracting(history.first { !$0.wasOnTime }.map { [$0.morningID] } ?? [])
            .count
    }
}

// MARK: - Data passed to the alarm's Live Activity

nonisolated struct WakeMetadata: AlarmMetadata {
    let morningID: String
}

/// Runs an async job one pass at a time. A call made while a pass is running doesn't start a
/// second copy: it asks for one more pass and waits for it. So every caller returns only after
/// a pass that saw its request, which matters when iOS suspends the app right after an intent.
@MainActor
final class SerialJob {
    private(set) var isRunning = false
    private var needsAnotherPass = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func run(_ pass: @MainActor () async -> Void) async {
        if isRunning {
            needsAnotherPass = true
            await withCheckedContinuation { waiters.append($0) }
            return
        }
        isRunning = true
        repeat {
            needsAnotherPass = false
            await pass()
        } while needsAnotherPass
        isRunning = false
        let done = waiters
        waiters = []
        done.forEach { $0.resume() }
    }
}
