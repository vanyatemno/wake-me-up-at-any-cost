import SwiftUI
import UIKit
import AlarmKit

/// The second tab: the wake-up window (start, deadline, how often it rings), the days, how the
/// wake-up check is answered, and a test run.
struct AlarmView: View {
    @Environment(WakeModel.self) private var model
    @State private var editing: TimeField?

    var body: some View {
        @Bindable var model = model

        TabPage(title: "Alarm") {
            UnderwayCard()
            Card {
                Toggle(isOn: $model.plan.isEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Wake-up alarms")
                            .font(.body.weight(.semibold))
                        Text(model.plan.isEnabled ? "\(model.plan.daysText) · \(alarmCountText)" : "Off. Nothing will ring")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(ClassicToggleStyle())
            }

            if let notice = model.plan.notice(ringing: model.ringingPlan) {
                NoticeRow(text: notice, tint: Theme.warning)
            }
            if let problem = missingAlarms {
                NoticeRow(text: problem, tint: Theme.warning)
            }

            HStack(spacing: 12) {
                TimeTile(title: "Start waking", caption: "First alarm", time: model.plan.startToday) {
                    editing = .start
                }
                TimeTile(title: "Up by", caption: "Deadline", time: model.plan.deadlineToday) {
                    editing = .deadline
                }
            }
            .fixedSize(horizontal: false, vertical: true)   // both tiles as tall as the taller one

            WindowCard()
            CardFooter("The phone rings at the start time, keeps ringing every few minutes, and rings one last time at your deadline. Only solving the wake-up check in the app stops the chain. Stopping a single alarm doesn't.")

            DaysCard()

            WakeCheckCard()
            if model.wakeCheck.method == .fingers {
                CardFooter("The camera only runs during the check. Video stays on your phone.")
            }

            TestRunCard()
            CardFooter("Then lock the phone and switch it to silent. AlarmKit alarms ring anyway.")
        }
        .sheet(item: $editing) { field in
            switch field {
            case .start:
                TimePickerSheet(title: "Start waking",
                                message: "The first alarm. The deadline moves with it, so the window keeps its length.",
                                time: wakeTimeBinding)
                    .environment(model)
            case .deadline:
                TimePickerSheet(title: "Up by",
                                message: "Your deadline. The last alarm rings at this time; the first one stays put.",
                                time: deadlineBinding)
                    .environment(model)
            }
        }
        .onChange(of: model.activeChallenge?.id) { _, due in
            // The check can't cover the screen while a sheet is up.
            if due != nil { editing = nil }
        }
    }

    private var alarmCountText: String {
        guard model.ringingPlan.problem == nil else { return "Nothing will ring" }
        let count = model.ringingPlan.alarmOffsets.count
        return count == 1 ? "1 alarm" : "\(count) alarms"
    }

    /// "Only 5 of 7 alarms could be set for tomorrow", and why.
    private var missingAlarms: String? {
        guard model.plan.isEnabled, model.authorization == .authorized,
              let next = model.nextMorning(), let shortfall = model.shortfalls[next.id]
        else { return nil }
        return ["\(shortfall.text) (\(next.start.relativeDayText)).", model.lastError].compactMap(\.self).joined(separator: " ")
    }

    /// Moving the start time moves the whole window; the deadline keeps its distance.
    private var wakeTimeBinding: Binding<Date> {
        Binding(
            get: { model.plan.startToday },
            set: { newValue in
                let c = Calendar.current.dateComponents([.hour, .minute], from: newValue)
                var plan = model.plan
                plan.wakeHour = c.hour ?? 7
                plan.wakeMinute = c.minute ?? 0
                model.plan = plan
            })
    }

    /// Setting the deadline changes the window's length; the start stays put.
    private var deadlineBinding: Binding<Date> {
        Binding(
            get: { model.plan.deadlineToday },
            set: { newValue in
                let c = Calendar.current.dateComponents([.hour, .minute], from: newValue)
                let deadlineMinutes = (c.hour ?? 0) * 60 + (c.minute ?? 0)
                let wakeMinutes = model.plan.wakeHour * 60 + model.plan.wakeMinute
                model.plan.windowMinutes = (deadlineMinutes - wakeMinutes + 1440) % 1440
            })
    }
}

/// Which time the picker sheet edits.
private enum TimeField: Identifiable {
    case start, deadline
    var id: Self { self }
}

// MARK: - Times

/// A big time in a card, with a chevron like Health's tappable cards. Tapping it opens the
/// wheel picker.
private struct TimeTile: View {
    let title: String
    let caption: String
    let time: Date
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.alarm)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                Text(time.timeText)
                    .font(Theme.number(size: 34))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(caption)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(Theme.cardPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.card, in: Theme.cardShape)
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(caption.lowercased())")
        .accessibilityValue(time.timeText)
        .accessibilityHint("Opens a time picker")
        .accessibilityAddTraits(.isButton)
    }
}

