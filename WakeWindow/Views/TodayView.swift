import SwiftUI
import AlarmKit

/// The first tab: the next alarm, tonight's sleep and the streak at a glance.
struct TodayView: View {
    /// Opens the History tab from the streak card.
    let showHistory: () -> Void

    @Environment(WakeModel.self) private var model
    @State private var showsMoveSheet = false

    var body: some View {
        TabPage(title: "Today") {
            if model.authorization == .denied {
                PermissionCard()
            }
            UnderwayCard()
            NextAlarmCard()
            TonightCard(showsMoveSheet: $showsMoveSheet)
            StreakCard(open: showHistory)
        }
        .sheet(isPresented: $showsMoveSheet) {
            MoveMorningSheet()
                .environment(model)
        }
        .onChange(of: model.activeChallenge?.id) { _, due in
            // The check can't cover the screen while a sheet is up.
            if due != nil { showsMoveSheet = false }
        }
        .task {
            if DebugLaunch.opensMoveSheet { showsMoveSheet = true }
        }
    }
}

// MARK: - Alarms blocked

/// Without alarm permission nothing rings, so this comes first.
private struct PermissionCard: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        Card {
            CardHeader("Alarms are blocked", systemImage: "exclamationmark.triangle.fill", tint: Theme.warning)
            Text("Wake Window isn't allowed to set alarms, so nothing will ring. Allow alarms for Wake Window in Settings.")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            .buttonStyle(FilledButtonStyle(fill: Theme.warning))
        }
    }
}

// MARK: - Morning underway

/// While this morning's alarms wait for the check: why changing the alarms doesn't stop them,
/// and the way to the check. On the Today and Alarm tabs.
struct UnderwayCard: View {
    @Environment(WakeModel.self) private var model

    var body: some View {
        // Redrawn every minute: alarms ring on the minute.
        TimelineView(.everyMinute) { context in
            if let morning = model.underwayMorning(at: context.date) {
                Card {
                    CardHeader("Wake-up check", systemImage: "alarm.waves.left.and.right.fill", tint: Theme.warning)
                    Text(text(for: morning, at: context.date))
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Solve the check") { model.openCheck() }
                        .buttonStyle(FilledButtonStyle(fill: Theme.alarm))
                }
            }
        }
    }

    private func text(for morning: Morning, at now: Date) -> String {
        (now < morning.deadline
            ? "This morning's alarms keep ringing until \(morning.deadline.timeText). Only solving the check stops them."
            : "This morning's check is still open.")
            + " Changes to your alarms apply after that."
    }
}

// MARK: - Next alarm

/// The hero: the next morning's real times (after any one-day move), the on/off switch, and
/// what the plan will do. Redrawn every minute, so it moves on to the next morning by itself, and
/// "Tomorrow" becomes "Today" at midnight.
private struct NextAlarmCard: View {
    @Environment(WakeModel.self) private var model

    var body: some View {
        TimelineView(.everyMinute) { context in
            card(morning: nextMorning(at: context.date))
        }
    }

