import SwiftUI

/// A bar from the first alarm to the deadline, with a dot for every alarm. The deadline's dot
/// is bigger and red: that's the one that matters.
struct WindowTimeline: View {
    let offsets: [Int]
    let windowMinutes: Int
    let start: Date

    private let dotSize: CGFloat = 10
    private let deadlineSize: CGFloat = 16

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geometry in
                let usable = max(geometry.size.width - deadlineSize, 1)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(LinearGradient(colors: [Theme.alarm.opacity(0.25), Theme.warning.opacity(0.35)],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(height: 6)
                        .padding(.horizontal, deadlineSize / 2)
                    ForEach(offsets, id: \.self) { minute in
                        let isDeadline = minute == windowMinutes
                        let size = isDeadline ? deadlineSize : dotSize
                        Circle()
                            .fill(isDeadline ? Theme.warning : Theme.alarm)
                            .overlay(Circle().stroke(Theme.card, lineWidth: 2))
                            .frame(width: size, height: size)
                            .offset(x: CGFloat(minute) / CGFloat(max(windowMinutes, 1)) * usable
                                       + (deadlineSize - size) / 2)
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: deadlineSize + 2)

            HStack {
                Text(start.timeText)
                Spacer()
                Text(offsets.isEmpty ? "No alarms" : (offsets.count == 1 ? "1 alarm" : "\(offsets.count) alarms"))
                Spacer()
                Text(deadline.timeText)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(offsets.count) alarms from \(start.timeText) to \(deadline.timeText)")
    }

    private var deadline: Date {
        start.addingTimeInterval(Double(windowMinutes) * 60)
    }
}
