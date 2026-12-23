import Foundation
import SwiftUI
import AlarmKit

/// Keeps the user's plan, turns it into real AlarmKit alarms, and tracks wake-up check-ins.
@MainActor
@Observable
final class WakeModel {
    /// The one model in the process. The banner's buttons and the notification's actions can
    /// launch the app in the background, before any view exists, and must reach the same model.
    static let shared = WakeModel()

    var plan: WakePlan {
        didSet {
            guard isLoaded, plan != oldValue else { return }
            storage.save(plan, key: Keys.plan)
            // First, since `rememberValidTimes` replaces the times that rang until now.
            let oldRingingPlan = oldValue.ringing(fallback: lastValidPlan)
            rememberValidTimes()
            keepShifts(shiftsKept(from: oldRingingPlan))
            scheduleSync()
        }
    }

    /// How much the user wants to sleep. It has its own storage key rather than a field in
    /// `WakePlan`, whose synthesized decoding would fail on plans saved before it existed.
    /// It doesn't change any alarm, so it never triggers a resync, only a banner refresh.
    var sleepGoal: SleepGoal {
        didSet {
            guard isLoaded, sleepGoal != oldValue else { return }
            storage.save(sleepGoal, key: Keys.sleepGoal)
            scheduleBannerRefresh()
        }
    }

    /// The lock-screen sleep banner's settings. Own storage key, like the sleep goal.
    var banner: BannerSettings {
        didSet {
            guard isLoaded, banner != oldValue else { return }
            storage.save(banner, key: Keys.banner)
            if banner.isEnabled, !oldValue.isEnabled {
                Task { await sleepBanner.requestNotificationPermissionIfNeeded() }
            }
            scheduleBannerRefresh()
        }
    }

    /// How the wake-up check is answered: keypad or fingers. Own storage key, like the banner's
    /// settings. It changes no alarm, so it never triggers a resync.
    var wakeCheck: WakeCheckSettings {
        didSet {
            guard isLoaded, wakeCheck != oldValue else { return }
            storage.save(wakeCheck, key: Keys.wakeCheck)
        }
    }

    /// The last plan whose times could be set. Its times stay in use while `plan`'s can't be.
    private var lastValidPlan: WakePlan?

    /// The plan that really rings.
    var ringingPlan: WakePlan { plan.ringing(fallback: lastValidPlan) }

    /// The morning the wake-up check is shown for (full-screen). Set to nil to close it.
    var activeChallenge: Morning?
    /// Counts the checks shown, so each one starts from its first problem. The morning alone
    /// doesn't tell them apart: a day can have a second window.
    private(set) var challengeSession = 0

    private(set) var mornings: [String: Morning]
    private(set) var scheduled: [ScheduledAlarm]
    private(set) var checkIns: [String: CheckIn]
    private(set) var authorization: AlarmManager.AuthorizationState
    private(set) var lastError: String?
    /// The mornings with fewer alarms than they should have, as of the last sync.
    private(set) var shortfalls: [String: AlarmSync.Shortfall] = [:]

    /// One-day moves: morning id → minutes later than planned (0…180). Kept on their own key,
    /// never inside `Morning` or `WakePlan`, and dropped once their morning is over.
    private(set) var shifts: [String: Int]
    /// When each of those moves was made, by morning id.
    @ObservationIgnored private(set) var movedAt: [String: Date] = [:]

    /// The moves the last change of the wake-up time dropped, and the plan they were made for.
    @ObservationIgnored private var droppedShifts: (plan: WakePlan, shifts: [String: Int], movedAt: [String: Date])?

    /// Explains a move that didn't go as asked: it hit a limit, or there was nothing to move.
    /// Nil after a move that went as asked.
    private(set) var lastMoveMessage: String?

    /// The Live Activity, the below-minimum notification and the background refresh.
    let sleepBanner = SleepBanner()

    /// How many mornings ahead to keep scheduled. They are topped up every time the app opens.
    private let morningsAhead = 3

