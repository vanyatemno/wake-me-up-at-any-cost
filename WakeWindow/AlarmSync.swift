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

    /// A morning for which AlarmKit has fewer alarms than it should.
    struct Shortfall: Equatable {
        let set: Int
        let expected: Int
    }

    /// How long after its deadline a morning can still be checked in for.
    static let lateCheckIn: TimeInterval = 60 * 60
    /// An alarm due sooner than this isn't worth scheduling: it could be over before it's set.
    static let shortestNotice: TimeInterval = 5
    /// An alarm still set this long after its time is about to ring, not outdated.
    static let ringingSlack: TimeInterval = 60

    /// A real morning whose alarms have begun to ring and that still waits for its check.
    static func isUnderway(_ morning: Morning, checkIns: [String: CheckIn], now: Date) -> Bool {
        guard !morning.isTest, let firstRing = morning.firstRing, !checkIns.covers(morning) else { return false }
        return now >= firstRing && now <= morning.deadline.addingTimeInterval(lateCheckIn)
    }

    /// The mornings that matter: the next `limit` from the plan (one of them may have ended less
    /// than an hour ago, so a late check-in still counts) and any test run. One-day moves are
    /// applied here, so a moved morning's alarms differ and get rescheduled.
    ///
    /// A morning that's underway keeps its own times, whatever the plan says by now: only the
    /// check stops its alarms, not switching them off or picking another time in bed.
    ///
    /// The result is keyed by morning id, the day. A morning that's underway next to a later window
    /// on the same day has a key of its own.
    static func mornings(plan: WakePlan, shifts: [String: Int], stored: [String: Morning],
                         checkIns: [String: CheckIn], limit: Int,
                         now: Date, calendar: Calendar = .current) -> [String: Morning] {
        var relevant: [String: Morning] = [:]
        for morning in plan.mornings(endingAfter: now.addingTimeInterval(-lateCheckIn), limit: limit,
                                     shifts: shifts, calendar: calendar) {
            var morning = morning
            if let known = stored[morning.id], known.start == morning.start, known.deadline == morning.deadline {
                morning.armedAt = known.armedAt
            }
            relevant[morning.id] = morning
        }
        for morning in stored.values where isUnderway(morning, checkIns: checkIns, now: now) {
            if let next = relevant[morning.id], next.start > morning.deadline {
                // The plan now has a later window for the same day. Both ring.
                relevant[morning.id + "|underway"] = morning
            } else {
                relevant[morning.id] = morning
            }
        }
        for morning in stored.values where morning.isTest && morning.deadline.addingTimeInterval(lateCheckIn) > now {
            relevant[morning.id] = morning
        }
        return relevant
    }

    /// Marks the mornings that have alarms set as armed, from `now` unless they already were.
    static func armed(_ mornings: [String: Morning], scheduled: [ScheduledAlarm], now: Date) -> [String: Morning] {
        mornings.mapValues { morning in
            guard morning.armedAt == nil, scheduled.contains(where: { morning.owns($0.planned) }) else { return morning }
            var morning = morning
            morning.armedAt = now
            return morning
        }
    }

    /// Mornings saved by a version of the app that didn't note when their alarms were set. If they
    /// have alarms, those were set before the update. Mornings that are over stay as they are:
    /// nobody knows any more whether they were missed.
    static func armedBeforeUpdate(_ mornings: [String: Morning], scheduled: [ScheduledAlarm], now: Date) -> [String: Morning] {
        let armed = armed(mornings, scheduled: scheduled, now: .distantPast)
        return mornings.merging(armed) { old, new in
            new.deadline.addingTimeInterval(lateCheckIn) >= now ? new : old
        }
    }

    /// Compares the alarms `mornings` need with the ones AlarmKit has.
    static func changes(mornings: [String: Morning], checkIns: [String: CheckIn], scheduled: [ScheduledAlarm],
                        live: [LiveAlarm], now: Date) -> Changes {
        // Every alarm that may still ring. An alarm that's due any second belongs here too, or
        // opening the app right before it would cancel it.
        var desired: [String: PlannedAlarm] = [:]
        for morning in mornings.values where !checkIns.covers(morning) {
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

    /// The mornings that still miss alarms after a sync, by id. Only alarms there was time to set
    /// count, so switching the alarms on in the middle of the window isn't a shortfall.
    static func shortfalls(mornings: [String: Morning], checkIns: [String: CheckIn],
                           scheduled: [ScheduledAlarm], now: Date) -> [String: Shortfall] {
        let keys = Set(scheduled.map(\.planned.key))
        return mornings.compactMapValues { morning in
            guard !checkIns.covers(morning) else { return nil }
            let expected = morning.alarms.filter { $0.fireDate > now.addingTimeInterval(shortestNotice) }
            let set = expected.filter { keys.contains($0.key) }
            return set.count < expected.count ? Shortfall(set: set.count, expected: expected.count) : nil
        }
    }

    /// Carries `changes` out. The new alarms are set before the old ones are cancelled: if iOS
    /// suspends the app halfway, there are alarms too many until the next sync, not too few.
    /// When AlarmKit has no room for both (`isFull`), the old ones go first after all.
    /// Returns the alarms that couldn't be set, with the reason.
    @MainActor
    static func carryOut(_ changes: Changes,
                         add: (PlannedAlarm) async throws -> Void,
                         cancel: (UUID) -> Void,
                         isFull: (any Error) -> Bool) async -> [(alarm: PlannedAlarm, error: any Error)] {
        var outdated = changes.cancel
        func cancelOutdated() {
            outdated.forEach(cancel)
            outdated = []
        }

        var failed: [(alarm: PlannedAlarm, error: any Error)] = []
        for planned in changes.add {
            do {
                do {
                    try await add(planned)
                } catch where isFull(error) && !outdated.isEmpty {
                    cancelOutdated()
                    try await add(planned)
                }
            } catch {
                failed.append((planned, error))
            }
        }
        cancelOutdated()
        return failed
    }
}
