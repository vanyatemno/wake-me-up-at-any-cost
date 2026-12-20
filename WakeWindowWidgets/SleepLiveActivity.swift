import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// The lock-screen sleep banner and its Dynamic Island. A flat, dark look, no glass.
struct SleepLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SleepActivityAttributes.self) { context in
            SleepBannerView(look: BannerLook(context: context, now: .now))
                .activityBackgroundTint(BannerLook.background)
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let look = BannerLook(context: context, now: .now)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(look.shortTitle, systemImage: look.symbol)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(look.tint)
                        .lineLimit(1)
                        .padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Countdown(target: look.target)
                        .font(.title3.weight(.semibold))
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 110, alignment: .trailing)
                        .padding(.trailing, 6)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        CaptionRow(look: look)
                        if look.showsMoveButtons {
                            MoveButtons(look: look)
                        }
                    }
                    .padding(.horizontal, 6)
                }
            } compactLeading: {
                Image(systemName: look.symbol)
                    .foregroundStyle(look.tint)
            } compactTrailing: {
                // Once the alarm has rung there's no countdown: the short alarm time fits the pill.
                Countdown(target: look.target, finished: look.alarmTime)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(look.tint)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 58)
            } minimal: {
                Image(systemName: look.symbol)
                    .foregroundStyle(look.tint)
            }
            .keylineTint(look.tint)
        }
    }
}

// MARK: - What to show

/// Everything the banner shows, worked out from the night when it's drawn. The activity
/// redraws at each phase boundary (its stale date), so the phase never has to be sent.
struct BannerLook {
    let state: SleepActivityAttributes.ContentState
    let phase: SleepPhase
    let morningID: String
    let startsAt: Date

    static let background = Color(red: 0.10, green: 0.09, blue: 0.24)

    init(context: ActivityViewContext<SleepActivityAttributes>, now: Date) {
        self.init(state: context.state, morningID: context.attributes.morningID,
                  startsAt: context.attributes.startsAt, now: now)
    }

    init(state: SleepActivityAttributes.ContentState, morningID: String, startsAt: Date, now: Date) {
        self.state = state
        self.phase = state.night.phase(at: now)
        self.morningID = morningID
        self.startsAt = startsAt
    }

    var symbol: String {
        switch phase {
        case .windDown: "moon.stars.fill"
        case .sleepNow: "bed.double.fill"
        case .belowMinimum: "exclamationmark.triangle.fill"
        case .over: "sun.max.fill"
        }
    }

    var tint: Color {
        switch phase {
        case .windDown: Color(red: 0.68, green: 0.65, blue: 1.0)
        case .sleepNow: Color(red: 0.52, green: 0.74, blue: 1.0)
        case .belowMinimum: .orange
        case .over: .yellow
        }
    }

    var title: String {
        switch phase {
        case .windDown: "Bedtime for your \(desiredText)"
        case .sleepNow: "Wake-up in"
        case .belowMinimum: "Under your \(minimumText) minimum"
        case .over: "Good morning"
        }
    }

    /// For the narrow Dynamic Island.
    var shortTitle: String {
        switch phase {
        case .windDown: "Bedtime"
        case .sleepNow: "Wake-up"
        case .belowMinimum: "Under \(minimumText)"
        case .over: "Morning"
        }
    }

    /// What the big countdown runs to. Nil once the alarm has rung.
    var target: Date? {
        switch phase {
        case .windDown: state.night.desiredBedtime
        case .sleepNow, .belowMinimum: state.night.wake
        case .over: nil
        }
    }

    /// The span the progress bar empties over.
    var progressRange: ClosedRange<Date>? {
        let start: Date, end: Date
        switch phase {
        case .windDown: (start, end) = (startsAt, state.night.desiredBedtime)
        case .sleepNow, .belowMinimum: (start, end) = (state.night.desiredBedtime, state.night.wake)
        case .over: return nil
        }
        return min(start, end)...end
    }

    /// The line under the countdown. When the alarm was moved, the badge names the new time,
    /// so the caption leaves it out.
    var caption: String {
        let alarm = time(state.night.wake)
        let moved = state.movedMinutes > 0
        switch phase {
        case .windDown:
            let bed = "Bed by \(time(state.night.desiredBedtime))"
            return moved ? bed : "\(bed) · Alarm \(alarm)"
        case .sleepNow:
            return "Under \(minimumText) after \(time(state.night.latestBedtime))"
        case .belowMinimum:
            let upBy = "Up by \(time(state.deadline))"
            return moved ? upBy : "Alarm \(alarm) · \(upBy)"
        case .over:
            return "Alarm \(alarm)"
        }
    }