    @ObservationIgnored private let storage: Storage
    /// False until the saved state has been read (see `loadIfNeeded`).
    @ObservationIgnored private(set) var isLoaded = false
    /// The morning whose check was put off with "Not now", until its next alarm rings or the app
    /// leaves the screen.
    @ObservationIgnored private var postponedMorningID: String?
    /// The alarms that were ringing at the last update, to notice when another one starts.
    @ObservationIgnored private var alertingIDs: Set<UUID> = []
    /// An alarm's Stop button is being handled, during which iOS lets a new banner start.
    @ObservationIgnored private var isStoppingAlarm = false
    /// The check on screen belongs to no morning, so it stays until it's closed.
    @ObservationIgnored private var isPreviewingChallenge = false
    @ObservationIgnored private var syncDelay: Task<Void, Never>?
    /// An edit is waiting for its sync (see `scheduleSync`).
    @ObservationIgnored private(set) var isSyncWaiting = false
    @ObservationIgnored private var bannerRefreshTask: Task<Void, Never>?
    @ObservationIgnored private var updatesTask: Task<Void, Never>?
    @ObservationIgnored private let syncJob = SerialJob()
    @ObservationIgnored private let bannerJob = SerialJob()
    #if DEBUG
    @ObservationIgnored private var didStartLaunchPreview = false
    #endif

    private enum Keys {
        static let plan = "plan"
        static let mornings = "mornings"
        static let scheduled = "scheduled"
        static let checkIns = "checkIns"
        static let sleepGoal = "sleepGoal"
        static let banner = "banner"
        static let shifts = "shifts"
        static let movedAt = "movedAt"
        static let wakeCheck = "wakeCheck"
        static let lastValidPlan = "lastValidPlan"
        static let all = [plan, mornings, scheduled, checkIns, sleepGoal, banner, shifts, wakeCheck]
    }

    /// - Parameter storage: Where the state is saved. Tests use their own.
    init(storage: Storage = .standard) {
        self.storage = storage
        plan = WakePlan()
        sleepGoal = SleepGoal()
        banner = BannerSettings()
        wakeCheck = WakeCheckSettings()
        shifts = [:]
        mornings = [:]
        scheduled = []
        checkIns = [:]
        authorization = AlarmManager.shared.authorizationState
        loadIfNeeded()

        updatesTask = Task { [weak self] in
            for await alarms in AlarmManager.shared.alarmUpdates {
                self?.handleAlarmUpdates(alarms)
            }
        }
    }

    /// Reads the saved state, once it can be read. Until then the properties hold defaults that
    /// aren't the user's, so nothing is saved, scheduled or shown on the lock screen from them.
    private func loadIfNeeded() {
        guard !isLoaded, storage.isReadable else { return }
        if let saved = storage.load(WakePlan.self, key: Keys.plan) {
            plan = saved
        } else {
            plan = .unsaved(hasOtherData: Keys.all.contains(where: storage.hasValue))
            storage.save(plan, key: Keys.plan)
        }
        lastValidPlan = storage.load(WakePlan.self, key: Keys.lastValidPlan)
        rememberValidTimes()
        sleepGoal = storage.load(SleepGoal.self, key: Keys.sleepGoal) ?? SleepGoal()
        banner = storage.load(BannerSettings.self, key: Keys.banner) ?? BannerSettings()
        wakeCheck = storage.load(WakeCheckSettings.self, key: Keys.wakeCheck) ?? WakeCheckSettings()
        shifts = storage.load([String: Int].self, key: Keys.shifts) ?? [:]
        movedAt = storage.load([String: Date].self, key: Keys.movedAt) ?? [:]
        mornings = storage.load([String: Morning].self, key: Keys.mornings) ?? [:]
        scheduled = storage.load([ScheduledAlarm].self, key: Keys.scheduled) ?? []
        checkIns = storage.load([String: CheckIn].self, key: Keys.checkIns) ?? [:]
        isLoaded = true
        mornings = AlarmSync.armedBeforeUpdate(mornings, scheduled: scheduled, now: .now)
        followTimeZone()
    }

    /// The phone may have changed time zones since the mornings were saved. "07:00" stays 07:00.
    private func followTimeZone() {
        let relocated = AlarmSync.relocated(mornings: mornings, scheduled: scheduled, checkIns: checkIns,
                                            live: (try? liveAlarms()) ?? [], to: .current, now: .now)
        guard relocated.mornings != mornings || relocated.scheduled != scheduled else { return }
        (mornings, scheduled) = relocated
        save()
    }

