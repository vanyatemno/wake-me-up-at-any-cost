import Foundation
import SwiftUI
import AlarmKit

/// Keeps the user's plan, turns it into real AlarmKit alarms, and tracks wake-up check-ins.
@MainActor
@Observable
final class WakeModel {
    var plan: WakePlan {
        didSet {
            guard plan != oldValue else { return }
            Storage.save(plan, key: Keys.plan)
            scheduleSync()
        }
    }

    /// How much the user wants to sleep. It has its own storage key rather than a field in
    /// `WakePlan`, whose synthesized decoding would fail on plans saved before it existed.
    /// It doesn't change any alarm, so it never triggers a resync.
    var sleepGoal: SleepGoal {
        didSet {
            guard sleepGoal != oldValue else { return }
            Storage.save(sleepGoal, key: Keys.sleepGoal)
        }
    }

    /// The morning the wake-up check is shown for (full-screen). Set to nil to close it.
    var activeChallenge: Morning?

    private(set) var mornings: [String: Morning]
    private(set) var scheduled: [ScheduledAlarm]
    private(set) var checkIns: [String: CheckIn]
    private(set) var authorization: AlarmManager.AuthorizationState
    private(set) var lastError: String?

    /// How many mornings ahead to keep scheduled. They are topped up every time the app opens.
    private let morningsAhead = 3

    @ObservationIgnored private var postponedMorningID: String?
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    @ObservationIgnored private var updatesTask: Task<Void, Never>?
    @ObservationIgnored private var isSyncing = false
    @ObservationIgnored private var needsAnotherSync = false

    private enum Keys {
        static let plan = "plan"
        static let mornings = "mornings"
        static let scheduled = "scheduled"
        static let checkIns = "checkIns"
        static let sleepGoal = "sleepGoal"
    }

    init() {
        plan = Storage.load(WakePlan.self, key: Keys.plan) ?? WakePlan()
        sleepGoal = Storage.load(SleepGoal.self, key: Keys.sleepGoal) ?? SleepGoal()
        mornings = Storage.load([String: Morning].self, key: Keys.mornings) ?? [:]
        scheduled = Storage.load([ScheduledAlarm].self, key: Keys.scheduled) ?? []
        checkIns = Storage.load([String: CheckIn].self, key: Keys.checkIns) ?? [:]
        authorization = AlarmManager.shared.authorizationState

        updatesTask = Task { [weak self] in
            for await alarms in AlarmManager.shared.alarmUpdates {
                self?.handleAlarmUpdates(alarms)
            }
        }
    }

    // MARK: - App lifecycle

    func appBecameActive() async {
        authorization = AlarmManager.shared.authorizationState
        if authorization == .notDetermined {
            await requestAuthorization()
        }
        // Did the user just tap "I'm up" on an alarm? Then show the check right away.
        let tappedAt = UserDefaults.standard.double(forKey: SharedKeys.imUpTappedAt)
        if tappedAt > 0, Date.now.timeIntervalSince1970 - tappedAt < 15 * 60 {
            postponedMorningID = nil
            UserDefaults.standard.removeObject(forKey: SharedKeys.imUpTappedAt)
        }
        await syncAlarms()
    }

    func requestAuthorization() async {
        do {
            authorization = try await AlarmManager.shared.requestAuthorization()
        } catch {
            lastError = "Couldn't ask for alarm permission: \(error.localizedDescription)"
        }
    }

    private func handleAlarmUpdates(_ alarms: [Alarm]) {
        let alertingIDs = Set(alarms.filter { $0.state == .alerting }.map(\.id))
        if let ringing = scheduled.first(where: { alertingIDs.contains($0.alarmID) }) {
            // An alarm is ringing right now: the wake-up check must not stay hidden.
            if postponedMorningID == ringing.planned.morningID { postponedMorningID = nil }
        }
        updateChallenge()
    }

    // MARK: - Test run

    /// Three alarms, one minute apart, starting in one minute. The last one acts as the deadline.
    /// Only one test runs at a time: starting a new one replaces the previous one.
    func startTestRun() async {
        discardTestRuns()
        let morning = Morning.testRun()
        mornings[morning.id] = morning
        Storage.save(mornings, key: Keys.mornings)
        await syncAlarms()
    }

    // MARK: - Wake-up check

