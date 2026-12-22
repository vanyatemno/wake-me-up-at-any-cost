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

    @Test func aMissedMorningBreaksTheStreak() {
        let missed = CheckIn.missed(F.morning(21))
        #expect(missed.wasMissed && !missed.wasOnTime)
        let sunday = F.checkIn(F.morning(20), at: F.time(20, 7, 10))
        let tuesday = F.checkIn(F.morning(22), at: F.time(22, 7, 10))
        #expect(F.solved(sunday, missed, tuesday).onTimeStreak == 1)
        #expect(F.solved(sunday, missed, tuesday).history == [tuesday, missed, sunday])
        #expect(F.solved(sunday, missed).onTimeStreak == 0)
    }

    @Test func aMissedMorningIsSavedAsMissed() throws {
        let missed = CheckIn.missed(F.morning(21))
        #expect(try JSONDecoder().decode(CheckIn.self, from: JSONEncoder().encode(missed)) == missed)
        // Saved before missed mornings were recorded.
        let old = #"{"morningID":"2026-12-22","at":0,"deadline":60,"isTest":false}"#
        #expect(try JSONDecoder().decode(CheckIn.self, from: Data(old.utf8)).wasOnTime)
    }

    @Test func aHundredMorningsMakeAStreakOfAHundred() {
        let last = F.morning(22)
        let mornings = (0..<100).map { daysAgo in
            let shift = -Double(daysAgo) * 24 * 60 * 60
            let start = last.start.addingTimeInterval(shift)
            let morning = Morning(id: Morning.key(for: start, calendar: F.calendar), start: start,
                                  deadline: last.deadline.addingTimeInterval(shift), fireDates: [], isTest: false)
            return F.checkIn(morning, at: F.time(22, 7, 10).addingTimeInterval(shift))
        }
        let kept = Dictionary(uniqueKeysWithValues: mornings.map { ($0.id, $0) }).recent(at: F.time(22, 12, 0))
        #expect(kept.onTimeStreak == 100)
        #expect(kept.recent(at: F.time(22, 12, 0).addingTimeInterval(2 * 365 * 24 * 60 * 60)).isEmpty)
    }
}