    private func liveAlarms() throws -> [AlarmSync.LiveAlarm] {
        try AlarmManager.shared.alarms.map { AlarmSync.LiveAlarm(id: $0.id, isAlerting: $0.state == .alerting) }
    }

    private func rememberValidTimes() {
        guard plan.hasValidTimes, plan != lastValidPlan else { return }
        lastValidPlan = plan
        storage.save(plan, key: Keys.lastValidPlan)
    }

    // MARK: - App lifecycle

    func appBecameActive() async {
        loadIfNeeded()
        // First, so yesterday's check isn't what the user comes back to while the alarms sync.
        updateChallenge(replacingSolved: true)
        authorization = AlarmManager.shared.authorizationState
        if authorization == .notDetermined {
            await requestAuthorization()
        }
        if banner.isEnabled, !Self.skipsNotificationPrompt {
            // Not awaited: the prompt must not hold up the alarms while it waits for an answer.
            Task {
                await sleepBanner.requestNotificationPermissionIfNeeded()
                await refreshBanner()
            }
        }
        await sleepBanner.resumePreview()
        #if DEBUG
        // `-previewBanner YES` starts the demo banner on launch, for testing without tapping.
        if !didStartLaunchPreview, UserDefaults.standard.bool(forKey: "previewBanner") {
            didStartLaunchPreview = true
            await startBannerPreview()
        }
        #endif
        await syncAlarms()
    }

