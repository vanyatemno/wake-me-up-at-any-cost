import Foundation
import Testing
@testable import WakeWindow

/// One-day moves through the model. AlarmKit isn't allowed in the test host, so no alarm is set.
@MainActor
struct MoveTests {
    /// A model with one morning, starting this many minutes from now, on a whole minute.
    static func model(startingInMinutes minutes: Double) throws -> (model: WakeModel, morning: Morning) {
        let start = Date(timeIntervalSince1970: (Date.now.timeIntervalSince1970 / 60).rounded(.down) * 60 + minutes * 60)
        let morning = Morning(id: Morning.key(for: start), start: start, deadline: start.addingTimeInterval(30 * 60),
                              fireDates: (0...6).map { start.addingTimeInterval(Double($0) * 5 * 60) }, isTest: false)
        let storage = try StorageTests.temporary()
        storage.save(Fixture.plan(), key: "plan")
        storage.save(BannerSettings(isEnabled: false), key: "banner")   // or it asks to allow notifications
        storage.save([morning.id: morning], key: "mornings")
        return (WakeModel(storage: storage), morning)
    }

    @Test func movingShiftsTheWholeWindow() {
        let morning = Fixture.morning(22)
        #expect(morning.moved(byMinutes: 45) == Fixture.morning(22, shifts: ["2026-12-22": 45]))
        #expect(morning.moved(byMinutes: 45).moved(byMinutes: -45) == morning)
    }

    /// "Sleep 6 h" tapped twice, five hours before the alarm: the second tap finds the six hours
    /// already there.
    @Test func aSecondTapDoesNotMoveTheMorningAgain() async throws {
        let (model, morning) = try Self.model(startingInMinutes: 5 * 60)
        let taps = (0..<2).map { _ in
            Task {
                guard let morning = model.upcomingMorning() else { return }
                await model.applyMove(.minimumSleep, to: morning)
            }
        }
        for tap in taps { await tap.value }

        let moved = try #require(model.upcomingMorning())
        #expect((60...65).contains(moved.start.timeIntervalSince(morning.start) / 60))
        #expect(model.shifts[morning.id] == Int(moved.start.timeIntervalSince(morning.start) / 60))
    }

    @Test func undoPutsTheMorningBack() async throws {
        let (model, morning) = try Self.model(startingInMinutes: 5 * 60)
        await model.applyMove(.later(minutes: 30), to: morning)
        #expect(model.upcomingMorning()?.start == morning.start.addingTimeInterval(30 * 60))
        await model.resetMove(for: morning.id)
        #expect(model.upcomingMorning()?.start == morning.start)
        #expect(model.shifts.isEmpty)
    }

    @Test func theTimeOfAMoveIsForgottenWithTheMove() async throws {
        let (model, morning) = try Self.model(startingInMinutes: 5 * 60)
        await model.applyMove(.later(minutes: 30), to: morning)
        #expect(model.movedAt.keys.sorted() == [morning.id])
        let times = model.movedAt
        model.plan.wakeHour = 5
        #expect(model.shifts.isEmpty && model.movedAt.isEmpty)
        // Unless the wheel is turned back.
        model.plan.wakeHour = Fixture.plan().wakeHour
        #expect(model.shifts[morning.id] == 30 && model.movedAt == times)
    }

    /// Turning the wheel away and back brings a move back once. After that it's like any other.
    @Test func anUndoneMoveStaysUndone() async throws {
        let (model, morning) = try Self.model(startingInMinutes: 5 * 60)
        await model.applyMove(.later(minutes: 30), to: morning)
        model.plan.wakeHour = 5
        model.plan.wakeHour = Fixture.plan().wakeHour
        #expect(model.shifts[morning.id] == 30)
        await model.resetMove(for: morning.id)
        model.plan.intervalMinutes = 10
        #expect(model.shifts.isEmpty && model.movedAt.isEmpty)
    }

    /// The same when the move is undone while the wheel is at another time.
    @Test func aNewMoveReplacesTheOneTheWheelDropped() async throws {
        let (model, morning) = try Self.model(startingInMinutes: 5 * 60)
        await model.applyMove(.later(minutes: 30), to: morning)
        model.plan.wakeHour = 5
        let unmoved = try #require(model.upcomingMorning())
        await model.applyMove(.later(minutes: 15), to: unmoved)
        await model.applyMove(.to(unmoved.start), to: try #require(model.upcomingMorning()))
        #expect(model.shifts.isEmpty)
        model.plan.wakeHour = Fixture.plan().wakeHour
        #expect(model.shifts.isEmpty)
    }

    // MARK: While the times can't be set

    /// 90 minutes, every 5: that's 19 alarms, so the old times keep ringing.
    private static func modelWithInvalidTimes() throws -> (model: WakeModel, morning: Morning) {
        let (model, morning) = try model(startingInMinutes: 5 * 60)
        model.plan.windowMinutes = 90
        #expect(!model.plan.hasValidTimes && model.ringingPlan.windowMinutes == 30)
        return (model, morning)
    }

    /// "An hour later" was counted from 7:00, which still rang. It isn't an hour after 8:00.
    @Test func aMoveGoesWhenTheTimeThatRingsChanges() async throws {
        let (model, morning) = try Self.modelWithInvalidTimes()
        model.plan.wakeHour = 8
        await model.applyMove(.later(minutes: 60), to: morning)
        #expect(model.shifts[morning.id] == 60)
        model.plan.intervalMinutes = 10   // 10 alarms: now 8:00 rings
        #expect(model.ringingPlan.wakeHour == 8)
        #expect(model.shifts.isEmpty)
    }

    @Test func aMoveStaysWhileTheOldTimeStillRings() async throws {
        let (model, morning) = try Self.modelWithInvalidTimes()
        await model.applyMove(.later(minutes: 60), to: morning)
        model.plan.wakeHour = 8
        #expect(model.ringingPlan.wakeHour == 7)
        #expect(model.shifts[morning.id] == 60)
    }
}