    /// Called when the user solved the challenge: cancels the rest of that morning's alarms.
    @discardableResult
    func completeCheckIn(for morning: Morning) -> CheckIn {
        let checkIn = CheckIn(morningID: morning.id, at: .now, deadline: morning.deadline, isTest: morning.isTest)
        checkIns[morning.id] = checkIn
        for alarm in scheduled where alarm.planned.morningID == morning.id {
            try? AlarmManager.shared.stop(id: alarm.alarmID)
            try? AlarmManager.shared.cancel(id: alarm.alarmID)
        }
        scheduled.removeAll { $0.planned.morningID == morning.id }
        // Passing one test ends testing: drop any other test runs so they don't ask again.
        if morning.isTest { discardTestRuns() }
        pruneOldCheckIns()
        save()
        return checkIn
    }

    /// "Not now": hide the check. It comes back when the next alarm rings.
    func postponeChallenge() {
        postponedMorningID = activeChallenge?.id
        activeChallenge = nil
    }

    /// "Start my day": just close. Another morning still waiting for a check-in comes back
    /// on the next alarm or the next time the app opens, not on top of this screen.
    func closeChallenge() {
        activeChallenge = nil
    }

    /// Cancels every test run's alarms and forgets the test runs.
    private func discardTestRuns() {
        let testIDs = Set(mornings.values.filter(\.isTest).map(\.id))
        guard !testIDs.isEmpty else { return }
        for alarm in scheduled where testIDs.contains(alarm.planned.morningID) {
            try? AlarmManager.shared.stop(id: alarm.alarmID)
            try? AlarmManager.shared.cancel(id: alarm.alarmID)
        }
        scheduled.removeAll { testIDs.contains($0.planned.morningID) }
        mornings = mornings.filter { !$0.value.isTest }
        save()
    }

    /// The morning that still needs a check-in, if we're inside its window.
    /// Opens from 30 minutes before the first alarm (early risers can cancel the chain)
    /// until 1 hour after the deadline.
    private func morningNeedingCheckIn(now: Date = .now) -> Morning? {
        mornings.values
            .filter { morning in
                let opensAt = morning.isTest ? morning.start : morning.start.addingTimeInterval(-30 * 60)
                return checkIns[morning.id] == nil
                    && now >= opensAt
                    && now <= morning.deadline.addingTimeInterval(60 * 60)
            }
            .min { $0.start < $1.start }
    }

    private func updateChallenge() {
        guard activeChallenge == nil,
              let morning = morningNeedingCheckIn(),
              morning.id != postponedMorningID
        else { return }
        activeChallenge = morning
    }

    // MARK: - Summary for the UI

    var nextMorning: Morning? {
        mornings.values
            .filter { !$0.isTest && checkIns[$0.id] == nil && $0.deadline > .now }
            .min { $0.start < $1.start }
    }

    /// The next real morning whose first alarm hasn't rung yet: the one the user sleeps before.
    /// Unlike `nextMorning`, a morning that is already ringing doesn't count, since that night is over.
    var upcomingMorning: Morning? {
        mornings.values
            .filter { !$0.isTest && checkIns[$0.id] == nil && $0.start > .now }
            .min { $0.start < $1.start }
    }

    /// Tonight's sleep, counted back from the upcoming morning's first alarm.
    var tonight: SleepNight? {
        upcomingMorning.map { SleepNight(morningID: $0.id, wake: $0.start, goal: sleepGoal) }
    }

    var nextAlarmDate: Date? {
        scheduled.map(\.planned.fireDate).filter { $0 > .now }.min()
    }

    var recentCheckIns: [CheckIn] {
        Array(checkIns.values.filter { !$0.isTest }.sorted { $0.at > $1.at }.prefix(7))
    }

    /// Consecutive most-recent check-ins that were before the deadline.
    var onTimeStreak: Int {
        var streak = 0
        for checkIn in checkIns.values.filter({ !$0.isTest }).sorted(by: { $0.at > $1.at }) {
            guard checkIn.wasOnTime else { break }
            streak += 1
        }
        return streak
    }

    // MARK: - Turning the plan into AlarmKit alarms