/// A wheel picker in a full-height sheet, with the Done button in the sheet itself rather than a
/// toolbar. Shorter sheets float inset from the screen edges on iOS 26 and later; a full-height
/// one stays edge to edge, as in iOS 15. The window above the wheel follows it live.
private struct TimePickerSheet: View {
    let title: String
    let message: String
    @Binding var time: Date
    @Environment(WakeModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spacing) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 24)

                Card {
                    CardHeader("Wake-up window", systemImage: "alarm.fill", tint: Theme.alarm) {
                        Text(SleepGoal.text(minutes: model.plan.windowMinutes))
                    }
                    Text("\(model.plan.startToday.timeText) → \(model.plan.deadlineToday.timeText)")
                        .font(Theme.number(size: 34))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    if model.plan.problem == nil {
                        WindowTimeline(offsets: model.plan.alarmOffsets, windowMinutes: model.plan.windowMinutes,
                                       start: model.plan.startToday)
                    } else if let notice = model.plan.notice(ringing: model.ringingPlan) {
                        Text(notice)
                            .font(.footnote)
                            .foregroundStyle(Theme.warning)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                DatePicker(title, selection: $time, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                    .background(Theme.card, in: Theme.cardShape)

                Button("Done") { dismiss() }
                    .buttonStyle(FilledButtonStyle())
            }
            .padding(.horizontal, Theme.sideMargin)
            .padding(.bottom, 28)
        }
        .scrollEdgeEffectHidden(true, for: .all)
        .background(Theme.background)
        .tint(Theme.accent)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.background)
        .presentationCornerRadius(10)
    }
}

// MARK: - Window

/// How long the window is and how often it rings, with the timeline of every alarm.
private struct WindowCard: View {
    @Environment(WakeModel.self) private var model

    private static let windowChoices = [15, 30, 45, 60, 90]

    var body: some View {
        @Bindable var model = model

        Card {
            CardHeader("Wake-up window", systemImage: "timer", tint: Theme.alarm) {
                Text(SleepGoal.text(minutes: model.plan.windowMinutes))
            }

            HStack(spacing: 6) {
                ForEach(Self.windowChoices, id: \.self) { minutes in
                    ChipButton(title: minutes == 90 ? "1.5 h" : SleepGoal.text(minutes: minutes),
                               isSelected: model.plan.windowMinutes == minutes) {
                        model.plan.windowMinutes = minutes
                    }
                    .accessibilityLabel("\(SleepGoal.text(minutes: minutes)) window")
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Ring every")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                ClassicSegmentedControl(title: "Ring every", options: WakePlan.intervalChoices,
                                        selection: $model.plan.intervalMinutes) { "\($0) min" }
            }

            if model.plan.problem == nil {
                WindowTimeline(offsets: model.plan.alarmOffsets, windowMinutes: model.plan.windowMinutes,
                               start: model.plan.startToday)
            }
        }
    }
}

// MARK: - Days

/// Which weekdays the alarms ring, in the order the user's calendar shows them.
private struct DaysCard: View {
    @Environment(WakeModel.self) private var model

    var body: some View {
        Card {
            CardHeader("Days", systemImage: "calendar", tint: Theme.alarm) {
                Text(model.plan.daysText)
            }

            HStack(spacing: 0) {
                ForEach(orderedWeekdays, id: \.self) { day in
                    DayCircle(day: day, isOn: model.plan.weekdays.contains(day)) { toggle(day) }
                        .frame(maxWidth: .infinity)
                }
            }

            HStack(spacing: 8) {
                ChipButton(title: "Weekdays", isSelected: model.plan.weekdays == [2, 3, 4, 5, 6]) {
                    model.plan.weekdays = [2, 3, 4, 5, 6]
                }
                ChipButton(title: "Every day", isSelected: model.plan.weekdays == Set(1...7)) {
                    model.plan.weekdays = Set(1...7)
                }
            }
        }
    }

    /// Weekday numbers (1 = Sunday) in the order the user's calendar shows them.
    private var orderedWeekdays: [Int] {
        let first = Calendar.current.firstWeekday
        return (0..<7).map { (first - 1 + $0) % 7 + 1 }
    }

    private func toggle(_ day: Int) {
        if model.plan.weekdays.contains(day) {
            model.plan.weekdays.remove(day)
        } else {
            model.plan.weekdays.insert(day)
        }
    }
}

