import SwiftUI

/// The fourth tab: the on-time streak, the last seven days, and recent mornings. Test runs
/// never show here.
struct HistoryView: View {
    @Environment(WakeModel.self) private var model

    var body: some View {
        TabPage(title: "History") {
            if model.recentCheckIns.isEmpty {
                Card {
                    EmptyStateView(title: "No mornings yet",
                                   message: "After your alarm, solve the wake-up check in the app. Each morning shows up here, and every one before your deadline adds to your streak.",
                                   systemImage: "sunrise.fill", tint: Theme.history)
                }
                WeekStrip(checkIns: [])
            } else {
                StreakHero(checkIns: model.recentCheckIns, streak: model.onTimeStreak)
                WeekStrip(checkIns: model.history)
                SectionHeader("Recent mornings")
                RecentList(checkIns: model.recentCheckIns)
            }
        }
    }
}

// MARK: - Streak

/// The streak, big, with how the recent mornings went.
private struct StreakHero: View {
    let checkIns: [CheckIn]
    let streak: Int

    var body: some View {
        Card {
            CardHeader("On-time streak", systemImage: "flame.fill", tint: Theme.history)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(streak)")
                    .font(Theme.number(size: 56))
                    .monospacedDigit()
                    .foregroundStyle(Theme.history)
                Text(streak == 1 ? "morning in a row" : "mornings in a row")
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Divider()
            HStack(spacing: 12) {
                StatValue(title: "On time", value: "\(onTimeCount) of \(checkIns.count)")
                StatValue(title: "Average", value: averageText)
            }
        }
    }

    private var onTimeCount: Int {
        checkIns.filter(\.wasOnTime).count
    }

    /// The average margin before the deadline: "12 min early" or "4 min late". A missed morning has none.
    private var averageText: String {
        let margins = checkIns.filter { !$0.wasMissed }.map(\.minutesBeforeDeadline)
        guard !margins.isEmpty else { return "—" }
        let average = Int((Double(margins.reduce(0, +)) / Double(margins.count)).rounded())
        if average > 0 { return "\(average) min early" }
        if average < 0 { return "\(-average) min late" }
        return "On the dot"
    }
}

// MARK: - Last 7 days

/// One column per day for the last week, today on the right: green on time, orange late,
/// red missed, empty where no alarm rang. Redrawn every minute, so the week moves on at midnight.
private struct WeekStrip: View {
    let checkIns: [CheckIn]

    var body: some View {
        Card {
            CardHeader("Last 7 days", systemImage: "calendar", tint: Theme.history)
            TimelineView(.everyMinute) { context in
                HStack(spacing: 0) {
                    let days = days(until: context.date)
                    ForEach(days, id: \.self) { day in
                        DayColumn(day: day, isToday: day == days.last, checkIn: checkIn(on: day))
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    private func days(until now: Date) -> [Date] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        return (0..<7).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
    }

    /// Check-ins carry their morning's day, so a late one still lands on its own day. The day's
    /// last one counts.
    private func checkIn(on day: Date) -> CheckIn? {
        let key = Morning.key(for: day)
        return checkIns.first { $0.morningID == key }
    }
}

private struct DayColumn: View {
    let day: Date
    let isToday: Bool
    let checkIn: CheckIn?

    var body: some View {
        VStack(spacing: 6) {
            Text(day.formatted(.dateTime.weekday(.narrow)))
                .font(.caption.weight(isToday ? .bold : .regular))
                .foregroundStyle(isToday ? AnyShapeStyle(Theme.history) : AnyShapeStyle(.secondary))
            ZStack {
                Circle()
                    .fill(fill)
                if let checkIn {
                    Image(systemName: checkIn.symbol)
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 32, height: 32)
            Text(day.formatted(.dateTime.day()))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
        .accessibilityValue(checkIn?.resultText ?? "No check-in")
    }

    private var fill: Color {
        checkIn?.tint ?? Color(.tertiarySystemFill)
    }
}

// MARK: - Recent mornings

/// The latest check-ins, newest first, like rows in an inset grouped list.
private struct RecentList: View {
    let checkIns: [CheckIn]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(checkIns.enumerated()), id: \.element.id) { index, checkIn in
                if index > 0 {
                    Divider()
                        .padding(.leading, 56)
                }
                CheckInRow(checkIn: checkIn)
            }
        }
        .background(Theme.card, in: Theme.cardShape)
    }
}

private struct CheckInRow: View {
    let checkIn: CheckIn

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "\(checkIn.symbol).circle.fill")
                .font(.title2)
                .foregroundStyle(checkIn.tint)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(checkIn.at.formatted(.dateTime.weekday(.wide).day().month()))
                    .font(.body)
                Text(checkIn.wasMissed ? "No check-in · deadline \(checkIn.deadline.timeText)"
                     : "Up at \(checkIn.at.timeText) · deadline \(checkIn.deadline.timeText)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: 8)
            Text(marginText)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(checkIn.tint)
                .monospacedDigit()
        }
        .padding(.horizontal, Theme.cardPadding)
        .padding(.vertical, 11)
        .accessibilityElement(children: .combine)
    }

    /// "12 min early", "5 min late". Late by under a minute is still late.
    private var marginText: String {
        if checkIn.wasMissed { return "Missed" }
        let minutes = checkIn.minutesBeforeDeadline
        if checkIn.wasOnTime { return minutes == 0 ? "Just in time" : "\(minutes) min early" }
        return minutes == 0 ? "Just late" : "\(-minutes) min late"
    }
}
