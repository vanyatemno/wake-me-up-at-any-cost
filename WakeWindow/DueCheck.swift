import Foundation

/// Works out which morning needs the wake-up check. Pure functions, so they can be tested.
nonisolated enum DueCheck {
    /// Early risers can cancel the chain this long before its first alarm.
    static let earlyOpening: TimeInterval = 30 * 60

    /// The check that belongs on screen, given the one that's there now (`open`).
    /// - Parameter postponedID: The morning whose check was put off with "Not now". It isn't due,
    ///   but doesn't keep another one from opening.
    /// - Parameter replacingSolved: Whether a solved check ("You're up!") gives way to the next one.
    ///   It does when the user comes back to the app or another alarm rings, not out of the blue.
    static func next(open: Morning?, postponedID: String? = nil, replacingSolved: Bool, in mornings: [String: Morning],
                     checkIns: [String: CheckIn], now: Date) -> Morning? {
        let due = morning(in: mornings.filter { $0.value.id != postponedID }, checkIns: checkIns, now: now)
        guard let open else { return due }
        if checkIns.solves(open) { return replacingSolved ? due ?? open : open }
        // Closed when it was left open until its hour of late check-in was over (too late to solve
        // it), or when its alarms moved to later (too early).
        guard let current = current(open, in: mornings, checkIns: checkIns, now: now) else { return due }
        // A test run doesn't keep a real morning's check away.
        if current.isTest, let due, !due.isTest { return due }
        return current
    }

    /// The open check's morning with the times it has now: the banner's buttons can move it while
    /// its check is open. Nil when there's nothing to solve for it any more, or not yet.
    static func current(_ open: Morning, in mornings: [String: Morning],
                        checkIns: [String: CheckIn], now: Date) -> Morning? {
        let current = mornings.values.first { $0.id == open.id && $0.deadline == open.deadline } ?? mornings[open.id]
        return current.flatMap { isDue($0, checkIns: checkIns, now: now) ? $0 : nil }
    }

    /// Whether `next` is the check that's open with new times, so its progress stays. Once the time
    /// for `open` is over, the same day means a later window, with a check of its own.
    static func continues(_ open: Morning, as next: Morning, checkIns: [String: CheckIn], now: Date) -> Bool {
        next.id == open.id && !checkIns.solves(open)
            && now <= open.deadline.addingTimeInterval(AlarmSync.lateCheckIn)
    }

    /// The windows that solving the check for `morning` answers for: its own, and any earlier one of
    /// that day still waiting for its check. The user is up now, if late for those, and isn't asked
    /// again. A later window still has to ring.
    static func answered(by morning: Morning, in mornings: [String: Morning],
                         checkIns: [String: CheckIn], now: Date) -> [Morning] {
        [morning] + mornings.values.filter {
            $0.id == morning.id && $0.deadline < morning.start
                && AlarmSync.isUnderway($0, checkIns: checkIns, now: now)
        }
    }

    /// The morning that still needs a check-in, if we're inside its window. When there are several,
    /// a real one goes before a test run, then the one that rang last: that's what's ringing now.
    static func morning(in mornings: [String: Morning], checkIns: [String: CheckIn], now: Date) -> Morning? {
        latest(of: mornings.values.filter { isDue($0, checkIns: checkIns, now: now) }, now: now)
    }

    static func latest(of mornings: [Morning], now: Date) -> Morning? {
        func rank(_ morning: Morning) -> (Int, Date) {
            (morning.isTest ? 0 : 1, morning.fireDates.last { $0 <= now } ?? .distantPast)
        }
        return mornings.max { rank($0) < rank($1) }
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
