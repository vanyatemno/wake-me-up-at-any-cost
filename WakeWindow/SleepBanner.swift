import ActivityKit
import BackgroundTasks
import Foundation
import UserNotifications

// MARK: - Settings

/// The lock-screen sleep banner's settings. Saved on their own key, like the sleep goal, so
/// older saved data keeps decoding.
nonisolated struct BannerSettings: Codable, Equatable {
    static let leadChoices = [30, 60, 90, 120]

    var isEnabled: Bool
    /// How long before the ideal bedtime the banner appears.
    var leadMinutes: Int

    init(isEnabled: Bool = true, leadMinutes: Int = 60) {
        self.isEnabled = isEnabled
        self.leadMinutes = Self.leadChoices.contains(leadMinutes) ? leadMinutes : 60
    }

    // Decoded by hand so a missing or odd value falls back to its default instead of failing.
    private enum CodingKeys: String, CodingKey { case isEnabled, leadMinutes }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(isEnabled: try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true,
                  leadMinutes: try container.decodeIfPresent(Int.self, forKey: .leadMinutes) ?? 60)
    }
}

/// Names shared by the banner, its notification and the background refresh.
nonisolated enum SleepBannerIDs {
    static let refreshTask = "com.ivan.WakeWindow.sleepRefresh"
    /// The demo banner's morning. Never a real day key.
    static let previewMorning = "preview"
    static let category = "BELOW_MINIMUM"
    static let minimumSleepAction = "MOVE_MINIMUM_SLEEP"
    static let plus30Action = "MOVE_PLUS_30"
    static let morningIDKey = "morningID"
    private static let notificationPrefix = "below-minimum-"

    static func notification(for morningID: String) -> String {
        notificationPrefix + morningID
    }

    static func isBelowMinimumNotification(_ id: String) -> Bool {
        id.hasPrefix(notificationPrefix)
    }

    /// Which move a notification button stands for.
    static func move(forAction id: String) -> BannerMove? {
        switch id {
        case minimumSleepAction: .minimumSleep
        case plus30Action: .plus30
        default: nil
        }
    }
}

/// A planned night, as the banner and its notification need it.
nonisolated struct BannerNight: Equatable {
    let state: SleepActivityAttributes.ContentState
    /// When that morning was moved, if it was.
    let movedAt: Date?

    /// The nights before the mornings that haven't begun to ring, soonest first.
    static func upcoming(_ mornings: [String: Morning], checkIns: [String: CheckIn], shifts: [String: Int],
                         movedAt: [String: Date], goal: SleepGoal, now: Date) -> [BannerNight] {
        mornings.values
            .filter { !$0.isTest && !checkIns.covers($0) && $0.start > now }
            .sorted { $0.start < $1.start }
            .map { morning in
                BannerNight(state: .init(night: SleepNight(morningID: morning.id, wake: morning.start, goal: goal),
                                         desiredMinutes: goal.desiredMinutes,
                                         minimumMinutes: goal.minimumMinutes,
                                         deadline: morning.deadline,
                                         movedMinutes: shifts[morning.id] ?? 0),
                            movedAt: movedAt[morning.id])
            }
    }

    /// Whether the "under 6 h left" notification is due at the latest bedtime. Not when that's
    /// within minutes of a move ("Sleep 6 h" puts it right about then): the user just acted on it.
    func needsWarning(now: Date) -> Bool {
        guard state.night.latestBedtime > now else { return false }
        return movedAt.map { state.night.latestBedtime.timeIntervalSince($0) > 15 * 60 } ?? true
    }
}

// MARK: - The banner

/// Keeps the lock-screen sleep banner (a Live Activity), the below-minimum notification and the
/// background refresh in line with the upcoming night. `WakeModel` decides what the night is;
/// this type only talks to ActivityKit, UserNotifications and BackgroundTasks.
@MainActor
@Observable
final class SleepBanner {
    /// False when Live Activities are turned off for Wake Window in Settings.
    private(set) var activitiesEnabled = true
    /// Whether the below-minimum notification can show.
    private(set) var notificationStatus: UNAuthorizationStatus = .notDetermined
    /// The last thing that went wrong, in plain words, for the Sleep screen.
    private(set) var lastError: String?
    /// True while the demo banner from the Sleep screen is up.
    private(set) var isPreviewRunning = false

