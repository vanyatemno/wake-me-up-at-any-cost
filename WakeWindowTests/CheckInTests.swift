import Foundation
import Testing
@testable import WakeWindow

struct CheckInTests {
    private typealias F = Fixture

    @Test func itCoversOnlyTheWindowItWasMadeIn() {
        let checkIn = F.checkIn(F.morning(22), at: F.time(22, 7, 10))   // deadline 07:30
        #expect(checkIn.covers(F.morning(22)))
        #expect(checkIn.covers(F.morning(22, plan: F.plan(hour: 7, minute: 15))))
        #expect(!checkIn.covers(F.morning(22, plan: F.plan(hour: 9))))
        #expect(!checkIn.covers(F.morning(23)))
    }

    @Test func aSecondCheckInOnADayIsKeptNextToTheFirst() {
        let first = F.checkIn(F.morning(22), at: F.time(22, 7, 10))
        let second = F.checkIn(F.morning(22, plan: F.plan(hour: 9)), at: F.time(22, 9, 5))
        #expect(first.id != second.id)
        #expect(F.solved(first, second).history == [second, first])
        #expect(F.solved(first, second).onTimeStreak == 1, "one day")
    }

    @Test func theStreakEndsAtALateDay() {
        let late = F.checkIn(F.morning(20), at: F.time(20, 7, 31))
        let monday = F.checkIn(F.morning(21), at: F.time(21, 7, 10))
        let tuesday = F.checkIn(F.morning(22), at: F.time(22, 7, 10))
        #expect(F.solved(late, monday, tuesday).onTimeStreak == 2)
        // On time at 09:00, but late at 07:00: the day doesn't count.
        let lateFirst = F.checkIn(F.morning(22), at: F.time(22, 7, 40))
        let again = F.checkIn(F.morning(22, plan: F.plan(hour: 9)), at: F.time(22, 9, 5))
        #expect(F.solved(monday, lateFirst, again).onTimeStreak == 0)
    }

    /// Older versions saved check-ins under the day alone.
    @Test func checkInsSavedByOlderVersionsStillCount() {
        let checkIn = F.checkIn(F.morning(22), at: F.time(22, 7, 10))
        #expect(["2026-12-22": checkIn].covers(F.morning(22)))
    }
}
