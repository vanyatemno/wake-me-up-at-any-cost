import SwiftUI
import AlarmKit

struct ContentView: View {
    @Environment(WakeModel.self) private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        @Bindable var model = model

        NavigationStack {
            Form {
                if model.authorization == .denied {
                    permissionSection
                }
                summarySection
                windowSection
                sleepSection
                SleepBannerSection()
                daysSection
                testSection
                historySection
            }
            .navigationTitle("Wake Window")
        }
        .fullScreenCover(item: $model.activeChallenge) { morning in
            WakeChallengeView(morning: morning)
                .id(morning.id)   // a different morning gets a fresh check, not the last one's "done" screen
                .environment(model)
        }
    }

    // MARK: - Sections

    private var permissionSection: some View {
        Section {
            Label("Alarms are blocked for this app", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        } footer: {
            Text("Allow alarms in Settings, otherwise nothing will ring.")
        }
    }

    private var summarySection: some View {
        @Bindable var model = model
        return Section {
            Toggle(isOn: $model.plan.isEnabled) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(timeText(wakeDate)) → \(timeText(deadlineDate))")
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text(statusLine)
                        .font(.subheadline)
                        .foregroundStyle(model.plan.problem == nil ? Color.secondary : Color.red)
                }
            }
            .padding(.vertical, 6)

            if let error = model.lastError {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        }
    }

    private var windowSection: some View {
        @Bindable var model = model
        return Section {
            DatePicker("Start waking me at", selection: wakeTimeBinding, displayedComponents: .hourAndMinute)
            DatePicker("I must be up by", selection: deadlineBinding, displayedComponents: .hourAndMinute)

            VStack(alignment: .leading, spacing: 8) {
                Text("Quick window").font(.subheadline).foregroundStyle(.secondary)
                HStack {
                    ForEach([15, 30, 45, 60, 90], id: \.self) { minutes in
                        let selected = model.plan.windowMinutes == minutes
                        Button(minutes < 60 ? "\(minutes)m" : (minutes == 60 ? "1h" : "1.5h")) {
                            model.plan.windowMinutes = minutes
                        }
                        .buttonStyle(.bordered)
                        .tint(selected ? Color.accentColor : Color.secondary)
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 8) {
                Text("Ring every").font(.subheadline).foregroundStyle(.secondary)
                Picker("Ring every", selection: $model.plan.intervalMinutes) {
                    ForEach(WakePlan.intervalChoices, id: \.self) { Text("\($0) min").tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .padding(.vertical, 4)

            WindowTimeline(offsets: model.plan.alarmOffsets,
                           windowMinutes: model.plan.windowMinutes,
                           start: wakeDate)
                .padding(.vertical, 6)
        } header: {
            Text("Wake-up window")
        } footer: {
            Text("The phone rings at the start time, keeps ringing every few minutes, and rings one last time at your deadline. Only solving the wake-up check in the app stops the chain. Stopping a single alarm doesn't.")
        }
    }

    private var sleepSection: some View {
        Section {
            Stepper(value: desiredSleepBinding, in: SleepGoal.desiredRange, step: SleepGoal.step) {
                LabeledContent("Ideal sleep", value: SleepGoal.text(minutes: model.sleepGoal.desiredMinutes))
            }
            Stepper(value: minimumSleepBinding, in: SleepGoal.minimumRange, step: SleepGoal.step) {
                LabeledContent("At least", value: SleepGoal.text(minutes: model.sleepGoal.minimumMinutes))
            }
            LabeledContent("Go to bed by", value: timeText(model.sleepGoal.desiredBedtime(wakingAt: wakeDate)))
            LabeledContent("Latest bedtime", value: timeText(model.sleepGoal.latestBedtime(wakingAt: wakeDate)))
            TomorrowOnlyRow()
        } header: {
            Text("Sleep")
        } footer: {
            Text("Sleep is counted up to your first alarm, the start of your wake-up window, not your deadline. Go to bed after the latest bedtime and you'll get less than your minimum.")
        }
    }

    private var daysSection: some View {
        Section("Days") {
            HStack {
                ForEach(orderedWeekdays, id: \.self) { day in
                    let isOn = model.plan.weekdays.contains(day)
                    Button {
                        toggle(day)
                    } label: {
                        Text(Calendar.current.veryShortWeekdaySymbols[day - 1])
                            .font(.subheadline.bold())
                            .frame(width: 36, height: 36)
                            .background(isOn ? Color.accentColor : Color.secondary.opacity(0.15), in: Circle())
                            .foregroundStyle(isOn ? Color.white : Color.primary)
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity)
                }
            }
            HStack {
                Button("Weekdays") { model.plan.weekdays = [2, 3, 4, 5, 6] }
                Spacer()
                Button("Every day") { model.plan.weekdays = Set(1...7) }
            }
            .buttonStyle(.borderless)
            .font(.subheadline)
        }
    }

    private var testSection: some View {
        Section {
            Button {
                Task { await model.startTestRun() }
            } label: {
                Label("Test now: 3 alarms, 1 min apart", systemImage: "play.circle.fill")
            }
        } footer: {
            Text("Then lock the phone and switch it to silent. AlarmKit alarms ring anyway.")
        }
    }

    @ViewBuilder
    private var historySection: some View {
        if !model.recentCheckIns.isEmpty {
            Section {
                ForEach(model.recentCheckIns) { checkIn in
                    HStack {
                        Image(systemName: checkIn.wasOnTime ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .foregroundStyle(checkIn.wasOnTime ? Color.green : Color.orange)
                        Text(checkIn.at, format: .dateTime.weekday(.abbreviated).day().month())
                        Spacer()
                        Text(checkIn.wasOnTime
                             ? "\(checkIn.minutesBeforeDeadline) min early"
                             : "\(-checkIn.minutesBeforeDeadline) min late")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
            } header: {
                Text("Recent mornings")
            } footer: {
                Text("On-time streak: \(model.onTimeStreak)")
            }
        }
    }

    // MARK: - Helpers

    private var statusLine: String {
        if !model.plan.isEnabled { return "Alarms are off" }
        if let problem = model.plan.problem { return problem }
        let count = model.plan.alarmOffsets.count
        if let next = model.nextMorning {
            let day = next.start.formatted(.dateTime.weekday(.wide))
            // A one-day move: the next morning's real first alarm differs from the plan's.
            if let moved = model.shifts[next.id] {
                return "Next: \(day) · \(count) alarms · moved to \(timeText(next.start)) (+\(SleepGoal.text(minutes: moved)))"
            }
            return "Next: \(day) · \(count) alarms"
        }
        return "\(count) alarms each morning"
    }

    private var wakeDate: Date {
        Calendar.current.date(bySettingHour: model.plan.wakeHour, minute: model.plan.wakeMinute,
                              second: 0, of: .now) ?? .now
    }

    private var deadlineDate: Date {
        wakeDate.addingTimeInterval(Double(model.plan.windowMinutes) * 60)
    }

    private func timeText(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    /// Moving the start time moves the whole window; the deadline keeps its distance.
    private var wakeTimeBinding: Binding<Date> {
        Binding(
            get: { wakeDate },
            set: { newValue in
                let c = Calendar.current.dateComponents([.hour, .minute], from: newValue)
                var plan = model.plan
                plan.wakeHour = c.hour ?? 7
                plan.wakeMinute = c.minute ?? 0
                model.plan = plan
            })
    }

    private var deadlineBinding: Binding<Date> {
        Binding(
            get: { deadlineDate },
            set: { newValue in
                let c = Calendar.current.dateComponents([.hour, .minute], from: newValue)
                let deadlineMinutes = (c.hour ?? 0) * 60 + (c.minute ?? 0)
                let wakeMinutes = model.plan.wakeHour * 60 + model.plan.wakeMinute
                model.plan.windowMinutes = (deadlineMinutes - wakeMinutes + 1440) % 1440
            })
    }

    /// Steppers go through the goal's setters, which keep the minimum at or below the ideal.
    private var desiredSleepBinding: Binding<Int> {
        Binding(get: { model.sleepGoal.desiredMinutes },
                set: { model.sleepGoal.setDesired($0) })
    }

    private var minimumSleepBinding: Binding<Int> {
        Binding(get: { model.sleepGoal.minimumMinutes },
                set: { model.sleepGoal.setMinimum($0) })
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

// MARK: - Visual preview of the window

/// A bar from the wake-up time to the deadline, with a dot for every alarm.
struct WindowTimeline: View {
    let offsets: [Int]
    let windowMinutes: Int
    let start: Date

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { geo in
                let usable = max(geo.size.width - 16, 1)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(LinearGradient(colors: [.blue, .orange, .red],
                                             startPoint: .leading, endPoint: .trailing))
                        .opacity(0.3)
                        .frame(height: 8)
                    ForEach(offsets, id: \.self) { minute in
                        let isDeadline = minute == windowMinutes
                        Circle()
                            .fill(isDeadline ? Color.red : Color.accentColor)
                            .frame(width: isDeadline ? 16 : 10, height: isDeadline ? 16 : 10)
                            .offset(x: CGFloat(minute) / CGFloat(max(windowMinutes, 1)) * usable
                                       + (isDeadline ? 0 : 3))
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: 20)

            HStack {
                Text(start.formatted(date: .omitted, time: .shortened))
                Spacer()
                Text(offsets.isEmpty ? "—" : "\(offsets.count) alarms")
                Spacer()
                Text(start.addingTimeInterval(Double(windowMinutes) * 60)
                    .formatted(date: .omitted, time: .shortened))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
    }
}