    /// How long the demo stays up.
    static let previewDuration: TimeInterval = 5 * 60

    @ObservationIgnored private var boundaryTask: Task<Void, Never>?
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    /// The demo's latest content. `Activity.content` catches up with an update only a moment
    /// later, so two quick taps would otherwise build on stale state. Nil in a fresh process
    /// (an intent can launch the app), where the activity's content is current.
    @ObservationIgnored private var previewState: SleepActivityAttributes.ContentState?
    private let center = UNUserNotificationCenter.current()

    /// The night and start time a real banner was last asked for. A banner the user swiped away
    /// (or that iOS ended after 8 hours) isn't asked for again unless something changes.
    private static let requestedKey = "bannerRequested"

    // MARK: Real nights

    /// Brings the banner, the notifications and the background refresh in line with the planned
    /// `nights`, soonest first. The banner shows the first one. Every night gets its notification,
    /// since the app may not run again before the later ones.
    /// - Parameter canStart: iOS lets the app start a Live Activity only on screen or from the
    ///   button of an alarm.
    /// - Parameter isOnScreen: Whether the user should hear about a banner that couldn't start. In
    ///   the background iOS may refuse, and the next time the app opens it works.
    /// - Returns: When the banner next changes phase, for the in-app timer.
    @discardableResult
    func apply(_ nights: [BannerNight], settings: BannerSettings, canStart: Bool, isOnScreen: Bool) async -> Date? {
        await refreshPermissions()
        // Read after the await: the round trip above can take a while.
        let now = Date.now
        let activities = Activity<SleepActivityAttributes>.activities.filter { !$0.attributes.isPreview }

        // 1. Nothing to count down to: clear everything.
        guard settings.isEnabled, let state = nights.first?.state, now < state.night.wake else {
            for activity in activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
            await removePendingNotifications(keeping: [])
            submitBackgroundRefresh(at: nil)
            UserDefaults.standard.removeObject(forKey: Self.requestedKey)
            return nil
        }

        let night = state.night
        let startsAt = night.desiredBedtime.addingTimeInterval(-Double(settings.leadMinutes) * 60)
        let requestKey = "\(night.morningID)|\(Int(startsAt.timeIntervalSince1970))"

        // 2. Keep the one banner that still fits tonight, end the rest.
        var current: Activity<SleepActivityAttributes>?
        for activity in activities {
            let sameNight = activity.attributes.morningID == night.morningID
            switch activity.activityState {
            case .pending, .active, .stale:
                // A banner still waiting to appear must start at the right time. One already on
                // screen keeps going with new content: a move from the lock screen runs in the
                // background, where no new banner could replace it.
                // (Compared within a second: the start went through ActivityKit's encoding.)
                let rightStart = activity.activityState != .pending
                    || abs(activity.attributes.startsAt.timeIntervalSince(startsAt)) < 1
                    || !canStart
                if sameNight, rightStart, current == nil {
                    current = activity
                } else {
                    await activity.end(nil, dismissalPolicy: .immediate)
                }
            default:
                // Ended by iOS after 8 hours or swiped away: leave tonight's be, clear older ones.
                if !sameNight { await activity.end(nil, dismissalPolicy: .immediate) }
            }
        }

        // 3–4. Update the banner, or ask for one.
        let content = Self.content(for: state, now: now)
        if let current {
            await current.update(content)
        } else if canStart, activitiesEnabled, UserDefaults.standard.string(forKey: Self.requestedKey) != requestKey {
            let attributes = SleepActivityAttributes(morningID: night.morningID, startsAt: startsAt, isPreview: false)
            do {
                if startsAt > now.addingTimeInterval(60) {
                    // Scheduled: iOS shows it in the evening even if the app isn't opened again.
                    _ = try Activity.request(attributes: attributes, content: content, pushType: nil,
                                             style: .standard,
                                             alertConfiguration: startAlert(for: state, leadMinutes: settings.leadMinutes),
                                             start: startsAt)
                } else {
                    _ = try Activity.request(attributes: attributes, content: content, pushType: nil, style: .standard)
                }
                UserDefaults.standard.set(requestKey, forKey: Self.requestedKey)
                lastError = nil
            } catch {
                if isOnScreen { lastError = "Couldn't put the banner on the lock screen: \(error.localizedDescription)" }
            }
        }

        // 5–6. The notifications at the latest bedtimes, and a background refresh at the next change.
        await scheduleBelowMinimumNotifications(for: nights, now: now)
        let next = night.nextBoundary(after: now)
        submitBackgroundRefresh(at: next)
        return next
    }

