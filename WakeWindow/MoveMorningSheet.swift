import SwiftUI

/// Moves the upcoming morning's whole window later, just for that morning: quick moves, a custom
/// time (up to 3 h after the plan) and undo. The Done button sits in the sheet itself, not in a
/// toolbar, which would pick up Liquid Glass.
struct MoveMorningSheet: View {
    @Environment(WakeModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// The custom first-alarm time, nil until the user turns the wheel.
    @State private var customStart: Date?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spacing) {
                header
                if let move = model.upcomingMove {
                    content(move)
                } else {
                    Card {
                        EmptyStateView(title: "No upcoming alarm",
                                       message: "Once alarms are allowed and scheduled, you can move the next morning here.",
                                       systemImage: "alarm", tint: Theme.alarm)
                    }
                }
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
        .onAppear { model.clearMoveMessage() }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Move just this morning")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            Button("Done") { dismiss() }
                .font(.headline)
                .foregroundStyle(.tint)
                .frame(minWidth: Theme.minTapSize, minHeight: Theme.minTapSize)
                .contentShape(Rectangle())
                .buttonStyle(PressableButtonStyle())
        }
        .padding(.top, 20)
    }

    @ViewBuilder
    private func content(_ move: UpcomingMove) -> some View {
        MorningCard(move: move)
        CardFooter("Moving shifts the whole window, the first alarm, the deadline and every alarm in between. The next mornings stay as planned.")

        if let message = model.lastMoveMessage {
            NoticeRow(text: message, systemImage: "info.circle.fill", tint: Theme.alarm)
        }

        SectionHeader("Quick moves")
        quickMoves

        SectionHeader("Pick a time")
        customTime(move)
        CardFooter("Up to \(SleepGoal.text(minutes: MorningShift.maxMinutes)) after the planned \(move.plannedStart.timeText).")

        if move.isMoved {
            Card {
                Button(role: .destructive) {
                    customStart = nil
                    Task { await model.resetMove(for: move.morning.id) }
                } label: {
                    Label("Undo move", systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(TintedButtonStyle())
            }
            CardFooter("Back to the planned \(move.plannedStart.timeText).")
        }
    }

    private var quickMoves: some View {
        Card {
            // Re-worked out every minute: "Sleep 6 h" depends on the time right now.
            TimelineView(.everyMinute) { context in
                let minimum = SleepGoal.text(minutes: model.sleepGoal.minimumMinutes)
                if let target = model.firstAlarm(after: .minimumSleep, now: context.date) {
                    Button {
                        perform(.minimumSleep)
                    } label: {
                        Label("Sleep \(minimum) → \(target.timeText)", systemImage: "bed.double.fill")
                            .monospacedDigit()
                    }
                    .buttonStyle(FilledButtonStyle())
                } else {
                    Label("Your alarm already leaves you \(minimum) of sleep", systemImage: "checkmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            HStack(spacing: 8) {
                ForEach([15, 30, 60], id: \.self) { minutes in
                    laterButton(minutes: minutes)
                }
            }
        }
    }

    /// "+30 min" over the time it would give, or grayed out once the morning can't go later.
    private func laterButton(minutes: Int) -> some View {
        let move = MorningMove.later(minutes: minutes)
        let target = model.firstAlarm(after: move)
        return Button {
            perform(move)
        } label: {
            VStack(spacing: 2) {
                Text("+\(SleepGoal.text(minutes: minutes))")
                    .font(.headline)
                Text(target.map { "→ \($0.timeText)" } ?? "At the limit")
                    .font(.caption)
                    .monospacedDigit()
                    .lineLimit(1)
            }
        }
        .buttonStyle(TintedButtonStyle(height: 58))
        .disabled(target == nil)
    }

    private func customTime(_ move: UpcomingMove) -> some View {
        Card {
            DatePicker("First alarm", selection: customBinding(move),
                       in: move.earliestStart...move.latestStart, displayedComponents: .hourAndMinute)
                .datePickerStyle(.wheel)
                .labelsHidden()
                .frame(maxWidth: .infinity)
            let custom = customStart ?? move.morning.start
            Button("Move first alarm to \(custom.timeText)") {
                perform(.to(custom))
            }
            .buttonStyle(FilledButtonStyle())
            .disabled(Calendar.current.isDate(custom, equalTo: move.morning.start, toGranularity: .minute))
        }
    }

    private func perform(_ move: MorningMove) {
        customStart = nil
        Task { await model.moveUpcomingMorning(move) }
    }

    private func customBinding(_ move: UpcomingMove) -> Binding<Date> {
        Binding(get: { customStart ?? move.morning.start },
                set: { customStart = $0 })
    }
}

/// The morning being moved: its real times now, and how far it was moved.
private struct MorningCard: View {
    let move: UpcomingMove

    var body: some View {
        Card {
            CardHeader(dayTitle, systemImage: "alarm.fill", tint: Theme.alarm)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(move.morning.start.timeText) → \(move.morning.deadline.timeText)")
                    .font(Theme.number(size: 40))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .accessibilityLabel("First alarm \(move.morning.start.timeText), up by \(move.morning.deadline.timeText)")
                Text("First alarm → up by")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            if move.isMoved {
                Pill(text: "Moved \(SleepGoal.text(minutes: move.shiftMinutes)) later than the planned \(move.plannedStart.timeText)",
                     systemImage: "arrow.forward.circle.fill")
            } else {
                Pill(text: "As planned", systemImage: "checkmark.circle.fill", tint: Theme.history)
            }
        }
    }

    /// "Tomorrow morning", "This morning", or the weekday for a morning further out.
    private var dayTitle: String {
        let start = move.morning.start
        let calendar = Calendar.current
        if calendar.isDateInToday(start) { return "This morning" }
        if calendar.isDateInTomorrow(start) { return "Tomorrow morning" }
        return start.formatted(.dateTime.weekday(.wide)) + " morning"
    }
}