    /// `-skipNotificationPrompt YES` (debug builds only) keeps the notification prompt from
    /// covering the screen in Simulator screenshots, where nobody can tap it away.
    private static var skipsNotificationPrompt: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "skipNotificationPrompt")
        #else
        false
        #endif
    }

    /// Leaving the screen: finish what the last edit started, post the latest banner content and
    /// ask for the next background refresh. iOS suspends the app within moments, so it's asked
    /// for a little more time: changing the alarm and locking the phone must not leave the old
    /// alarms, or only some of the new ones.
    func appEnteredBackground() {
        // "Not now" is for this visit. Opening the app again asks again, also after the last alarm,
        // when no later one would bring the check back.
        postponedMorningID = nil
        droppedShifts = nil
        let extraTime = ExtraTime(for: "Finish the alarms")
        Task {
            await finishWaitingSync()
            await refreshBanner()
            extraTime.end()
        }
    }

    /// Runs a sync that's still waiting for the edits to settle, or waits for the one running.
    func finishWaitingSync() async {
        guard isSyncWaiting || syncJob.isRunning else { return }
        syncDelay?.cancel()
        isSyncWaiting = false
        await syncAlarms()
    }

    /// iOS grants this at the next phase boundary, if it can (best effort). Tops up the alarms and
    /// redraws the banner, which then asks for the following refresh.
    func backgroundRefresh() async {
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
        for id in AlarmSync.superseded(scheduled: scheduled, alerting: alertingIDs) {
            try? AlarmManager.shared.stop(id: id)
        }
        // Only alarms that just started: "Not now" holds while one that rang before it goes on.
        let started = alertingIDs.subtracting(self.alertingIDs)
        self.alertingIDs = alertingIDs
        for morningID in Set(scheduled.filter { started.contains($0.alarmID) }.map(\.planned.morningID)) {
            // The wake-up check must not stay hidden.
            if postponedMorningID == morningID { postponedMorningID = nil }
            // The night is over once its alarm rings: the sleep banner leaves the lock screen.
            Task { await sleepBanner.endActivities(for: morningID) }
        }
        updateChallenge(replacingSolved: !started.isEmpty)
    }

    // MARK: - Test run

    /// Three alarms, one minute apart, starting in one minute. The last one acts as the deadline.
    /// Only one test runs at a time: starting a new one replaces the previous one.
    func startTestRun() async {
        discardTestRuns()
        let morning = Morning.testRun()
        mornings[morning.id] = morning
        storage.save(mornings, key: Keys.mornings)
        await syncAlarms()
    }

    /// The test run in progress, if any. There's at most one: starting a test replaces the last.
    func testRunStatus(at now: Date = .now) -> TestRunStatus? {
        for morning in mornings.values where morning.isTest {
            let hasAlarms = scheduled.contains { $0.planned.morningID == morning.id }
            if let status = TestRunStatus(morning, hasAlarms: hasAlarms,
                                          isCheckedIn: checkIns.covers(morning), now: now) {
                return status
            }
        }
        return nil
    }

    // MARK: - Wake-up check

    /// Called when the user solved the challenge: cancels the rest of that morning's alarms.
    /// Returns the check-in for the window whose check it was.
    @discardableResult
    func completeCheckIn(for morning: Morning) -> CheckIn {
        let now = Date.now
        // With the times it has now, in case it moved while the check was open.
        let morning = DueCheck.current(morning, in: mornings, checkIns: checkIns, now: now) ?? morning
        let answered = DueCheck.answered(by: morning, in: mornings, checkIns: checkIns, now: now)
        for checkIn in answered.map({ CheckIn($0, at: now) }) {
            checkIns[checkIn.id] = checkIn
        }
        // By window: the same day may already have a later one set, which must still ring.
        let solved = scheduled.filter { alarm in answered.contains { $0.owns(alarm.planned) } }
        for alarm in solved {
            try? AlarmManager.shared.stop(id: alarm.alarmID)
            try? AlarmManager.shared.cancel(id: alarm.alarmID)
        }
        scheduled.removeAll(where: solved.contains)
        // Passing one test ends testing: drop any other test runs so they don't ask again.
        if morning.isTest { discardTestRuns() }
        checkIns = checkIns.recent(at: now)
        save()
        // Up and checked in: that night's banner and notification go, the next night's take over.
        // Changes to the plan that waited for the check apply now.
        Task {
            await sleepBanner.removeNotifications(for: morning.id)
            await sleepBanner.endActivities(for: morning.id)
            await syncAlarms()
        }
        return CheckIn(morning, at: now)
    }

    /// "I'm up" on a ringing alarm: stop it and show the check, even after a "Not now". The
    /// morning's other alarms stay set until the check is solved.
    func imUpTapped() {
        loadIfNeeded()
        let alarms = (try? AlarmManager.shared.alarms) ?? []
        for alarm in alarms where alarm.state == .alerting {
            try? AlarmManager.shared.stop(id: alarm.id)
        }
        postponedMorningID = nil
        updateChallenge(replacingSolved: true)
    }

    /// The Stop button of a ringing alarm. The night is over: its banner goes, the alarms are topped
    /// up, and the next night's banner is asked for, in case the app isn't opened before then.
    func alarmStopped() async {
        loadIfNeeded()
        for morning in mornings.values where !morning.isTest && morning.start <= .now {
            await sleepBanner.endActivities(for: morning.id)
        }
        isStoppingAlarm = true
        await syncAlarms()
        isStoppingAlarm = false
    }

    /// "Not now": hide the check. It comes back when the next alarm rings, or when the app is
    /// opened again.
    func postponeChallenge() {
        postponedMorningID = activeChallenge?.id
        closeChallenge()
    }

    /// The morning whose alarms are ringing (or have rung) and that still waits for its check.
    /// Changes to the plan apply once it's solved.
    func underwayMorning(at now: Date = .now) -> Morning? {
        DueCheck.latest(of: mornings.values.filter { AlarmSync.isUnderway($0, checkIns: checkIns, now: now) }, now: now)
    }

    /// "Solve the check": the way back after "Not now".
    func openCheck() {
        guard let morning = underwayMorning() else { return }
        postponedMorningID = nil
        showChallenge(morning)
    }

    /// "Start my day": just close. Another morning still waiting for a check-in comes back
    /// on the next alarm or the next time the app opens, not on top of this screen.
    func closeChallenge() {
        isPreviewingChallenge = false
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

    /// Opens the check that's due, and closes or replaces one whose time is over.
    private func updateChallenge(replacingSolved: Bool = false) {
        guard !isPreviewingChallenge else { return }
        let now = Date.now
        let next = DueCheck.next(open: activeChallenge, postponedID: postponedMorningID,
                                 replacingSolved: replacingSolved, in: mornings, checkIns: checkIns, now: now)
        guard next != activeChallenge else { return }
        if let next, let open = activeChallenge, DueCheck.continues(open, as: next, checkIns: checkIns, now: now) {
            activeChallenge = next
        } else {
            showChallenge(next)
        }
    }

    private func showChallenge(_ morning: Morning?) {
        if morning != nil { challengeSession += 1 }
        activeChallenge = morning
    }

    /// `-showChallenge YES`: the check for a test morning that has no alarms.
    func previewChallenge() {
        isPreviewingChallenge = true
        showChallenge(Morning.testRun())
    }

    // MARK: - Summary for the UI

    /// The next real morning that isn't over, for the cards. They pass the time they're drawn for,
    /// so a card left open for hours moves on by itself.
    func nextMorning(at now: Date = .now) -> Morning? {
        mornings.values
            .filter { !$0.isTest && !checkIns.covers($0) && $0.deadline > now }
            .min { $0.start < $1.start }
    }

    /// The next real morning whose first alarm hasn't rung yet: the one the user sleeps before.
    /// Unlike `nextMorning`, a morning that is already ringing doesn't count, since that night is over.
    func upcomingMorning(at now: Date = .now) -> Morning? {
        mornings.values
            .filter { !$0.isTest && !checkIns.covers($0) && $0.start > now }
            .min { $0.start < $1.start }
    }

    /// Tonight's sleep, counted back from the upcoming morning's first alarm.
    func tonight(at now: Date = .now) -> SleepNight? {
        upcomingMorning(at: now).map { SleepNight(morningID: $0.id, wake: $0.start, goal: sleepGoal) }
    }

    var recentCheckIns: [CheckIn] {
        Array(history.prefix(7))
    }

    /// Every real check-in and missed morning, newest first.
    var history: [CheckIn] { checkIns.history }

    /// Consecutive most-recent mornings with a check-in before the deadline.
    var onTimeStreak: Int { checkIns.onTimeStreak }

    // MARK: - Turning the plan into AlarmKit alarms

    /// Waits briefly so that dragging a time picker doesn't reschedule on every tick.
    func scheduleSync(after delay: Duration = .milliseconds(700)) {
        syncDelay?.cancel()
        isSyncWaiting = true
        syncDelay = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.isSyncWaiting = false
            // In a task of its own: the next edit cancels this one, which may only stop the
            // waiting, never a sync that's halfway through the alarms.
            Task { await self?.syncAlarms() }
        }
    }

    /// A call made while a sync runs doesn't start a second one: it waits for one more pass,
    /// which sees its change. Then the banner follows the (possibly moved) alarms.
    func syncAlarms() async {
        loadIfNeeded()
        await syncJob.run { await self.performSync() }
        updateChallenge()
        await refreshBanner()
    }

    private func performSync() async {
        guard isLoaded else { return }
        authorization = AlarmManager.shared.authorizationState
        if authorization == .notDetermined {
            await requestAuthorization()
        }
        guard authorization == .authorized else {
            if authorization == .denied {
                let left = AlarmSync.withoutPermission(mornings: mornings, scheduled: scheduled, checkIns: checkIns, now: .now)
                mornings = left.mornings
                scheduled = []
                for checkIn in left.missed { checkIns[checkIn.id] = checkIn }
                save()
            }
            return
        }
        let now = Date.now
        lastError = nil
        followTimeZone()
        for checkIn in AlarmSync.missed(stored: mornings, checkIns: checkIns, now: now) {
            checkIns[checkIn.id] = checkIn
        }
        checkIns = checkIns.recent(at: now)

        // 1. Which mornings matter now, and what AlarmKit should ring for them.
        mornings = AlarmSync.mornings(plan: ringingPlan, shifts: shifts, stored: mornings, checkIns: checkIns,
                                      limit: morningsAhead + 1, now: now)
        pruneShifts(relevantIDs: Set(mornings.values.filter { !$0.isTest }.map(\.id)), now: now)

        // 2. Compare with what it actually has.
        guard let live = try? liveAlarms() else {
            lastError = "Couldn't read the scheduled alarms. Try reopening the app."
            return
        }
        let changes = AlarmSync.changes(mornings: mornings, checkIns: checkIns, scheduled: scheduled,
                                        live: live, now: now)

        // 3. Schedule whatever is missing and cancel what no longer matches the plan.
        scheduled = changes.kept
        mornings = AlarmSync.armed(mornings, scheduled: scheduled, now: now)
        save()
        let failed = await AlarmSync.carryOut(changes) { planned in
            try await self.schedule(planned)
        } cancel: { id in
            try? AlarmManager.shared.cancel(id: id)
        } isFull: { error in
            if case AlarmManager.AlarmError.maximumLimitReached = error { true } else { false }
        }
        // One that's still set for a fixed moment isn't missing.
        let set = Set(scheduled.map(\.planned.key))
        if let (planned, error) = failed.last(where: { !set.contains($0.alarm.key) }) {
            lastError = "Couldn't schedule the \(timeText(planned.fireDate)) alarm: \(error.localizedDescription)"
        }
        shortfalls = AlarmSync.shortfalls(mornings: mornings, checkIns: checkIns, scheduled: scheduled, now: .now)
    }

    /// Sets one alarm and saves it right away, in case iOS stops the app during the sync. It
    /// replaces the same alarm set for a fixed moment, if there is one.
    private func schedule(_ planned: PlannedAlarm) async throws {
        let id = UUID()
        let followsClock = AlarmSync.canFollowClock(planned.fireDate, now: .now)
        _ = try await AlarmManager.shared.schedule(id: id, configuration: configuration(for: planned, followsClock: followsClock))
        guard let morning = mornings.values.first(where: { $0.owns(planned) }), !checkIns.covers(morning) else {
            // The user checked in (or restarted the test) while we were scheduling: undo.
            try? AlarmManager.shared.cancel(id: id)
            return
        }
        for replaced in scheduled where replaced.planned.key == planned.key {
            try? AlarmManager.shared.cancel(id: replaced.alarmID)
        }
        scheduled.removeAll { $0.planned.key == planned.key }
        scheduled.append(ScheduledAlarm(alarmID: id, planned: planned,
                                        utcOffset: followsClock ? TimeZone.current.secondsFromGMT(for: planned.fireDate) : nil))
        mornings = AlarmSync.armed(mornings, scheduled: scheduled, now: .now)
        save()
    }

    /// What the alarm looks like when it rings. It gets more urgent as the deadline gets closer.
    private func configuration(for planned: PlannedAlarm,
                               followsClock: Bool) -> AlarmManager.AlarmConfiguration<WakeMetadata> {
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

        let time = Calendar.current.dateComponents([.hour, .minute], from: planned.fireDate)
        let schedule: Alarm.Schedule = followsClock
            ? .relative(.init(time: .init(hour: time.hour ?? 0, minute: time.minute ?? 0), repeats: .never))
            : .fixed(planned.fireDate)

        return .alarm(schedule: schedule,
                      attributes: attributes,
                      stopIntent: AlarmStoppedIntent(),
                      secondaryIntent: ImUpIntent())
    }

    // MARK: - Moving just one morning

    /// Moves the upcoming morning's whole window (first alarm, deadline and every alarm between),
    /// just for that morning. Clamped to 3 hours and to before the next morning.
    func moveUpcomingMorning(_ move: MorningMove) async {
        guard authorization == .authorized, let morning = upcomingMorning() else {
            lastMoveMessage = "There's no upcoming alarm to move."
            return
        }
        await applyMove(move, to: morning)
    }

    /// Puts a moved morning back to its planned times.
    func resetMove(for morningID: String) async {
        guard let morning = mornings[morningID], shifts[morningID] != nil else { return }
        await applyMove(.to(plannedStart(of: morning)), to: morning)
    }

    /// A button on the lock-screen banner or the below-minimum notification. Runs even when iOS
    /// launched the app in the background just for this.
    func handleBannerMove(_ move: BannerMove, morningID: String) async {
        loadIfNeeded()
        if morningID == SleepBannerIDs.previewMorning {
            await sleepBanner.movePreview(move)
            return
        }
        // A button from an older banner or notification (that morning already rang, was checked
        // in, or is no longer planned) changes nothing. Neither does one while alarms aren't allowed.
        guard authorization == .authorized, let morning = upcomingMorning(), morning.id == morningID else { return }
        switch move {
        case .minimumSleep: await applyMove(.minimumSleep, to: morning)
        case .plus30: await applyMove(.later(minutes: 30), to: morning)
        }
    }

    func clearMoveMessage() {
        lastMoveMessage = nil
    }

    /// The upcoming morning as the move sheet shows it, or nil when there's none. Without alarm
    /// permission there are no alarms to move, whatever mornings are still stored.
    var upcomingMove: UpcomingMove? {
        guard authorization == .authorized, let morning = upcomingMorning() else { return nil }
        let planned = plannedStart(of: morning)
        let range = MorningShift.allowedRange(plannedStart: planned,
                                              nextPlannedStart: nextPlannedStart(after: morning), now: .now)
        return UpcomingMove(morning: morning, plannedStart: planned, shiftMinutes: shifts[morning.id] ?? 0,
                            earliestStart: planned.addingTimeInterval(Double(range.lowerBound) * 60),
                            latestStart: planned.addingTimeInterval(Double(range.upperBound) * 60))
    }

    /// What a move would do, worked out exactly as the move itself would.
    func preview(of move: MorningMove, now: Date = .now) -> MorningShift.Preview? {
        guard let morning = upcomingMorning(at: now) else { return nil }
        return MorningShift.preview(move, currentShift: shifts[morning.id] ?? 0, plannedStart: plannedStart(of: morning),
                                    nextPlannedStart: nextPlannedStart(after: morning),
                                    minimumSleepMinutes: sleepGoal.minimumMinutes, now: now)
    }

    /// The move and the morning's times change together, before anything is awaited: a second tap
    /// on the button must find the morning already moved. Internal for the tests, where alarms
    /// aren't allowed and the public ways in do nothing.
    func applyMove(_ move: MorningMove, to morning: Morning) async {
        let now = Date.now
        let current = shifts[morning.id] ?? 0
        let planned = plannedStart(of: morning)
        let outcome = MorningShift.resolve(move, currentShift: current, plannedStart: planned,
                                           nextPlannedStart: nextPlannedStart(after: morning),
                                           minimumSleepMinutes: sleepGoal.minimumMinutes, now: now)
        let minimumText = SleepGoal.text(minutes: sleepGoal.minimumMinutes)
        switch outcome {
        case .alreadyEnoughSleep:
            lastMoveMessage = "Your \(timeText(morning.start)) alarm already leaves you \(minimumText). Nothing to move."
        case .shift(let minutes, let limit):
            let newStart = planned.addingTimeInterval(Double(minutes) * 60)
            switch limit {
            case .latest where minutes == current:
                lastMoveMessage = "It's already as late as it goes: \(timeText(newStart))."
            case .latest:
                lastMoveMessage = "Moved as late as it goes: \(timeText(newStart)), \(SleepGoal.text(minutes: minutes)) after the planned time."
            case .earliest:
                lastMoveMessage = "It's past \(timeText(planned)) already, so the first alarm moved to \(timeText(newStart)) instead."
            case nil:
                lastMoveMessage = nil
            }
            guard minutes != current else { return }
            droppedShifts = nil   // this move, or undoing one, is what counts now
            shifts[morning.id] = minutes == 0 ? nil : minutes
            storage.save(shifts, key: Keys.shifts)
            movedAt[morning.id] = minutes == 0 ? nil : now
            storage.save(movedAt, key: Keys.movedAt)
            mornings[morning.id] = morning.moved(byMinutes: minutes - current)
            save()
            // The alarms first: removing a notification can take seconds, and the phone may be
            // locked by then. The sync also replaces the night's notification if it's still waiting.
            await syncAlarms()
            await sleepBanner.removeShownNotification(for: morning.id)
        }
    }

    /// The first alarm before any move.
    private func plannedStart(of morning: Morning) -> Date {
        morning.start.addingTimeInterval(-Double(shifts[morning.id] ?? 0) * 60)
    }

    /// The next real morning's planned first alarm. A move must stay before it.
    private func nextPlannedStart(after morning: Morning) -> Date? {
        mornings.values
            .filter { !$0.isTest && $0.start > morning.start }
            .map(plannedStart(of:))
            .min()
    }

    /// A move lives only as long as its morning: once the morning is over or no longer planned,
    /// the move goes. While alarms are switched off, moves for days still ahead are kept, in case
    /// they're switched back on.
    private func pruneShifts(relevantIDs: Set<String>, now: Date) {
        let kept: [String: Int]
        if ringingPlan.isEnabled, ringingPlan.problem == nil {
            kept = shifts.filter { relevantIDs.contains($0.key) }
        } else {
            let today = Morning.key(for: now)
            kept = shifts.filter { $0.key >= today }
        }
        keepShifts(kept)
    }

    /// The moves that are left after a change of plan. Another wake-up time drops them, but turning
    /// the wheel away and back again, before leaving the app, changes nothing. What counts is the
    /// time that rings, which moves are counted from: it differs from the one picked while the
    /// plan's times can't be set.
    private func shiftsKept(from old: WakePlan) -> [String: Int] {
        let kept = MorningShift.kept(shifts, from: old, to: ringingPlan)
        if kept != shifts { droppedShifts = (old, shifts, movedAt) }
        guard kept.isEmpty, let droppedShifts else { return kept }
        let restored = MorningShift.kept(droppedShifts.shifts, from: droppedShifts.plan, to: ringingPlan)
        if !restored.isEmpty {
            movedAt = droppedShifts.movedAt
            self.droppedShifts = nil   // only once: undoing the move now is final
        }
        return restored
    }

    private func keepShifts(_ kept: [String: Int]) {
        guard kept != shifts else { return }
        shifts = kept
        lastMoveMessage = nil   // it may be about a move that's gone
        storage.save(shifts, key: Keys.shifts)
        movedAt = movedAt.filter { shifts[$0.key] != nil }
        storage.save(movedAt, key: Keys.movedAt)
    }

    private func timeText(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    // MARK: - Lock-screen banner

    /// The nights the banner and its notifications are for. None while alarms aren't allowed,
    /// whatever mornings are still stored.
    private var bannerNights: [BannerNight] {
        guard authorization == .authorized else { return [] }
        return BannerNight.upcoming(mornings, checkIns: checkIns, shifts: shifts, movedAt: movedAt,
                                    goal: sleepGoal, now: .now)
    }

    /// Plain-language reasons the banner can't fully work, for the Sleep screen.
    var bannerNotices: [String] {
        guard banner.isEnabled else { return [] }
        var notices: [String] = []
        if !sleepBanner.activitiesEnabled {
            notices.append("Live Activities are off for Wake Window, so the banner can't show. Turn them on in Settings.")
        }
        if sleepBanner.notificationStatus == .denied {
            notices.append("Notifications are off, so there's no alert when you drop below your minimum sleep.")
        }
        if authorization == .denied {
            notices.append("Alarms aren't allowed, so there's no alarm for the banner to count down to.")
        }
        if let error = sleepBanner.lastError {
            notices.append(error)
        }
        return notices
    }

    /// Shows a demo banner that runs through every phase in 3 minutes. Real alarms aren't touched.
    func startBannerPreview() async {
        await sleepBanner.startPreview(goal: sleepGoal, windowMinutes: ringingPlan.windowMinutes)
    }

    func endBannerPreview() async {
        await sleepBanner.endPreview()
    }

    /// Brings the banner, its notification and the background refresh up to date, then sets an
    /// in-app timer for the next phase change.
    func refreshBanner() async {
        guard isLoaded else { return }
        await bannerJob.run {
            let isOnScreen = UIApplication.shared.applicationState == .active
            let next = await self.sleepBanner.apply(self.bannerNights, settings: self.banner,
                                                    canStart: isOnScreen || self.isStoppingAlarm, isOnScreen: isOnScreen)
            self.sleepBanner.refresh(at: next) { [weak self] in await self?.refreshBanner() }
        }
    }

    /// Steppers and toggles change settings in quick bursts: refresh once they settle.
    private func scheduleBannerRefresh() {
        bannerRefreshTask?.cancel()
        bannerRefreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await self?.refreshBanner()
        }
    }

    // MARK: - Saving

    private func save() {
        guard isLoaded else { return }
        storage.save(mornings, key: Keys.mornings)
        storage.save(scheduled, key: Keys.scheduled)
        storage.save(checkIns, key: Keys.checkIns)
    }
}
