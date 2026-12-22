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
        /// Alarms that no longer match the plan or would ring on the wrong day, and ones this app
        /// doesn't know about (for example after reinstalling).
        var cancel: [UUID]
        /// Alarms that are missing, soonest first. Also ones in `kept` that were set for a fixed
        /// moment and can follow the clock by now: the new one replaces the old.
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
    /// How far ahead an alarm can follow the clock. AlarmKit takes only an hour and a minute for
    /// those and rings at the next one, so it has to be today's or tomorrow's.
    static let clockRange: ClosedRange<TimeInterval> = 60...(23 * 60 * 60)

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
    /// on the same day has a key of its own, with its deadline: there can be several.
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
        // The latest first, so that each finds the later window that's there before it.
        let underway = stored.values.filter { isUnderway($0, checkIns: checkIns, now: now) }
            .sorted { $0.start > $1.start }
        for morning in underway {
            if let next = relevant[morning.id], next.start > morning.deadline {
                // There's a later window on the same day. Both ring.
                relevant["\(morning.id)|\(Int(morning.deadline.timeIntervalSince1970))"] = morning
            } else {
                relevant[morning.id] = morning
            }
        }
        for morning in stored.values where morning.isTest && morning.deadline.addingTimeInterval(lateCheckIn) > now {
            relevant[morning.id] = morning
        }
        return relevant
    }

    /// The mornings to record as missed: their alarms rang, and their hour of late check-in ended
    /// without a check-in. A morning that never had an alarm (switched off, alarms not allowed, the
    /// app not opened for days) isn't one.
    static func missed(stored: [String: Morning], checkIns: [String: CheckIn], now: Date) -> [CheckIn] {
        stored.values
            .filter { morning in
                !morning.isTest && morning.firstRing != nil && !checkIns.covers(morning)
                    && now > morning.deadline.addingTimeInterval(lateCheckIn)
            }
            .map(CheckIn.missed)
    }

    // MARK: - Time zones

    /// Whether an alarm can be set as a time on the clock, so that it still rings at 07:00 when
    /// the phone wakes up in another time zone. Otherwise it's set for a fixed moment.
    static func canFollowClock(_ fireDate: Date, now: Date, calendar: Calendar = .current) -> Bool {
        // Not on a whole minute (a test run), or an hour the clocks go through twice: a fixed moment.
        clockRange.contains(fireDate.timeIntervalSince(now))
            && nextOnClock(fireDate, after: now, calendar: calendar) == fireDate
    }

    /// Whether the alarm rings when it's planned to. One that follows the clock rings the next time
    /// the clock shows its time. After a flight west that can be a day early: 07:00 on the 23rd,
    /// set in Sydney, rings on the 22nd in Los Angeles. One that's due already is on time.
    static func ringsOnTime(_ alarm: ScheduledAlarm, now: Date, calendar: Calendar = .current) -> Bool {
        let fireDate = alarm.planned.fireDate
        return alarm.utcOffset == nil || fireDate <= now
            || nextOnClock(fireDate, after: now, calendar: calendar) == fireDate
    }

    /// The next moment after `now` at which the clock shows the hour and minute of `date`.
    private static func nextOnClock(_ date: Date, after now: Date, calendar: Calendar) -> Date? {
        let time = calendar.dateComponents([.hour, .minute], from: date)
        let clockTime = DateComponents(hour: time.hour, minute: time.minute, second: 0)
        return calendar.nextDate(after: now, matching: clockTime, matchingPolicy: .nextTime)
    }

    /// What was saved in another time zone, at the same times on this one's clock. That's when the
    /// alarms that follow the clock ring now. The others don't move, so the next sync replaces them.
    /// A morning that's checked in for is over and stays where it was.
    ///
    /// Flying east, the clock can jump over alarms: 07:00 in Kyiv is past in Dubai two hours early.
    /// `live` tells which ones never rang, and the morning counts as armed only after those.
    ///
    /// Alarms set for a fixed moment don't follow: 07:00 in Kyiv rings at 09:00 in Dubai. Their
    /// morning stays with them, or it would be over before it rings. A sync before that replaces
    /// both from the plan. Flying west the morning does move, since they ring too early there.
    static func relocated(mornings: [String: Morning], scheduled: [ScheduledAlarm], checkIns: [String: CheckIn],
                          live: [LiveAlarm], to timeZone: TimeZone,
                          now: Date) -> (mornings: [String: Morning], scheduled: [ScheduledAlarm]) {
        /// How much later 07:00 is here than where the offset is from.
        func delay(of date: Date, from offset: Int) -> (seconds: TimeInterval, offset: Int) {
            let guess = date.addingTimeInterval(Double(offset - timeZone.secondsFromGMT(for: date)))
            let new = timeZone.secondsFromGMT(for: guess)
            return (Double(offset - new), new)
        }
        let waitingIDs = Set(live.filter { !$0.isAlerting }.map(\.id))
        let waiting = scheduled.filter { waitingIDs.contains($0.alarmID) }.map(\.planned)

        let newMornings = mornings.mapValues { morning in
            guard let offset = morning.utcOffset, !checkIns.covers(morning) else { return morning }
            let delay = delay(of: morning.start, from: offset)
            guard delay.seconds != 0 else { return morning }
            // Alarms set for a fixed moment ring at the old time, which is later than here.
            let followsClock = scheduled.contains { $0.utcOffset == offset && morning.owns($0.planned) }
            if delay.seconds < 0, morning.armedAt != nil, !followsClock { return morning }
            var moved = Morning(id: morning.id, start: morning.start.addingTimeInterval(delay.seconds),
                                deadline: morning.deadline.addingTimeInterval(delay.seconds),
                                fireDates: morning.fireDates.map { $0.addingTimeInterval(delay.seconds) },
                                isTest: morning.isTest, armedAt: morning.armedAt, utcOffset: delay.offset)
            let waitingIndexes = Set(waiting.filter(morning.owns).map(\.index))
            let skipped = moved.alarms.prefix {
                $0.fireDate < now.addingTimeInterval(-ringingSlack) && waitingIndexes.contains($0.index)
            }
            if let last = skipped.last { moved.armedAt = last.fireDate }
            return moved
        }
        let newScheduled = scheduled.map { alarm in
            guard let offset = alarm.utcOffset else { return alarm }
            let planned = alarm.planned
            let delay = delay(of: planned.fireDate, from: offset)
            guard delay.seconds != 0 else { return alarm }
            return ScheduledAlarm(alarmID: alarm.alarmID,
                                  planned: PlannedAlarm(morningID: planned.morningID,
                                                        fireDate: planned.fireDate.addingTimeInterval(delay.seconds),
                                                        deadline: planned.deadline.addingTimeInterval(delay.seconds),
                                                        index: planned.index, total: planned.total),
                                  utcOffset: delay.offset)
        }
        return (newMornings, newScheduled)
    }

    // MARK: - Alarms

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

    /// Alarms are no longer allowed for the app, which removes them. What becomes of the mornings,
    /// and the ones to record as missed: those that are over and are known to have rung. For the
    /// others nobody knows whether the permission or the alarm went first.
    static func withoutPermission(mornings: [String: Morning], scheduled: [ScheduledAlarm], checkIns: [String: CheckIn],
                                  now: Date) -> (mornings: [String: Morning], missed: [CheckIn]) {
        let keys = Set(scheduled.map(\.planned.key))
        // A sync drops an alarm's record once it's gone from AlarmKit. The first sync without
        // permission drops them all, and leaves only a morning that's underway armed.
        let rang = mornings.filter { _, morning in
            morning.alarms.first { $0.fireDate == morning.firstRing }.map { !keys.contains($0.key) } ?? false
        }
        return (disarmed(mornings, checkIns: checkIns, now: now), missed(stored: rang, checkIns: checkIns, now: now))
    }

    /// The mornings ahead have no alarms now, and there's no check to solve or miss for the ones
    /// that are over. One that's underway did ring.
    private static func disarmed(_ mornings: [String: Morning], checkIns: [String: CheckIn], now: Date) -> [String: Morning] {
        mornings.mapValues { morning in
            guard !isUnderway(morning, checkIns: checkIns, now: now) else { return morning }
            var morning = morning
            morning.armedAt = nil
            return morning
        }
    }

    /// Compares the alarms `mornings` need with the ones AlarmKit has.
    static func changes(mornings: [String: Morning], checkIns: [String: CheckIn], scheduled: [ScheduledAlarm],
                        live: [LiveAlarm], now: Date, calendar: Calendar = .current) -> Changes {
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
        let kept = current.filter { alarm in
            alertingIDs.contains(alarm.alarmID)
                || (desired[alarm.planned.key] != nil && ringsOnTime(alarm, now: now, calendar: calendar))
        }

        let keptIDs = Set(kept.map(\.alarmID))
        let cancel = live.filter { !keptIDs.contains($0.id) && !$0.isAlerting }.map(\.id)

        let keptByKey = Dictionary(kept.map { ($0.planned.key, $0) }, uniquingKeysWith: { first, _ in first })
        let add = desired.values
            .filter { planned in
                guard let kept = keptByKey[planned.key] else {
                    return planned.fireDate > now.addingTimeInterval(shortestNotice)
                }
                return kept.utcOffset == nil && canFollowClock(planned.fireDate, now: now, calendar: calendar)
            }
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

    /// The ringing alarms to stop because a later one rings by now. An alarm nobody touches keeps
    /// ringing, and AlarmKit doesn't let the next one take over: the "deadline" alarm would wait
    /// silently behind the first.
    static func superseded(scheduled: [ScheduledAlarm], alerting: Set<UUID>) -> [UUID] {
        scheduled.filter { alerting.contains($0.alarmID) }
            .sorted { $0.planned.fireDate < $1.planned.fireDate }
            .dropLast()
            .map(\.alarmID)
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
