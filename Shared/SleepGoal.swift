import Foundation

// Foundation only, and no app-only types: the lock-screen banner's widget extension
// compiles this file too.

// MARK: - How much the user wants to sleep

/// The ideal amount of sleep before the first alarm, and the least the user can live with.
/// Saved on its own key, never inside `WakePlan`, so old saved plans keep decoding.
nonisolated struct SleepGoal: Codable, Equatable {
    static let desiredRange = 300...720   // 5 h to 12 h
    /// The upper end is only reachable together with the ideal: the minimum never exceeds it.
    static let minimumRange = 180...720   // 3 h up to the ideal
    static let step = 15

    private(set) var desiredMinutes: Int
    private(set) var minimumMinutes: Int

    /// Out-of-range values are snapped and clamped. If the two conflict, the ideal wins.
    init(desiredMinutes: Int = 480, minimumMinutes: Int = 360) {
        let desired = Self.clamp(desiredMinutes, to: Self.desiredRange)
        self.desiredMinutes = desired
        self.minimumMinutes = Self.clamp(minimumMinutes, to: Self.minimumRange.lowerBound...desired)
    }

    /// Lowering the ideal below the minimum pulls the minimum down with it.
    mutating func setDesired(_ minutes: Int) {
        desiredMinutes = Self.clamp(minutes, to: Self.desiredRange)
        minimumMinutes = min(minimumMinutes, desiredMinutes)
    }

    /// Raising the minimum above the ideal pushes the ideal up with it.
    mutating func setMinimum(_ minutes: Int) {
        minimumMinutes = Self.clamp(minutes, to: Self.minimumRange)
        desiredMinutes = max(desiredMinutes, minimumMinutes)
    }

    /// When to fall asleep to get the ideal sleep before `wake`.
    func desiredBedtime(wakingAt wake: Date) -> Date {
        wake.addingTimeInterval(-Double(desiredMinutes) * 60)
    }

    /// After this, the user gets less than their minimum before `wake`.
    func latestBedtime(wakingAt wake: Date) -> Date {
        wake.addingTimeInterval(-Double(minimumMinutes) * 60)
    }

    /// "8 h", "7 h 45 min" or "45 min".
    static func text(minutes: Int) -> String {
        let minutes = max(0, minutes)
        let hours = minutes / 60, rest = minutes % 60
        if hours == 0 { return "\(rest) min" }
        if rest == 0 { return "\(hours) h" }
        return "\(hours) h \(rest) min"
    }

    /// Rounds to the nearest 15 minutes, then keeps the value inside `range`.
    private static func clamp(_ minutes: Int, to range: ClosedRange<Int>) -> Int {
        let snapped = Int((Double(minutes) / Double(step)).rounded()) * step
        return min(max(snapped, range.lowerBound), range.upperBound)
    }

    // Decoded by hand so that a missing field falls back to its default instead of
    // failing (and resetting the goal), and so stored values go through the same clamping.
    private enum CodingKeys: String, CodingKey { case desiredMinutes, minimumMinutes }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(desiredMinutes: try container.decodeIfPresent(Int.self, forKey: .desiredMinutes) ?? 480,
                  minimumMinutes: try container.decodeIfPresent(Int.self, forKey: .minimumMinutes) ?? 360)
    }
}

// MARK: - One night before a morning's first alarm

/// Where the user is in the night, relative to their sleep goal.
nonisolated enum SleepPhase: String, Codable, Hashable {
    /// Still enough time left for the ideal sleep.
    case windDown
    /// Past the ideal bedtime, but going to bed now still beats the minimum.
    case sleepNow
    /// Even falling asleep right now gives less than the minimum.
    case belowMinimum
    /// The first alarm has rung.
    case over
}

/// The night before one morning. Sleep is counted up to the morning's first alarm,
/// not its deadline: the alarm is what wakes the user.
nonisolated struct SleepNight: Codable, Hashable {
    let morningID: String
    /// The morning's first alarm.
    let wake: Date
    /// Falling asleep by now gives the ideal sleep.
    let desiredBedtime: Date
    /// Falling asleep after this gives less than the minimum.
    let latestBedtime: Date

    init(morningID: String, wake: Date, desiredBedtime: Date, latestBedtime: Date) {
        self.morningID = morningID
        self.wake = wake
        self.desiredBedtime = desiredBedtime
        self.latestBedtime = latestBedtime
    }

    /// Sleep is real elapsed time, so on a daylight-saving night the bedtimes move on the clock.
    init(morningID: String, wake: Date, goal: SleepGoal) {
        self.init(morningID: morningID, wake: wake,
                  desiredBedtime: goal.desiredBedtime(wakingAt: wake),
                  latestBedtime: goal.latestBedtime(wakingAt: wake))
    }

    func phase(at date: Date) -> SleepPhase {
        if date < desiredBedtime { return .windDown }
        if date < latestBedtime { return .sleepNow }
        if date < wake { return .belowMinimum }
        return .over
    }

    /// Whether bedtime is more than a day off (Friday evening, with the next alarm on Monday). A
    /// countdown of 50 hours says nothing: the day does.
    func isDaysAway(at date: Date) -> Bool {
        desiredBedtime.timeIntervalSince(date) > 24 * 60 * 60
    }

    /// How long the user would sleep if they fell asleep at `date`.
    func sleepIfAsleep(at date: Date) -> TimeInterval {
        max(0, wake.timeIntervalSince(date))
    }

    /// The next moment the phase changes, or nil once the alarm has rung.
    func nextBoundary(after date: Date) -> Date? {
        [desiredBedtime, latestBedtime, wake].filter { $0 > date }.min()
    }
}