    /// "Moved to 07:30 (+30 min)", or nil when not moved.
    var movedText: String? {
        guard state.movedMinutes > 0 else { return nil }
        return "Moved to \(time(state.night.wake)) (+\(SleepGoal.text(minutes: state.movedMinutes)))"
    }

    var showsMoveButtons: Bool { phase == .belowMinimum }

    /// The first alarm, "07:00".
    var alarmTime: String { time(state.night.wake) }

    var minimumText: String { SleepGoal.text(minutes: state.minimumMinutes) }
    private var desiredText: String { SleepGoal.text(minutes: state.desiredMinutes) }

    private func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}

// MARK: - Pieces

/// The lock-screen layout. Kept under the 160-point Live Activity height.
struct SleepBannerView: View {
    let look: BannerLook

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: look.symbol)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(look.tint)
                    .frame(width: 42, height: 42)
                    .background(Circle().fill(look.tint.opacity(0.18)))
                VStack(alignment: .leading, spacing: 0) {
                    Text(look.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(look.tint)
                        .lineLimit(1)
                    Countdown(target: look.target)
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !look.showsMoveButtons, let range = look.progressRange {
                ProgressView(timerInterval: range, countsDown: true) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
                .tint(look.tint)
            }
            CaptionRow(look: look)
            if look.showsMoveButtons {
                MoveButtons(look: look)
            }
        }
        .padding(14)
    }
}

/// The caption, plus the "Moved to…" badge when this morning was moved.
struct CaptionRow: View {
    let look: BannerLook

    var body: some View {
        HStack(spacing: 8) {
            Text(look.caption)
                .foregroundStyle(.white.opacity(0.75))
                .lineLimit(1)
            Spacer(minLength: 0)
            if let moved = look.movedText {
                Text(moved)
                    .fontWeight(.semibold)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(.white.opacity(0.16)))
            }
        }
        .font(.caption)
        .minimumScaleFactor(0.8)
    }
}

/// A countdown that ticks on its own, without any update from the app.
struct Countdown: View {
    let target: Date?
    /// Shown once there's nothing left to count down to.
    var finished = "Alarm time"

    var body: some View {
        if let target {
            let now = Date.now
            Text(timerInterval: min(now, target)...target, countsDown: true)
                .monospacedDigit()
        } else {
            Text(finished)
        }
    }
}

/// "Sleep 6 h" and "+30 min". They run `MoveAlarmIntent` in the app's process without opening it.
struct MoveButtons: View {
    let look: BannerLook

    var body: some View {
        HStack(spacing: 8) {
            Button(intent: MoveAlarmIntent(move: .minimumSleep, morningID: look.morningID)) {
                label("Sleep \(look.minimumText)", isPrimary: true)
            }
            Button(intent: MoveAlarmIntent(move: .plus30, morningID: look.morningID)) {
                label("+30 min", isPrimary: false)
            }
        }
        .buttonStyle(.plain)
    }

    private func label(_ text: String, isPrimary: Bool) -> some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(isPrimary ? Color.black : Color.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isPrimary ? Color.orange : Color.white.opacity(0.16)))
    }
}

// MARK: - Previews

#if DEBUG
private extension SleepActivityAttributes {
    static let preview = SleepActivityAttributes(morningID: "2026-12-19", startsAt: .now, isPreview: false)
}

private extension SleepActivityAttributes.ContentState {
    /// A night with an 8 h ideal and a 6 h minimum whose first alarm is `hours` from now.
    static func preview(wakeIn hours: Double, movedMinutes: Int = 0) -> Self {
        let wake = Date.now.addingTimeInterval(hours * 3600)
        return Self(night: SleepNight(morningID: "2026-12-19", wake: wake, goal: SleepGoal()),
                    desiredMinutes: 480, minimumMinutes: 360,
                    deadline: wake.addingTimeInterval(30 * 60), movedMinutes: movedMinutes)
    }
}

#Preview("Wind down", as: .content, using: SleepActivityAttributes.preview) {
    SleepLiveActivity()
} contentStates: {
    SleepActivityAttributes.ContentState.preview(wakeIn: 8.75)
}

#Preview("Sleep now", as: .content, using: SleepActivityAttributes.preview) {
    SleepLiveActivity()
} contentStates: {
    SleepActivityAttributes.ContentState.preview(wakeIn: 7.25)
}

#Preview("Below minimum", as: .content, using: SleepActivityAttributes.preview) {
    SleepLiveActivity()
} contentStates: {
    SleepActivityAttributes.ContentState.preview(wakeIn: 5.5)
    SleepActivityAttributes.ContentState.preview(wakeIn: 5.75, movedMinutes: 30)
}
#endif