    private func card(morning: Morning?) -> some View {
        @Bindable var model = model
        let status = status(next: morning)
        let start = morning?.start ?? model.plan.startToday
        let deadline = morning?.deadline ?? model.plan.deadlineToday

        return Card {
            CardHeader("Next alarm", systemImage: "alarm.fill", tint: Theme.alarm) {
                Toggle("Alarms", isOn: $model.plan.isEnabled)
                    .toggleStyle(ClassicToggleStyle())
                    .labelsHidden()
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("\(start.timeText) → \(deadline.timeText)")
                    .font(Theme.number(size: 40))
                    .monospacedDigit()
                    .foregroundStyle(isActive ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .accessibilityLabel("From \(start.timeText) to \(deadline.timeText)")
                Text(status.text)
                    .font(.subheadline)
                    .foregroundStyle(status.isProblem ? Theme.warning : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let morning, let moved = model.shifts[morning.id], moved > 0 {
                Pill(text: "Moved +\(SleepGoal.text(minutes: moved)), just this morning",
                     systemImage: "arrow.forward.circle.fill")
            }

            if isActive {
                WindowTimeline(offsets: morning?.alarmOffsets ?? model.ringingPlan.alarmOffsets,
                               windowMinutes: morning?.windowMinutes ?? model.ringingPlan.windowMinutes,
                               start: start)
                    .padding(.top, 4)
            }

            if let error = model.lastError {
                NoticeRow(text: error, tint: Theme.warning)
            }
        }
    }

    /// The next real morning, once alarms are on and allowed. Its times include a one-day move.
    private func nextMorning(at now: Date) -> Morning? {
        guard model.plan.isEnabled, model.authorization == .authorized else { return nil }
        return model.nextMorning(at: now)
    }

    private var isActive: Bool {
        model.plan.isEnabled && model.ringingPlan.problem == nil
    }

    /// "Tomorrow · 7 alarms", or why nothing will ring.
    private func status(next: Morning?) -> (text: String, isProblem: Bool) {
        if !model.plan.isEnabled { return ("Alarms are off", false) }
        if let notice = model.plan.notice(ringing: model.ringingPlan) { return (notice, true) }
        let count = model.plan.alarmOffsets.count
        let alarms = count == 1 ? "1 alarm" : "\(count) alarms"
        if model.authorization == .denied { return ("Nothing will ring until alarms are allowed", true) }
        if let next {
            if let shortfall = model.shortfalls[next.id] {
                return ("\(next.start.relativeDayText) · \(shortfall.text)", true)
            }
            return ("\(next.start.relativeDayText) · \(alarms)", false)
        }
        return ("\(alarms) each morning · \(model.plan.daysText)", false)
    }
}

// MARK: - Tonight

/// Tonight's sleep against the goal, with a live countdown. Below the minimum, the move button
/// turns orange: that's when moving the alarm matters.
private struct TonightCard: View {
    @Binding var showsMoveSheet: Bool
    @Environment(WakeModel.self) private var model

    var body: some View {
        Card {
            CardHeader("Tonight", systemImage: "moon.stars.fill", tint: Theme.sleep) {
                Text("Goal \(SleepGoal.text(minutes: model.sleepGoal.desiredMinutes))")
            }

            // Redrawn every minute: the phase changes on the minute, and the next night takes over
            // once the alarm rings. The countdown ticks by itself.
            TimelineView(.everyMinute) { context in
                VStack(alignment: .leading, spacing: 12) {
                    if let night = night(at: context.date) {
                        let phase = night.phase(at: context.date)
                        NightStatus(night: night, phase: phase, now: context.date, goal: model.sleepGoal)
                        bedtimes(desired: night.desiredBedtime, latest: night.latestBedtime)
                        moveButton(isUrgent: phase == .belowMinimum, wake: night.wake)
                    } else {
                        Text(emptyMessage)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        let wake = model.plan.startToday
                        bedtimes(desired: model.sleepGoal.desiredBedtime(wakingAt: wake),
                                 latest: model.sleepGoal.latestBedtime(wakingAt: wake))
                    }
                }
            }

            if let message = model.lastMoveMessage {
                NoticeRow(text: message, systemImage: "info.circle.fill", tint: Theme.alarm) {
                    model.clearMoveMessage()
                }
            }
        }
    }

    /// The night before the next alarm. Without alarm permission there's nothing to count down to.
    private func night(at now: Date) -> SleepNight? {
        model.authorization == .authorized ? model.tonight(at: now) : nil
    }

    private var emptyMessage: String {
        if !model.plan.isEnabled { return "Alarms are off. For a \(model.plan.startToday.timeText) alarm you'd go to bed at:" }
        if model.authorization != .authorized { return "Once alarms are allowed, this counts down to bedtime and your first alarm. For \(model.plan.startToday.timeText):" }
        return "No alarm coming up. For a \(model.plan.startToday.timeText) alarm:"
    }

    private func bedtimes(desired: Date, latest: Date) -> some View {
        HStack(spacing: 12) {
            StatValue(title: "Go to bed by", value: desired.timeText)
            StatValue(title: "Latest bedtime", value: latest.timeText)
        }
    }

    private func moveButton(isUrgent: Bool, wake: Date) -> some View {
        Button {
            showsMoveSheet = true
        } label: {
            Label("Move \(wake.possessiveDayText) alarm", systemImage: "arrow.forward.circle.fill")
        }
        .buttonStyle(MoveButtonStyle(isUrgent: isUrgent))
        .disabled(model.upcomingMove == nil)
    }
}

/// Orange and filled below the minimum, quietly tinted otherwise.
private struct MoveButtonStyle: ButtonStyle {
    let isUrgent: Bool

    func makeBody(configuration: Configuration) -> some View {
        Group {
            if isUrgent {
                FilledButtonStyle(fill: Theme.alarm).makeBody(configuration: configuration)
            } else {
                TintedButtonStyle(color: Theme.sleep).makeBody(configuration: configuration)
            }
        }
    }
}

/// Where the night stands: a symbol, what the countdown means, and the countdown itself.
private struct NightStatus: View {
    let night: SleepNight
    let phase: SleepPhase
    let now: Date
    let goal: SleepGoal

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: symbol)
                .font(.title2.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 48, height: 48)
                .background(tint.opacity(0.15), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
                if isDaysAway {
                    Text("\(night.desiredBedtime.relativeDayText) \(night.desiredBedtime.timeText)")
                        .font(Theme.number(size: 28))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                } else if let target {
                    Text(timerInterval: now...max(target, now), countsDown: true)
                        .font(Theme.number(size: 34))
                        .monospacedDigit()
                } else {
                    Text(night.wake.timeText)
                        .font(Theme.number(size: 34))
                        .monospacedDigit()
                }
                Text(caption)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var isDaysAway: Bool { night.isDaysAway(at: now) }

    private var symbol: String {
        switch phase {
        case .windDown: "moon.stars.fill"
        case .sleepNow: "bed.double.fill"
        case .belowMinimum: "exclamationmark.triangle.fill"
        case .over: "sun.max.fill"
        }
    }

    private var tint: Color {
        phase == .belowMinimum ? Theme.alarm : Theme.sleep
    }

    private var title: String {
        if isDaysAway { return "Next bedtime" }
        return switch phase {
        case .windDown: "Bedtime in"
        case .sleepNow, .belowMinimum: "Wake-up in"
        case .over: "Good morning"
        }
    }

    /// What the countdown runs to. Nil once the alarm has rung.
    private var target: Date? {
        switch phase {
        case .windDown: night.desiredBedtime
        case .sleepNow, .belowMinimum: night.wake
        case .over: nil
        }
    }

    private var caption: String {
        let minimum = SleepGoal.text(minutes: goal.minimumMinutes)
        if isDaysAway {
            return "For \(SleepGoal.text(minutes: goal.desiredMinutes)) of sleep before \(night.wake.possessiveDayText) alarm"
        }
        switch phase {
        case .windDown: return "Asleep by \(night.desiredBedtime.timeText) for your \(SleepGoal.text(minutes: goal.desiredMinutes))"
        case .sleepNow: return "Asleep by \(night.latestBedtime.timeText) still gives you \(minimum)"
        case .belowMinimum: return "Under your \(minimum) minimum. Move the alarm, just for that morning?"
        case .over: return "Your first alarm has rung"
        }
    }
}

// MARK: - Streak

/// The on-time streak and the last seven check-ins. Opens History.
private struct StreakCard: View {
    let open: () -> Void
    @Environment(WakeModel.self) private var model

    var body: some View {
        Button(action: open) {
            Card {
                CardHeader("On-time streak", systemImage: "flame.fill", tint: Theme.history, showsChevron: true)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(model.onTimeStreak)")
                        .font(Theme.number(size: 40))
                        .monospacedDigit()
                    Text(model.onTimeStreak == 1 ? "morning" : "mornings")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    CheckInDots(checkIns: model.recentCheckIns)
                }
                if model.recentCheckIns.isEmpty {
                    Text("Solve the wake-up check before your deadline to start a streak.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .foregroundStyle(.primary)
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("On-time streak: \(model.onTimeStreak) \(model.onTimeStreak == 1 ? "morning" : "mornings")")
        .accessibilityHint("Shows your history")
        .accessibilityAddTraits(.isButton)
    }
}

/// Seven dots for the last seven mornings, oldest first: green on time, orange late, red missed,
/// gray where there's none yet.
struct CheckInDots: View {
    let checkIns: [CheckIn]

    var body: some View {
        let slots = Array(checkIns.prefix(7).reversed())
        HStack(spacing: 5) {
            ForEach(0..<7, id: \.self) { index in
                if index < slots.count {
                    Circle()
                        .fill(slots[index].tint)
                        .frame(width: 10, height: 10)
                } else {
                    Circle()
                        .fill(Color(.tertiarySystemFill))
                        .frame(width: 10, height: 10)
                }
            }
        }
        .accessibilityHidden(true)
    }
}
