import Foundation

/// Works out which morning needs the wake-up check. Pure functions, so they can be tested.
nonisolated enum DueCheck {
    /// Early risers can cancel the chain this long before its first alarm.
    static let earlyOpening: TimeInterval = 30 * 60

    /// The morning that still needs a check-in, if we're inside its window.
    static func morning(in mornings: [String: Morning], checkIns: [String: CheckIn], now: Date) -> Morning? {
        mornings.values
            .filter { morning in
                guard let opening = opening(of: morning), !checkIns.covers(morning) else { return false }
                return now >= opening && now <= morning.deadline.addingTimeInterval(AlarmSync.lateCheckIn)
            }
            .min { $0.start < $1.start }
    }

    /// When the check opens: 30 minutes before the first alarm, for an alarm that was already set
    /// by then. Otherwise with the first ring: someone who sets an alarm for ten minutes from now
    /// is awake, and wants it to ring. Nil without alarms, since nothing has to be stopped.
    static func opening(of morning: Morning) -> Date? {
        guard let armedAt = morning.armedAt else { return nil }
        let early = morning.start.addingTimeInterval(-earlyOpening)
        return !morning.isTest && armedAt <= early ? early : morning.firstRing
    }
}
