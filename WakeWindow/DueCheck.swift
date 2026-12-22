import Foundation

/// Works out which morning needs the wake-up check. Pure functions, so they can be tested.
nonisolated enum DueCheck {
    /// Early risers can cancel the chain this long before its first alarm.
    static let earlyOpening: TimeInterval = 30 * 60

    /// The check that belongs on screen, given the one that's there now (`open`).
    /// - Parameter replacingSolved: Whether a solved check ("You're up!") gives way to the next one.
    ///   It does when the user comes back to the app or another alarm rings, not out of the blue.
    static func next(open: Morning?, replacingSolved: Bool, in mornings: [String: Morning],
                     checkIns: [String: CheckIn], now: Date) -> Morning? {
        let due = morning(in: mornings, checkIns: checkIns, now: now)
        guard let open else { return due }
        if checkIns.covers(open) { return replacingSolved ? due ?? open : open }
        // Closed when it was left open until its hour of late check-in was over (too late to solve
        // it), or when its alarms moved to later (too early).
        return current(open, in: mornings, checkIns: checkIns, now: now) ?? due
    }

    /// The open check's morning with the times it has now: the banner's buttons can move it while
    /// its check is open. Nil when there's nothing to solve for it any more, or not yet.
    static func current(_ open: Morning, in mornings: [String: Morning],
                        checkIns: [String: CheckIn], now: Date) -> Morning? {
        let current = mornings.values.first { $0.id == open.id && $0.deadline == open.deadline } ?? mornings[open.id]
        return current.flatMap { isDue($0, checkIns: checkIns, now: now) ? $0 : nil }
    }

    /// The morning that still needs a check-in, if we're inside its window.
    static func morning(in mornings: [String: Morning], checkIns: [String: CheckIn], now: Date) -> Morning? {
        mornings.values
            .filter { isDue($0, checkIns: checkIns, now: now) }
            .min { $0.start < $1.start }
    }

    static func isDue(_ morning: Morning, checkIns: [String: CheckIn], now: Date) -> Bool {
        guard let opening = opening(of: morning), !checkIns.covers(morning) else { return false }
        return now >= opening && now <= morning.deadline.addingTimeInterval(AlarmSync.lateCheckIn)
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
