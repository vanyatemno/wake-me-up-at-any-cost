import Foundation
import Testing
@testable import WakeWindow

struct BannerNightTests {
    private typealias F = Fixture

    /// The nights before those mornings, with a goal of 8 h and at least 6 h.
    private func nights(_ mornings: Morning..., shifts: [String: Int] = [:], movedAt: [String: Date] = [:],
                        checkIns: [String: CheckIn] = [:], at now: Date) -> [BannerNight] {
        BannerNight.upcoming(Dictionary(uniqueKeysWithValues: mornings.map { ($0.id, $0) }), checkIns: checkIns,
                             shifts: shifts, movedAt: movedAt, goal: SleepGoal(), now: now)
    }

    /// The app may not run again before Thursday, so Thursday's warning is set now as well.
    @Test func everyPlannedNightGetsItsWarning() {
        let nights = nights(F.morning(24), F.morning(23), F.testRun(at: F.time(22, 20, 0)), at: F.time(22, 20, 0))
        #expect(nights.map(\.state.night.morningID) == ["2026-12-23", "2026-12-24"])
        #expect(nights.map(\.state.night.latestBedtime) == [F.time(23, 1, 0), F.time(24, 1, 0)])
        #expect(nights.allSatisfy { $0.needsWarning(now: F.time(22, 20, 0)) })
        #expect(nights.map { $0.needsWarning(now: F.time(23, 1, 0)) } == [false, true])
    }

    @Test func aNightEndsWithItsFirstAlarm() {
        #expect(nights(F.morning(23), F.morning(24), at: F.time(23, 7, 0)).map(\.state.night.morningID) == ["2026-12-24"])
        let solved = F.solved(F.checkIn(F.morning(23), at: F.time(23, 6, 40)))
        #expect(nights(F.morning(23), F.morning(24), checkIns: solved, at: F.time(23, 6, 45)).map(\.state.night.morningID)
                == ["2026-12-24"])
    }

    @Test func aMoveIsNotFollowedByAWarningWithinMinutes() {
        // "Sleep 6 h" at 01:20 moves the first alarm to 07:20, and the latest bedtime to 01:20.
        let shifts = ["2026-12-23": 25]
        let night = nights(F.morning(23, shifts: shifts), shifts: shifts, movedAt: ["2026-12-23": F.time(23, 1, 20)],
                           at: F.time(23, 1, 20))[0]
        #expect(night.state.movedMinutes == 25)
        #expect(!night.needsWarning(now: F.time(23, 1, 20)))
    }

    /// Moved in the evening. Opening the app at 01:20 used to cancel the 01:30 warning.
    @Test func aMoveMadeHoursAgoDoesNotSilenceTheWarning() {
        let shifts = ["2026-12-23": 30]
        let night = nights(F.morning(23, shifts: shifts), shifts: shifts, movedAt: ["2026-12-23": F.time(22, 20, 0)],
                           at: F.time(23, 1, 20))[0]
        #expect(night.state.night.latestBedtime == F.time(23, 1, 30))
        #expect(night.needsWarning(now: F.time(23, 1, 20)))
    }
}
