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
    func mornings(endingAfter date: Date, limit: Int, calendar: Calendar = .current) -> [Morning] {
        guard isEnabled, problem == nil else { return [] }
        var result: [Morning] = []
        let firstDay = calendar.startOfDay(for: date)
        for dayOffset in 0..<15 where result.count < limit {
            guard let day = calendar.date(byAdding: .day, value: dayOffset, to: firstDay),
                  weekdays.contains(calendar.component(.weekday, from: day)),
                  let start = calendar.date(bySettingHour: wakeHour, minute: wakeMinute, second: 0, of: day),
                  let deadline = calendar.date(byAdding: .minute, value: windowMinutes, to: start),
                  deadline > date
            else { continue }
            let fireDates = alarmOffsets.compactMap { calendar.date(byAdding: .minute, value: $0, to: start) }
            result.append(Morning(id: Morning.key(for: day, calendar: calendar),
                                  start: start, deadline: deadline, fireDates: fireDates, isTest: false))
        }
        return result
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
}

// MARK: - Check-ins (proof the user got up)

nonisolated struct CheckIn: Codable, Hashable, Identifiable {
    let morningID: String
    let at: Date
    let deadline: Date
    let isTest: Bool

    var id: String { morningID }
    var wasOnTime: Bool { at <= deadline }
    /// Positive = minutes before the deadline, negative = minutes late.
    var minutesBeforeDeadline: Int { Int(deadline.timeIntervalSince(at) / 60) }
}

// MARK: - Data passed to the alarm's Live Activity

nonisolated struct WakeMetadata: AlarmMetadata {
    let morningID: String
}

// MARK: - Simple persistence

nonisolated enum Storage {
    static func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func save<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

nonisolated enum SharedKeys {
    /// Set by the "I'm up" button on the alarm so the app knows to show the wake-up check.
    static let imUpTappedAt = "imUpTappedAt"
}
