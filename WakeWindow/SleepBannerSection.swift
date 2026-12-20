import SwiftUI

// Interim Form pieces for the lock-screen banner and the one-day move. The redesign restyles
// them; the model calls they make are the ones to keep.

/// Banner on/off, when it appears, a 3-minute demo, and anything that keeps it from working.
struct SleepBannerSection: View {
    @Environment(WakeModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Section {
            Toggle("Lock screen banner", isOn: $model.banner.isEnabled)
            if model.banner.isEnabled {
                Picker("Show it", selection: $model.banner.leadMinutes) {
                    ForEach(BannerSettings.leadChoices, id: \.self) { minutes in
                        Text("\(SleepGoal.text(minutes: minutes)) before bedtime").tag(minutes)
                    }
                }
            }
            if model.sleepBanner.isPreviewRunning {
                Button("Stop the preview", role: .destructive) {
                    Task { await model.endBannerPreview() }
                }
            } else {
                Button("Preview lock-screen banner") {
                    Task { await model.startBannerPreview() }
                }
            }
            ForEach(model.bannerNotices, id: \.self) { notice in
                Label(notice, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        } header: {
            Text("Lock screen banner")
        } footer: {
            Text("From \(SleepGoal.text(minutes: model.banner.leadMinutes)) before your ideal bedtime, the lock screen counts down to bedtime, then to your first alarm. Once even falling asleep right away gives less than your minimum, it offers to move the next alarm, just for that morning. The preview runs through all of it in 3 minutes: lock the phone to watch.")
        }
    }
}

/// "Tomorrow only": the upcoming morning's real times and whether it was moved. Stands out once
/// the user can no longer get their minimum sleep. Tapping opens `MoveMorningSheet`.
struct TomorrowOnlyRow: View {
    @Environment(WakeModel.self) private var model
    @State private var showsSheet = false
    /// Ticks every 30 seconds so the row lights up when the night crosses the latest bedtime.
    /// (A `TimelineView` would hide `listRowBackground` from the list.)
    @State private var now = Date.now

    var body: some View {
        let isBelowMinimum = model.upcomingMove != nil && model.tonight?.phase(at: now) == .belowMinimum
        Button {
            showsSheet = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isBelowMinimum ? "exclamationmark.triangle.fill" : "arrow.forward.circle")
                    .font(.title3)
                    .foregroundStyle(isBelowMinimum ? Color.orange : Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .foregroundStyle(.primary)
                    Text(subtitle(isBelowMinimum: isBelowMinimum))
                        .font(.footnote)
                        .foregroundStyle(isBelowMinimum ? Color.orange : Color.secondary)
                        .monospacedDigit()
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .disabled(model.upcomingMove == nil)
        .listRowBackground(isBelowMinimum ? Color.orange.opacity(0.15) : nil)
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                now = .now
            }
        }
        .sheet(isPresented: $showsSheet) {
            MoveMorningSheet()
                .environment(model)
        }
    }

    /// "Tomorrow only", "Monday only"…
    private var title: String {
        guard let start = model.upcomingMove?.morning.start else { return "Move the next alarm" }
        let calendar = Calendar.current
        if calendar.isDateInToday(start) { return "This morning only" }
        if calendar.isDateInTomorrow(start) { return "Tomorrow only" }
        return start.formatted(.dateTime.weekday(.wide)) + " only"
    }

    private func subtitle(isBelowMinimum: Bool) -> String {
        guard let move = model.upcomingMove else { return "No upcoming alarm" }
        let times = "\(timeText(move.morning.start)) → \(timeText(move.morning.deadline))"
        if move.isMoved {
            return "\(times) · moved \(SleepGoal.text(minutes: move.shiftMinutes)) later"
        }
        if isBelowMinimum {
            return "\(times) · under your \(SleepGoal.text(minutes: model.sleepGoal.minimumMinutes)) now. Move it?"
        }
        return "\(times) · as planned"
    }

    private func timeText(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}
