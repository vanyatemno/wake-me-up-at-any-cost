import ActivityKit
import Foundation

// Compiled into the app and the widget extension. The Live Activity draws only from these
// values, so the two never need a shared container.

/// The lock-screen sleep banner for one night.
nonisolated struct SleepActivityAttributes: ActivityAttributes {
    /// What changes during the night. The phase isn't stored: the banner works it out from
    /// `night` whenever it's drawn, so a redraw at a phase boundary needs no new data.
    nonisolated struct ContentState: Codable, Hashable {
        var night: SleepNight
        var desiredMinutes: Int
        var minimumMinutes: Int
        /// The morning's "must be up by", after any move.
        var deadline: Date
        /// How far this morning has been moved, just for this morning. 0 = as planned.
        var movedMinutes: Int
    }

    /// Which morning the banner counts down to. Stale buttons are recognised by it.
    let morningID: String
    /// When the banner was asked to appear. A pending banner with another start is replaced.
    let startsAt: Date
    /// The demo from the Sleep screen. Its buttons move only the demo, never a real alarm.
    let isPreview: Bool
}

nonisolated extension SleepActivityAttributes.ContentState {
    /// The same night with the whole window `minutes` later: first alarm, both bedtimes and the deadline.
    func moved(byMinutes minutes: Int) -> Self {
        let offset = Double(minutes) * 60
        var copy = self
        copy.night = SleepNight(morningID: night.morningID,
                                wake: night.wake.addingTimeInterval(offset),
                                desiredBedtime: night.desiredBedtime.addingTimeInterval(offset),
                                latestBedtime: night.latestBedtime.addingTimeInterval(offset))
        copy.deadline = deadline.addingTimeInterval(offset)
        copy.movedMinutes += minutes
        return copy
    }

    /// The first alarm before any move.
    var plannedWake: Date {
        night.wake.addingTimeInterval(-Double(movedMinutes) * 60)
    }

    /// How prominently iOS should show the banner. Below the minimum it matters most.
    func relevance(at date: Date) -> Double {
        switch night.phase(at: date) {
        case .windDown: 50
        case .sleepNow: 75
        case .belowMinimum: 100
        case .over: 0
        }
    }
}
