import Foundation

/// Works out what a sync should do, without touching AlarmKit: which mornings matter now, and
/// which alarms to add and cancel. Pure functions, so they can be tested. `WakeModel.performSync`
/// carries the result out.
nonisolated enum AlarmSync {
    /// An alarm AlarmKit has right now, reduced to what a sync needs to know.
    struct LiveAlarm: Equatable {
        let id: UUID
        let isAlerting: Bool
    }

    /// How AlarmKit's alarms have to change.
    struct Changes: Equatable {
        /// Alarms that stay: they match the plan, or are ringing right now.
        var kept: [ScheduledAlarm]
        /// Alarms that no longer match the plan, and ones this app doesn't know about (for
        /// example after reinstalling).
        var cancel: [UUID]
        /// Alarms that are missing, soonest first.
        var add: [PlannedAlarm]
    }

    /// How long after its deadline a morning can still be checked in for.
    static let lateCheckIn: TimeInterval = 60 * 60
    /// An alarm due sooner than this isn't worth scheduling: it could be over before it's set.
    static let shortestNotice: TimeInterval = 5
    /// An alarm still set this long after its time is about to ring, not outdated.
    static let ringingSlack: TimeInterval = 60

    /// The mornings that matter: the next `limit` from the plan (one of them may have ended less
    /// than an hour ago, so a late check-in still counts) and any test run. One-day moves are
    /// applied here, so a moved morning's alarms differ and get rescheduled.
    static func mornings(plan: WakePlan, shifts: [String: Int], stored: [String: Morning], limit: Int,
                         now: Date, calendar: Calendar = .current) -> [String: Morning] {
        var relevant: [String: Morning] = [:]
        for morning in plan.mornings(endingAfter: now.addingTimeInterval(-lateCheckIn), limit: limit,
                                     shifts: shifts, calendar: calendar) {
            relevant[morning.id] = morning
        }
        for morning in stored.values where morning.isTest && morning.deadline.addingTimeInterval(lateCheckIn) > now {
            relevant[morning.id] = morning
        }
        return relevant
    }

    /// Compares the alarms `mornings` need with the ones AlarmKit has.
    static func changes(mornings: [String: Morning], checkIns: [String: CheckIn], scheduled: [ScheduledAlarm],
                        live: [LiveAlarm], now: Date) -> Changes {
        // Every alarm that may still ring. An alarm that's due any second belongs here too, or
        // opening the app right before it would cancel it.
        var desired: [String: PlannedAlarm] = [:]
        for morning in mornings.values where checkIns[morning.id] == nil {
            for planned in morning.alarms where planned.fireDate > now.addingTimeInterval(-ringingSlack) {
                desired[planned.key] = planned
            }
        }

        let liveIDs = Set(live.map(\.id))
        let alertingIDs = Set(live.filter(\.isAlerting).map(\.id))
        // The others already rang or were stopped.
        let current = scheduled.filter { liveIDs.contains($0.alarmID) }
        // Never cancel the alarm that's ringing right now.
        let kept = current.filter { desired[$0.planned.key] != nil || alertingIDs.contains($0.alarmID) }

        let keptIDs = Set(kept.map(\.alarmID))
        let cancel = live.filter { !keptIDs.contains($0.id) && !$0.isAlerting }.map(\.id)

        let keptKeys = Set(kept.map(\.planned.key))
        let add = desired.values
            .filter { !keptKeys.contains($0.key) && $0.fireDate > now.addingTimeInterval(shortestNotice) }
            .sorted { $0.fireDate < $1.fireDate }
        return Changes(kept: kept, cancel: cancel, add: add)
    }
}
