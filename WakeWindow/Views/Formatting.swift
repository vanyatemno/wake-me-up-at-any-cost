import SwiftUI

// Small text helpers the screens share, so every screen writes times and days the same way.

nonisolated extension Date {
    /// "07:00" or "7:00 AM", in the user's clock style.
    var timeText: String {
        formatted(date: .omitted, time: .shortened)
    }

    /// "Today", "Tomorrow" or the weekday: "Monday".
    var relativeDayText: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(self) { return "Today" }
        if calendar.isDateInTomorrow(self) { return "Tomorrow" }
        return formatted(.dateTime.weekday(.wide))
    }

    /// "this morning", "tomorrow" or "Monday", for sentences like "Move tomorrow's alarm".
    var possessiveDayText: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(self) { return "this morning's" }
        if calendar.isDateInTomorrow(self) { return "tomorrow's" }
        return formatted(.dateTime.weekday(.wide)) + "'s"
    }
}

extension CheckIn {
    /// Green on time, orange late, red missed.
    var tint: Color {
        wasMissed ? Theme.warning : (wasOnTime ? Theme.history : Theme.alarm)
    }

    /// Drawn on a circle in `tint`.
    var symbol: String {
        wasMissed ? "xmark" : (wasOnTime ? "checkmark" : "exclamationmark")
    }

    var resultText: String {
        wasMissed ? "Missed" : (wasOnTime ? "On time" : "Late")
    }
}

nonisolated extension AlarmSync.Shortfall {
    /// "Only 5 of 7 alarms could be set"
    var text: String {
        if set == 0 { return expected == 1 ? "The alarm couldn't be set" : "None of the \(expected) alarms could be set" }
        return "Only \(set) of \(expected) alarms could be set"
    }
}

nonisolated extension WakePlan {
    /// The plan's first alarm, as a time on today's date. For showing and editing the plan's
    /// times; the real mornings come from `mornings(endingAfter:…)`.
    var startToday: Date {
        Calendar.current.date(bySettingHour: wakeHour, minute: wakeMinute, second: 0, of: .now) ?? .now
    }

    /// The plan's "must be up by", the window's length after `startToday`.
    var deadlineToday: Date {
        startToday.addingTimeInterval(Double(windowMinutes) * 60)
    }

    /// What's wrong with the plan and what that means for the alarms, or nil when it's fine.
    /// `ringing` is the plan that rings meanwhile.
    func notice(ringing: WakePlan) -> String? {
        guard let problem else { return nil }
        guard isEnabled else { return problem }
        if ringing.problem != nil { return "\(problem) Nothing will ring until then." }
        return "\(problem) Until then, your last alarms stay set: \(ringing.startToday.timeText) to \(ringing.deadlineToday.timeText), every \(ringing.intervalMinutes) min."
    }

    /// "Weekdays", "Every day", "Weekends", or how many days.
    var daysText: String {
        switch weekdays {
        case Set(1...7): "Every day"
        case [2, 3, 4, 5, 6]: "Weekdays"
        case [1, 7]: "Weekends"
        case []: "No days"
        default: weekdays.count == 1 ? "1 day" : "\(weekdays.count) days"
        }
    }
}