/// One weekday: filled with the tint when the alarms ring that day.
private struct DayCircle: View {
    let day: Int
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(Calendar.current.veryShortWeekdaySymbols[day - 1])
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isOn ? Color.white : Color.primary)
                .frame(width: 40, height: 40)
                .background(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(.tertiarySystemFill)), in: Circle())
                .frame(minWidth: Theme.minTapSize, minHeight: Theme.minTapSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
        .animation(.easeInOut(duration: 0.15), value: isOn)
        .accessibilityLabel(Calendar.current.weekdaySymbols[day - 1])
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - Wake-up check

/// How the wake-up check is answered: typed, or held up to the front camera with your fingers.
private struct WakeCheckCard: View {
    @Environment(WakeModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var cameraStatus = CameraAccess.status

    var body: some View {
        @Bindable var model = model

        Card {
            CardHeader("Wake-up check", systemImage: "hand.raised.fill", tint: Theme.alarm) {
                Text(model.wakeCheck.method.title)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Answer with")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                ClassicSegmentedControl(title: "Answer with", options: WakeCheckMethod.allCases,
                                        selection: $model.wakeCheck.method) { $0.title }
            }

            Text(model.wakeCheck.method == .fingers
                 ? "Three math problems with answers from 1 to 5. Hold up the answer to the front camera for a second."
                 : "Three math problems. Type each answer.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if model.wakeCheck.method == .fingers {
                Toggle(isOn: $model.wakeCheck.allowsKeypadFallback) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Keypad if the camera fails")
                            .font(.body.weight(.semibold))
                        Text("Type the answers when the camera is off or can't see your hand")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(ClassicToggleStyle())

                if cameraStatus == .blocked {
                    NoticeRow(text: model.wakeCheck.allowsKeypadFallback
                              ? "Camera access is off for Wake Window, so the check will use the keypad. Allow the camera in Settings."
                              : "Camera access is off for Wake Window, so the check can't be solved. Allow the camera in Settings, or turn on the keypad above.",
                              tint: Theme.warning)
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        Button("Open Settings") { openURL(url) }
                            .buttonStyle(TintedButtonStyle())
                    }
                }
            }
        }
        .onAppear { cameraStatus = CameraAccess.status }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { cameraStatus = CameraAccess.status }
        }
        .onChange(of: model.wakeCheck.method) { _, method in
            // Ask now, so the permission prompt doesn't first appear at 7 am.
            guard method == .fingers, CameraAccess.status == .undetermined else { return }
            Task {
                _ = await CameraAccess.request()
                cameraStatus = CameraAccess.status
            }
        }
    }
}

// MARK: - Test run

/// Three alarms a minute apart, to check that they really ring on this phone. Once started, the
/// card shows when the first alarm rings, so the test doesn't look like it did nothing (and a
/// second tap doesn't quietly push the alarms back a minute).
private struct TestRunCard: View {
    @Environment(WakeModel.self) private var model
    /// Between the tap and the alarms being scheduled.
    @State private var isStarting = false
    /// The last start ended without alarms (permission refused, AlarmKit failed).
    @State private var startFailed = false

    var body: some View {
        Card {
            CardHeader("Test run", systemImage: "play.circle.fill", tint: Theme.alarm)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                content(status: model.testRunStatus(at: context.date), now: context.date)
            }
        }
    }

    @ViewBuilder
    private func content(status: TestRunStatus?, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            switch status {
            case .waiting(let firstAlarm):
                statusText("First alarm at \(firstAlarm.formatted(date: .omitted, time: .standard)), in \(Self.seconds(until: firstAlarm, from: now)) s",
                           detail: "Then two more, one minute apart. Solve the wake-up check to stop them.")
                restartButton
            case .ringing(let lastAlarm):
                statusText("Test alarms ringing until \(lastAlarm.formatted(date: .omitted, time: .standard))",
                           detail: "Solve the wake-up check to stop them.")
                restartButton
            case nil:
                Text("Three alarms, one minute apart, starting in a minute. Solve the wake-up check to stop them.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: start) {
                    Label("Test now: 3 alarms, 1 min apart", systemImage: "play.fill")
                }
                .buttonStyle(FilledButtonStyle())
                .disabled(model.authorization == .denied || isStarting)
                if model.authorization == .denied {
                    warning("Alarms are blocked for Wake Window. Allow them in Settings first.")
                } else if startFailed {
                    warning(model.lastError ?? "Couldn't set the test alarms. Try again.")
                }
            }
        }
    }

    private func statusText(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.headline)
                .monospacedDigit()
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    /// Starting again is allowed, but says what it does.
    private var restartButton: some View {
        Button("Restart test", action: start)
            .buttonStyle(TintedButtonStyle())
            .disabled(isStarting)
    }

    private func warning(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(Theme.warning)
    }

    private func start() {
        isStarting = true
        startFailed = false
        Task {
            await model.startTestRun()
            startFailed = model.testRunStatus() == nil
            isStarting = false
        }
    }

    private static func seconds(until date: Date, from now: Date) -> Int {
        max(1, Int(date.timeIntervalSince(now).rounded(.up)))
    }
}