    /// Waits briefly so that dragging a time picker doesn't reschedule on every tick.
    func scheduleSync(after delay: Duration = .milliseconds(700)) {
        syncTask?.cancel()
        syncTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.syncAlarms()
        }
    }

    func syncAlarms() async {
        if isSyncing {
            needsAnotherSync = true
            return
        }
        isSyncing = true
        repeat {
            needsAnotherSync = false
            await performSync()
        } while needsAnotherSync
        isSyncing = false
        updateChallenge()
    }

    private func performSync() async {
        authorization = AlarmManager.shared.authorizationState
        if authorization == .notDetermined {
            await requestAuthorization()
        }
        guard authorization == .authorized else { return }
        let now = Date.now
        lastError = nil

        // 1. Which mornings matter: the next few from the plan (plus one that ended
        //    less than an hour ago, so a late check-in still counts) and any test run.
        var relevant: [String: Morning] = [:]
        for morning in plan.mornings(endingAfter: now.addingTimeInterval(-60 * 60), limit: morningsAhead + 1) {
            relevant[morning.id] = morning
        }
        for morning in mornings.values where morning.isTest && morning.deadline.addingTimeInterval(60 * 60) > now {
            relevant[morning.id] = morning
        }
        mornings = relevant

        // 2. Every alarm that should ring in the future.
        var desired: [String: PlannedAlarm] = [:]
        for morning in mornings.values where checkIns[morning.id] == nil {
            for (index, date) in morning.fireDates.enumerated() where date > now.addingTimeInterval(5) {
                let planned = PlannedAlarm(morningID: morning.id, fireDate: date, deadline: morning.deadline,
                                           index: index, total: morning.fireDates.count)
                desired[planned.key] = planned
            }
        }

        // 3. Compare with what AlarmKit actually has.
        guard let live = try? AlarmManager.shared.alarms else {
            lastError = "Couldn't read the scheduled alarms. Try reopening the app."
            return
        }
        let liveIDs = Set(live.map(\.id))
        let alertingIDs = Set(live.filter { $0.state == .alerting }.map(\.id))
        scheduled.removeAll { !liveIDs.contains($0.alarmID) }   // already rang or was stopped

        // Cancel alarms that no longer match the plan (but never the one ringing right now).
        for alarm in scheduled where desired[alarm.planned.key] == nil && !alertingIDs.contains(alarm.alarmID) {
            try? AlarmManager.shared.cancel(id: alarm.alarmID)
        }
        scheduled.removeAll { desired[$0.planned.key] == nil && !alertingIDs.contains($0.alarmID) }

        // Cancel leftovers this app doesn't know about (for example after reinstalling).
        let known = Set(scheduled.map(\.alarmID))
        for alarm in live where !known.contains(alarm.id) && alarm.state != .alerting {
            try? AlarmManager.shared.cancel(id: alarm.id)
        }

        // 4. Schedule whatever is missing, soonest first.
        let existingKeys = Set(scheduled.map(\.planned.key))
        for planned in desired.values.sorted(by: { $0.fireDate < $1.fireDate }) where !existingKeys.contains(planned.key) {
            let id = UUID()
            do {
                _ = try await AlarmManager.shared.schedule(id: id, configuration: configuration(for: planned))
                if checkIns[planned.morningID] != nil {
                    // The user checked in while we were scheduling: undo.
                    try? AlarmManager.shared.cancel(id: id)
                } else {
                    scheduled.append(ScheduledAlarm(alarmID: id, planned: planned))
                }
            } catch {
                let time = planned.fireDate.formatted(date: .omitted, time: .shortened)
                lastError = "Couldn't schedule the \(time) alarm: \(error.localizedDescription)"
            }
        }

        save()
    }

    /// What the alarm looks like when it rings. It gets more urgent as the deadline gets closer.
    private func configuration(for planned: PlannedAlarm) -> AlarmManager.AlarmConfiguration<WakeMetadata> {
        let title: String
        let tint: Color
        if planned.isDeadline {
            title = "Deadline! Get up now"
            tint = .red
        } else if planned.isFirst {
            title = "Good morning. Time to get up"
            tint = .blue
        } else if planned.minutesToDeadline <= 10 {
            title = "\(planned.minutesToDeadline) min to your deadline. Feet on the floor"
            tint = .orange
        } else {
            title = "Still in bed? \(planned.minutesToDeadline) min to your deadline"
            tint = .indigo
        }

        let alert = AlarmPresentation.Alert(
            title: LocalizedStringResource(stringLiteral: title),
            secondaryButton: AlarmButton(text: "I'm up", textColor: .white, systemImageName: "figure.walk"),
            secondaryButtonBehavior: .custom)

        let attributes = AlarmAttributes(
            presentation: AlarmPresentation(alert: alert),
            metadata: WakeMetadata(morningID: planned.morningID),
            tintColor: tint)

        return .alarm(schedule: .fixed(planned.fireDate),
                      attributes: attributes,
                      secondaryIntent: ImUpIntent())
    }

    // MARK: - Saving

    private func pruneOldCheckIns() {
        let cutoff = Date.now.addingTimeInterval(-60 * 24 * 60 * 60)
        checkIns = checkIns.filter { $0.value.at > cutoff }
    }

    private func save() {
        Storage.save(mornings, key: Keys.mornings)
        Storage.save(scheduled, key: Keys.scheduled)
        Storage.save(checkIns, key: Keys.checkIns)
    }
}