    /// Takes a night's banner off the lock screen right away (check-in done, alarm ringing).
    func endActivities(for morningID: String) async {
        for activity in Activity<SleepActivityAttributes>.activities where activity.attributes.morningID == morningID {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    /// Removes a night's below-minimum notification, waiting or already shown.
    func removeNotifications(for morningID: String) async {
        await Self.removeNotifications([SleepBannerIDs.notification(for: morningID)], delivered: true)
    }

    /// After a move: a below-minimum notification that was already shown names the old alarm time.
    func removeShownNotification(for morningID: String) async {
        await Self.removeNotifications([SleepBannerIDs.notification(for: morningID)], pending: false, delivered: true)
    }

    /// While the app runs, refresh at the next phase boundary. iOS suspends the app soon after it
    /// leaves the screen, so this mostly helps while the app is open. The stale date, the
    /// notification and the background refresh cover the rest.
    func refresh(at date: Date?, perform: @escaping @MainActor () async -> Void) {
        boundaryTask?.cancel()
        boundaryTask = nil
        guard let date else { return }
        boundaryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow) + 1))
            guard !Task.isCancelled else { return }
            // Cleared first, so the refresh it triggers doesn't cancel this task halfway.
            self?.boundaryTask = nil
            await perform()
        }
    }

    // MARK: Permissions

    func refreshPermissions() async {
        activitiesEnabled = ActivityAuthorizationInfo().areActivitiesEnabled
        notificationStatus = await center.notificationSettings().authorizationStatus
    }

    /// Asks once. iOS shows the prompt only the first time anyway.
    func requestNotificationPermissionIfNeeded() async {
        await refreshPermissions()
        guard notificationStatus == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
        await refreshPermissions()
    }

    /// The notification's two buttons. Registered again whenever the minimum may have changed,
    /// because the "Sleep 6 h" title names it. Neither button opens the app.
    static func registerNotificationCategory(minimumMinutes: Int) {
        let sleepTitle = "Sleep \(SleepGoal.text(minutes: minimumMinutes))"
        // A synchronous round trip to the notification daemon: kept off the main thread.
        Task.detached(priority: .utility) {
            let sleep = UNNotificationAction(identifier: SleepBannerIDs.minimumSleepAction, title: sleepTitle, options: [])
            let later = UNNotificationAction(identifier: SleepBannerIDs.plus30Action, title: "+30 min", options: [])
            let category = UNNotificationCategory(identifier: SleepBannerIDs.category, actions: [sleep, later],
                                                  intentIdentifiers: [], options: [])
            UNUserNotificationCenter.current().setNotificationCategories([category])
        }
    }

    // MARK: Preview

    /// A demo night that runs through every phase in three minutes: bedtime after 1 minute, under
    /// the minimum after 2, the alarm after 3. It ends after 5 minutes and never touches a real alarm.
    func startPreview(goal: SleepGoal, windowMinutes: Int) async {
        await endPreview()
        await refreshPermissions()
        guard activitiesEnabled else {
            lastError = "Live Activities are off for Wake Window. Turn them on in Settings to see the banner."
            return
        }
        // Read after the awaits, so the demo's minutes really start now.
        let now = Date.now
        let wake = now.addingTimeInterval(180)
        let night = SleepNight(morningID: SleepBannerIDs.previewMorning, wake: wake,
                               desiredBedtime: now.addingTimeInterval(60),
                               latestBedtime: now.addingTimeInterval(120))
        let state = SleepActivityAttributes.ContentState(
            night: night, desiredMinutes: goal.desiredMinutes, minimumMinutes: goal.minimumMinutes,
            deadline: wake.addingTimeInterval(Double(windowMinutes) * 60), movedMinutes: 0)
        let attributes = SleepActivityAttributes(morningID: SleepBannerIDs.previewMorning, startsAt: now, isPreview: true)
        do {
            _ = try Activity.request(attributes: attributes, content: Self.content(for: state, now: now),
                                     pushType: nil, style: .standard)
            previewState = state
            isPreviewRunning = true
            lastError = nil
        } catch {
            lastError = "Couldn't show the preview banner: \(error.localizedDescription)"
            return
        }
        await addNotification(for: state, isPreview: true)
        runPreviewClock()
    }

    /// The demo's buttons move only the demo.
    func movePreview(_ move: BannerMove) async {
        guard let activity = previewActivity else { return }
        let now = Date.now
        let state = previewState ?? activity.content.state
        let minutes: Int
        switch move {
        case .plus30:
            minutes = 30
        case .minimumSleep:
            let target = MorningShift.roundedUp(now.addingTimeInterval(Double(state.minimumMinutes) * 60))
            minutes = Int((target.timeIntervalSince(state.night.wake) / 60).rounded(.up))
        }
        guard minutes > 0 else { return }
        let moved = state.moved(byMinutes: minutes)
        previewState = moved
        await activity.update(Self.content(for: moved, now: now))
        await removeNotifications(for: SleepBannerIDs.previewMorning)
        runPreviewClock()
    }

    func endPreview() async {
        previewTask?.cancel()
        previewTask = nil
        await finishPreview()
    }

    /// When the app comes back: end a demo that has run its time, or pick its clock back up.
    func resumePreview() async {
        guard let activity = previewActivity else {
            isPreviewRunning = false
            return
        }
        guard Date.now < activity.attributes.startsAt.addingTimeInterval(Self.previewDuration) else {
            await endPreview()
            return
        }
        isPreviewRunning = true
        await activity.update(Self.content(for: previewState ?? activity.content.state, now: .now))
        runPreviewClock()
    }

    private var previewActivity: Activity<SleepActivityAttributes>? {
        Activity<SleepActivityAttributes>.activities.first {
            $0.attributes.isPreview && [.pending, .active, .stale].contains($0.activityState)
        }
    }

    /// Redraws the demo at each phase boundary and ends it on time, while the app is running.
    private func runPreviewClock() {
        previewTask?.cancel()
        previewTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let activity = self.previewActivity else {
                    self?.isPreviewRunning = false
                    return
                }
                let endsAt = activity.attributes.startsAt.addingTimeInterval(Self.previewDuration)
                let now = Date.now
                guard now < endsAt else {
                    await self.finishPreview()
                    return
                }
                let state = self.previewState ?? activity.content.state
                let next = min(state.night.nextBoundary(after: now) ?? endsAt, endsAt)
                try? await Task.sleep(for: .seconds(next.timeIntervalSince(now) + 0.5))
                guard !Task.isCancelled else { return }
                if let activity = self.previewActivity, Date.now < endsAt {
                    await activity.update(Self.content(for: self.previewState ?? activity.content.state, now: .now))
                }
            }
        }
    }

    private func finishPreview() async {
        for activity in Activity<SleepActivityAttributes>.activities where activity.attributes.isPreview {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        await removeNotifications(for: SleepBannerIDs.previewMorning)
        previewState = nil
        isPreviewRunning = false
    }

    // MARK: Helpers

    /// The banner redraws on its own at `staleDate`, which is set to the next phase boundary.
    private static func content(for state: SleepActivityAttributes.ContentState,
                                now: Date) -> ActivityContent<SleepActivityAttributes.ContentState> {
        ActivityContent(state: state, staleDate: state.night.nextBoundary(after: now),
                        relevanceScore: state.relevance(at: now))
    }

    private func startAlert(for state: SleepActivityAttributes.ContentState, leadMinutes: Int) -> AlertConfiguration {
        AlertConfiguration(
            title: LocalizedStringResource(stringLiteral: "Bedtime in \(SleepGoal.text(minutes: leadMinutes))"),
            body: LocalizedStringResource(stringLiteral:
                "Sleep by \(Self.time(state.night.desiredBedtime)) to get \(SleepGoal.text(minutes: state.desiredMinutes))"),
            sound: .default)
    }

    private func scheduleBelowMinimumNotifications(for nights: [BannerNight], now: Date) async {
        let due = nights.filter { $0.needsWarning(now: now) }.map(\.state)
        await removePendingNotifications(keeping: Set(due.map { SleepBannerIDs.notification(for: $0.night.morningID) }))
        for state in due {
            await addNotification(for: state, isPreview: false)
        }
    }

    /// "Under 6 h of sleep left", at the latest bedtime, with the same two buttons as the banner.
    private func addNotification(for state: SleepActivityAttributes.ContentState, isPreview: Bool) async {
        Self.registerNotificationCategory(minimumMinutes: state.minimumMinutes)
        let content = UNMutableNotificationContent()
        content.title = "Under \(SleepGoal.text(minutes: state.minimumMinutes)) of sleep left"
        content.body = (isPreview ? "Preview. " : "")
            + "Alarm at \(Self.time(state.night.wake)). Move it, just for this morning?"
        content.sound = .default
        content.categoryIdentifier = SleepBannerIDs.category
        content.threadIdentifier = "sleep"
        content.userInfo = [SleepBannerIDs.morningIDKey: state.night.morningID]
        let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second],
                                                   from: state.night.latestBedtime)
        let request = UNNotificationRequest(identifier: SleepBannerIDs.notification(for: state.night.morningID),
                                            content: content,
                                            trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false))
        // Fails only when notifications are off, which the Sleep screen already points out.
        try? await center.add(request)
    }

    /// Clears the other waiting below-minimum notifications. The demo's is left alone.
    private func removePendingNotifications(keeping keep: Set<String>) async {
        let preview = SleepBannerIDs.notification(for: SleepBannerIDs.previewMorning)
        let stale = await center.pendingNotificationRequests()
            .map(\.identifier)
            .filter { SleepBannerIDs.isBelowMinimumNotification($0) && !keep.contains($0) && $0 != preview }
        if !stale.isEmpty { await Self.removeNotifications(stale, delivered: false) }
    }

    /// Removing notifications is a synchronous round trip to the notification daemon, which can
    /// take seconds (over a minute right after a Simulator reboot). So it runs off the main
    /// thread, and is awaited so it can't land after a later `add` of the same identifier.
    private static func removeNotifications(_ ids: [String], pending: Bool = true, delivered: Bool) async {
        await Task.detached(priority: .userInitiated) {
            let center = UNUserNotificationCenter.current()
            if pending { center.removePendingNotificationRequests(withIdentifiers: ids) }
            if delivered { center.removeDeliveredNotifications(withIdentifiers: ids) }
        }.value
    }

    private func submitBackgroundRefresh(at date: Date?) {
        // Submitting and cancelling can block, so they stay off the main thread.
        Task.detached(priority: .utility) {
            guard let date else {
                BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: SleepBannerIDs.refreshTask)
                return
            }
            let request = BGAppRefreshTaskRequest(identifier: SleepBannerIDs.refreshTask)
            request.earliestBeginDate = date
            do {
                if #available(iOS 27.0, *) {
                    try await BGTaskScheduler.shared.submitTaskRequest(request)
                } else {
                    try BGTaskScheduler.shared.submit(request)
                }
            } catch {
                // Not allowed in the Simulator, or Background App Refresh is off. The banner still
                // redraws at its stale date, the notification still fires and the app catches up
                // when opened, so there is nothing to tell the user.
            }
        }
    }

    private static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}
