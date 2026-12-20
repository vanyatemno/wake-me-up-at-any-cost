import Foundation
import Testing
@testable import WakeWindow

struct HoldTimerTests {
    /// The camera's frame interval.
    private static let frame = 1.0 / 15

    @Test func aCountHeldForASecondIsAnAnswer() {
        var timer = HoldTimer()
        let answers = Self.hold(3, from: 0, to: 0.95, on: &timer)
        #expect(answers.isEmpty)
        #expect(timer.feed(3, at: 1.0) == 3)
    }

    @Test func oneBadFrameDoesNotRestartTheHold() {
        var timer = HoldTimer()
        _ = Self.hold(3, from: 0, to: 0.5, on: &timer)
        #expect(timer.feed(nil, at: 0.55) == nil)   // a glitch
        #expect(timer.feed(4, at: 0.6) == nil)      // another one
        #expect(Self.hold(3, from: 0.65, to: 1.05, on: &timer) == [3])
    }

    @Test func aChangedCountStartsItsOwnHold() {
        var timer = HoldTimer()
        _ = Self.hold(3, from: 0, to: 0.6, on: &timer)
        // The change is taken once it lasts longer than the glitch tolerance (from about 0.6 s + 0.25 s).
        let answers = Self.hold(4, from: 0.65, to: 1.8, on: &timer)
        #expect(answers.isEmpty)
        #expect(Self.hold(4, from: 1.85, to: 2.1, on: &timer) == [4])
    }

    @Test func theSameCountIsNotJudgedTwiceUntilTheHandChanges() {
        var timer = HoldTimer()
        #expect(Self.hold(3, from: 0, to: 3, on: &timer) == [3])
        #expect(timer.blocked == 3)
        #expect(!timer.isHolding)
        // Hand down for a moment, then 3 again: a new answer.
        _ = Self.hold(nil, from: 3.05, to: 4.0, on: &timer)
        #expect(timer.blocked == nil)
        #expect(Self.hold(3, from: 4.05, to: 5.5, on: &timer) == [3])
    }

    @Test func aBriefDropoutDoesNotUnblockTheLastAnswer() {
        var timer = HoldTimer()
        #expect(Self.hold(4, from: 0, to: 1.2, on: &timer) == [4])
        // Vision loses the hand for about 0.27 s, a little over the glitch tolerance.
        _ = Self.hold(nil, from: 1.25, to: 1.52, on: &timer)
        // The same 4, still held up while reading the next problem: not an answer again.
        #expect(Self.hold(4, from: 1.55, to: 4.0, on: &timer).isEmpty)
        #expect(timer.blocked == 4)
    }

    @Test func aDropoutRightAfterTheCooldownDoesNotUnblock() {
        var timer = HoldTimer()
        #expect(Self.hold(2, from: 0, to: 1.2, on: &timer) == [2])
        timer.clearProgress()   // the cooldown after a wrong answer
        #expect(timer.feed(nil, at: 4.0) == nil)   // one bad frame as the camera comes back
        #expect(Self.hold(2, from: 4.0 + Self.frame, to: 7, on: &timer).isEmpty)
        #expect(timer.blocked == 2)
    }

    @Test func aFistOrNoHandIsNeverAnAnswer() {
        var timer = HoldTimer()
        #expect(Self.hold(0, from: 0, to: 3, on: &timer).isEmpty)
        #expect(Self.hold(nil, from: 3.05, to: 6, on: &timer).isEmpty)
        #expect(Self.hold(6, from: 6.05, to: 9, on: &timer).isEmpty)
    }

    @Test func clearingProgressKeepsTheLastAnswerBlocked() {
        var timer = HoldTimer()
        #expect(Self.hold(2, from: 0, to: 1.2, on: &timer) == [2])
        timer.clearProgress()   // the cooldown after a wrong answer
        #expect(timer.blocked == 2)
        #expect(Self.hold(2, from: 4, to: 6, on: &timer).isEmpty)
        #expect(Self.hold(5, from: 6.05, to: 7.5, on: &timer) == [5])
    }

    @Test func aGapInTheFramesRestartsTheHold() {
        var timer = HoldTimer()
        _ = Self.hold(3, from: 0, to: 0.6, on: &timer)
        // No frames for a minute (the app was in the background), then the same count.
        #expect(timer.feed(3, at: 60) == nil)
        #expect(timer.progress(at: 60) == 0)
        #expect(Self.hold(3, from: 60 + Self.frame, to: 60.9, on: &timer).isEmpty)
        #expect(Self.hold(3, from: 60.95, to: 61.1, on: &timer) == [3])
    }

    @Test func progressFillsOverTheHold() {
        var timer = HoldTimer()
        #expect(timer.progress(at: 0) == 0)
        _ = Self.hold(4, from: 0, to: 0.5, on: &timer)
        #expect(abs(timer.progress(at: 0.5) - 0.5) < 0.01)
        #expect(timer.isHolding)
        _ = Self.hold(4, from: 0.55, to: 1.1, on: &timer)
        #expect(timer.progress(at: 1.1) == 0)   // answered: blocked until the hand changes
    }

    /// Feeds `count` at 15 frames a second from `start` to `end` (inclusive). Returns the answers.
    private static func hold(_ count: Int?, from start: TimeInterval, to end: TimeInterval,
                             on timer: inout HoldTimer) -> [Int] {
        var answers: [Int] = []
        var time = start
        while time <= end + 1e-9 {
            if let answer = timer.feed(count, at: time) { answers.append(answer) }
            time += frame
        }
        return answers
    }
}
