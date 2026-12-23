import SwiftUI
import AlarmKit

/// The third tab: how much the user wants to sleep, the bedtimes that follow, and the
/// lock-screen banner that counts down to them.
struct SleepView: View {
    var body: some View {
        TabPage(title: "Sleep") {
            SleepGoalCard()
            CardFooter("Sleep is counted up to your first alarm, the start of your wake-up window, not your deadline.")
            BedtimesCard()
            BannerCard()
            BannerPhases()
        }
    }
}

// MARK: - Goal

/// The ideal and the minimum. They go through the goal's setters, which keep the minimum at or
/// below the ideal: raising one past the other drags the other along.
private struct SleepGoalCard: View {
    @Environment(WakeModel.self) private var model

    var body: some View {
        Card(spacing: 8) {
            CardHeader("Sleep goal", systemImage: "bed.double.fill", tint: Theme.sleep)
            GoalRow(title: "Ideal sleep", range: SleepGoal.desiredRange,
                    value: Binding(get: { model.sleepGoal.desiredMinutes },
                                   set: { model.sleepGoal.setDesired($0) }))
            Divider()
            GoalRow(title: "At least", range: SleepGoal.minimumRange,
                    value: Binding(get: { model.sleepGoal.minimumMinutes },
                                   set: { model.sleepGoal.setMinimum($0) }))
        }
    }
}

/// "Ideal sleep / 8 h" with a stepper on the right.
private struct GoalRow: View {
    let title: String
    let range: ClosedRange<Int>
    @Binding var value: Int

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(SleepGoal.text(minutes: value))
                    .font(Theme.number(size: 28))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.snappy, value: value)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .accessibilityHidden(true)
            Spacer(minLength: 8)
            StepperControl(title: title, value: $value, range: range, step: SleepGoal.step) {
                SleepGoal.text(minutes: $0)
            }
        }
    }
}

// MARK: - Bedtimes

/// When to go to bed for the ideal and for the minimum, counted back from the next first alarm
/// (after any one-day move), or from the plan's start time when no alarm is coming up. Redrawn
/// every minute, so the next night takes over once the alarm rings.
private struct BedtimesCard: View {
    @Environment(WakeModel.self) private var model

    var body: some View {
        TimelineView(.everyMinute) { context in
            card(night: model.authorization == .authorized ? model.tonight(at: context.date) : nil)
        }
    }

    private func card(night: SleepNight?) -> some View {
        let wake = night?.wake ?? model.plan.startToday

        return Card {
            CardHeader("Bedtimes", systemImage: "moon.stars.fill", tint: Theme.sleep) {
                Text("Alarm \(wake.timeText)")
            }
            HStack(spacing: 12) {
                StatValue(title: "Go to bed by", value: model.sleepGoal.desiredBedtime(wakingAt: wake).timeText,
                          tint: Theme.sleep)
                StatValue(title: "Latest bedtime", value: model.sleepGoal.latestBedtime(wakingAt: wake).timeText)
            }
            Text(caption(night: night, wake: wake))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func caption(night: SleepNight?, wake: Date) -> String {
        let minimum = SleepGoal.text(minutes: model.sleepGoal.minimumMinutes)
        let when = night.map { "For \($0.wake.possessiveDayText) first alarm. " } ?? "For a \(wake.timeText) first alarm. "
        return when + "Go to bed after the latest bedtime and you'll get less than \(minimum)."
    }
}

// MARK: - Lock-screen banner

/// The banner's switch, when it appears, a 3-minute preview, and anything stopping it.
private struct BannerCard: View {
    @Environment(WakeModel.self) private var model

    var body: some View {
        @Bindable var model = model

        Card {
            CardHeader("Lock-screen banner", systemImage: "lock.iphone", tint: Theme.sleep) {
                Toggle("Lock-screen banner", isOn: $model.banner.isEnabled)
                    .toggleStyle(ClassicToggleStyle())
                    .labelsHidden()
            }
            Text("Counts down to bedtime on the Lock Screen and in the Dynamic Island, then to your first alarm.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if model.banner.isEnabled {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Show it before bedtime")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    ClassicSegmentedControl(title: "Show it before bedtime", options: BannerSettings.leadChoices,
                                            selection: $model.banner.leadMinutes) { SleepGoal.text(minutes: $0) }
                }
            }

            if model.sleepBanner.isPreviewRunning {
                Button(role: .destructive) {
                    Task { await model.endBannerPreview() }
                } label: {
                    Label("Stop the preview", systemImage: "stop.fill")
                }
                .buttonStyle(TintedButtonStyle())
            } else {
                Button {
                    Task { await model.startBannerPreview() }
                } label: {
                    Label("Preview lock-screen banner", systemImage: "play.fill")
                }
                .buttonStyle(TintedButtonStyle(color: Theme.sleep))
            }

            ForEach(model.bannerNotices, id: \.self) { notice in
                NoticeRow(text: notice)
            }
        }
    }
}

/// The footer: the banner's three phases, each with the look it has on the Lock Screen.
private struct BannerPhases: View {
    @Environment(WakeModel.self) private var model

    var body: some View {
        let goal = model.sleepGoal
        let minimum = SleepGoal.text(minutes: goal.minimumMinutes)

        VStack(alignment: .leading, spacing: 10) {
            PhaseRow(systemImage: "moon.stars.fill", tint: Theme.sleep, title: "Wind down",
                     text: "From \(SleepGoal.text(minutes: model.banner.leadMinutes)) before your ideal bedtime, it counts down to bedtime.")
            PhaseRow(systemImage: "bed.double.fill", tint: Theme.sleep, title: "Sleep now",
                     text: "Then it counts down to your first alarm.")
            PhaseRow(systemImage: "exclamationmark.triangle.fill", tint: Theme.alarm, title: "Below minimum",
                     text: "Once even falling asleep right away gives less than \(minimum), it turns orange and offers Sleep \(minimum) and +30 min, which move the alarm just for that morning.")
            Text("The preview runs through all three in 3 minutes. Lock the phone to watch. Your real alarms don't change.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Theme.cardPadding)
        .padding(.top, -6)
    }
}

private struct PhaseRow: View {
    let systemImage: String
    let tint: Color
    let title: String
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text("\(Text(title).fontWeight(.semibold).foregroundStyle(.primary)). \(text)")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.footnote)
        .accessibilityElement(children: .combine)
    }
}
