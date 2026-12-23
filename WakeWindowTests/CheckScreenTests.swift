import AlarmKit
import Foundation
import Testing
@testable import WakeWindow

/// Which check the model has on screen. The tests run on the real clock, with saved mornings
/// around the current time. AlarmKit isn't allowed in the test host, so no alarm is ever set.
@MainActor
struct CheckScreenTests {
    /// 30 minutes from its first alarm to its deadline, ringing every 5, set the day before.
    private static func morning(_ id: String, startedMinutesAgo minutes: Double, isTest: Bool = false) -> Morning {
        let start = Date.now.addingTimeInterval(-minutes * 60)
        return Morning(id: id, start: start, deadline: start.addingTimeInterval(30 * 60),
                       fireDates: (0...6).map { start.addingTimeInterval(Double($0) * 5 * 60) },
                       isTest: isTest, armedAt: start.addingTimeInterval(-24 * 60 * 60))
    }

    private static func model(_ mornings: Morning...) throws -> WakeModel {
        try model(stored: Dictionary(uniqueKeysWithValues: mornings.map { ($0.id, $0) }))
    }

    private static func model(stored mornings: [String: Morning]) throws -> WakeModel {
        let storage = try StorageTests.temporary()
        storage.save(Fixture.plan(), key: "plan")
        storage.save(BannerSettings(isEnabled: false), key: "banner")   // or it asks to allow notifications
        storage.save(mornings, key: "mornings")
        return WakeModel(storage: storage)
    }

    @Test func imUpBringsBackAPostponedCheck() throws {
        let model = try Self.model(Self.morning("today", startedMinutesAgo: 7))
        model.imUpTapped()
        #expect(model.activeChallenge?.id == "today")
        model.postponeChallenge()
        #expect(model.activeChallenge == nil)
        model.imUpTapped()
        #expect(model.activeChallenge?.id == "today")
    }

    @Test func imUpShowsNothingWithoutADueMorning() throws {
        let model = try Self.model(Self.morning("tomorrow", startedMinutesAgo: -600))
        model.imUpTapped()
        #expect(model.activeChallenge == nil)
    }

    /// After the last alarm nothing else would bring the check back.
    @Test func notNowEndsWhenTheAppLeavesTheScreen() async throws {
        let model = try Self.model(Self.morning("today", startedMinutesAgo: 40))
        model.imUpTapped()
        model.postponeChallenge()
        await model.syncAlarms()
        #expect(model.activeChallenge == nil)

        model.appEnteredBackground()
        await model.appBecameActive()
        #expect(model.activeChallenge?.id == "today")
    }

    @Test func everyCheckShownIsANewOne() throws {
        let model = try Self.model(Self.morning("today", startedMinutesAgo: 7))
        model.imUpTapped()
        let first = model.challengeSession
        model.imUpTapped()
        #expect(model.challengeSession == first)   // still the same check: its progress stays
        model.postponeChallenge()
        model.imUpTapped()
        #expect(model.challengeSession == first + 1)
    }

    /// Left open with two problems solved. Its hour is over when a second window that day rings.
    @Test func aSecondWindowStartsFromItsFirstProblem() throws {
        let second = Self.morning("today", startedMinutesAgo: 1)
        let model = try Self.model(second)
        model.activeChallenge = Self.morning("today", startedMinutesAgo: 106)
        let session = model.challengeSession
        model.imUpTapped()
        #expect(model.activeChallenge?.deadline == second.deadline)
        #expect(model.challengeSession == session + 1)
    }

    @Test func aCheckWhoseTimeIsOverCloses() async throws {
        let model = try Self.model(Self.morning("yesterday", startedMinutesAgo: 24 * 60))
        model.activeChallenge = Self.morning("yesterday", startedMinutesAgo: 24 * 60)
        await model.syncAlarms()
        #expect(model.activeChallenge == nil)
    }

    /// The first window was ignored, a second one was picked for half an hour after it, and that
    /// one's check is solved on time. The user is up, but late for the first.
    @Test func solvingALaterWindowIsLateForTheFirst() throws {
        let first = Self.morning("today", startedMinutesAgo: 62), second = Self.morning("today", startedMinutesAgo: 2)
        let model = try Self.model(stored: ["today": second, "today|first": first])
        model.imUpTapped()
        #expect(model.activeChallenge == second)

        let checkIn = model.completeCheckIn(for: second)
        #expect(checkIn.deadline == second.deadline && checkIn.wasOnTime)
        // One after the other, the day's last one first: that's the one the week shows.
        #expect(model.history.map(\.deadline) == [second.deadline, first.deadline])
        #expect(model.history.map(\.wasOnTime) == [true, false])
        #expect(model.onTimeStreak == 0)
        #expect(model.underwayMorning() == nil, "the first doesn't ask again")
    }

    /// Its alarms were moved ten minutes later while the check was open.
    @Test func aCheckInCountsForTheMorningsCurrentTimes() throws {
        let moved = Self.morning("today", startedMinutesAgo: -5)
        let model = try Self.model(moved)
        model.imUpTapped()
        let checkIn = model.completeCheckIn(for: Self.morning("today", startedMinutesAgo: 5))
        #expect(checkIn.deadline == moved.deadline)
    }

    /// It rang, the alarms were turned off in Settings, and the app is opened after its hour of late
    /// check-in. The simulators the tests run on usually don't allow alarms.
    @Test(.enabled(if: AlarmManager.shared.authorizationState == .denied))
    func turningAlarmsOffDoesNotHideAMissedMorning() async throws {
        let model = try Self.model(Self.morning("today", startedMinutesAgo: 100))
        await model.syncAlarms()
        #expect(model.history.map(\.wasMissed) == [true])
        #expect(model.mornings["today"]?.armedAt == nil)
    }
}
