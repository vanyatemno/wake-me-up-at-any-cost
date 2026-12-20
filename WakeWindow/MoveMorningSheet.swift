import SwiftUI

/// Moves the upcoming morning's whole window later, just for that morning: quick moves, a custom
/// time (up to 3 h after the plan) and undo. Interim Form styling; the redesign restyles it.
struct MoveMorningSheet: View {
    @Environment(WakeModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// The custom first-alarm time, nil until the user turns the wheel.
    @State private var customStart: Date?

    var body: some View {
        NavigationStack {
            Group {
                if let move = model.upcomingMove {
                    form(move)
                } else {
                    ContentUnavailableView("No upcoming alarm", systemImage: "alarm",
                                           description: Text("Once alarms are allowed and scheduled, you can move the next morning here."))
                }
            }
            .navigationTitle("Move just this morning")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onAppear { model.clearMoveMessage() }
    }

    private func form(_ move: UpcomingMove) -> some View {
        Form {
            Section {
                LabeledContent("First alarm", value: timeText(move.morning.start))
                LabeledContent("Up by", value: timeText(move.morning.deadline))
                if move.isMoved {
                    Label("Moved \(SleepGoal.text(minutes: move.shiftMinutes)) later than planned (\(timeText(move.plannedStart)))",
                          systemImage: "arrow.forward.circle.fill")
                        .foregroundStyle(.orange)
                        .font(.subheadline)
                }
            } header: {
                Text(dayTitle(move.morning.start))
            } footer: {
                Text("Moving shifts the whole window, the first alarm, the deadline and every alarm in between. The next mornings stay as planned.")
            }

            if let message = model.lastMoveMessage {
                Section {
                    Label(message, systemImage: "info.circle.fill")
                        .foregroundStyle(.orange)
                }
            }

            Section("Quick moves") {
                // Re-worked out every minute: "Sleep 6 h" depends on the time right now.
                TimelineView(.everyMinute) { context in
                    let minimum = SleepGoal.text(minutes: model.sleepGoal.minimumMinutes)
                    if let target = model.firstAlarm(after: .minimumSleep, now: context.date) {
                        moveButton("Sleep \(minimum) → \(timeText(target))", .minimumSleep)
                    } else {
                        Text("Your alarm already leaves you \(minimum) of sleep")
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach([15, 30, 60], id: \.self) { minutes in
                    let move = MorningMove.later(minutes: minutes)
                    if let target = model.firstAlarm(after: move) {
                        moveButton("+\(SleepGoal.text(minutes: minutes)) → \(timeText(target))", move)
                    } else {
                        Text("+\(SleepGoal.text(minutes: minutes)): as late as it goes")
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                DatePicker("First alarm", selection: customBinding(move),
                           in: move.earliestStart...move.latestStart, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                let custom = customStart ?? move.morning.start
                Button("Move first alarm to \(timeText(custom))") {
                    perform(.to(custom))
                }
                .disabled(Calendar.current.isDate(custom, equalTo: move.morning.start, toGranularity: .minute))
            } header: {
                Text("Pick a time")
            } footer: {
                Text("Up to \(SleepGoal.text(minutes: MorningShift.maxMinutes)) after the planned \(timeText(move.plannedStart)).")
            }

            if move.isMoved {
                Section {
                    Button("Undo move", role: .destructive) {
                        customStart = nil
                        Task { await model.resetMove(for: move.morning.id) }
                    }
                } footer: {
                    Text("Back to the planned \(timeText(move.plannedStart)).")
                }
            }
        }
    }

    private func moveButton(_ title: String, _ move: MorningMove) -> some View {
        Button(title) { perform(move) }
            .monospacedDigit()
    }

    private func perform(_ move: MorningMove) {
        customStart = nil
        Task { await model.moveUpcomingMorning(move) }
    }

    private func customBinding(_ move: UpcomingMove) -> Binding<Date> {
        Binding(get: { customStart ?? move.morning.start },
                set: { customStart = $0 })
    }

    /// "Tomorrow morning", "Today", or the weekday for a morning further out.
    private func dayTitle(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "This morning" }
        if calendar.isDateInTomorrow(date) { return "Tomorrow morning" }
        return date.formatted(.dateTime.weekday(.wide)) + " morning"
    }

    private func timeText(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}
