import Foundation

/// Works out which morning needs the wake-up check. Pure functions, so they can be tested.
nonisolated enum DueCheck {
    /// Early risers can cancel the chain this long before its first alarm.
    static let earlyOpening: TimeInterval = 30 * 60

    /// The morning that still needs a check-in, if we're inside its window: from 30 minutes
    /// before the first alarm (a test run: from its first alarm) until 1 hour after the deadline.
    static func morning(in mornings: [String: Morning], checkIns: [String: CheckIn], now: Date) -> Morning? {
        mornings.values
            .filter { morning in
                checkIns[morning.id] == nil
                    && now >= opening(of: morning)
                    && now <= morning.deadline.addingTimeInterval(AlarmSync.lateCheckIn)
            }
            .min { $0.start < $1.start }
    }

    private static func opening(of morning: Morning) -> Date {
        morning.isTest ? morning.start : morning.start.addingTimeInterval(-earlyOpening)
    }
}
