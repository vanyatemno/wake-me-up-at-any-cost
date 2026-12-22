import SwiftUI

/// Full-screen "prove you're awake" check. Solving it cancels the rest of the morning's alarms.
/// Answers are typed, or (the fingers method) held up to the front camera.
struct WakeChallengeView: View {
    let morning: Morning
    let settings: WakeCheckSettings

    /// The fingers method's answers: one hand, 1 to 5 fingers.
    static let fingerAnswers = 1...5
    /// After a wrong fingers answer, the camera ignores the hand this long, so guessing is slow.
    static let fingerCooldown: TimeInterval = 3

    @Environment(WakeModel.self) private var model
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    /// How answers are given right now: the setting, until the fingers method falls back to the keypad.
    @State private var input: WakeCheckMethod
    @State private var problems: [MathProblem]
    @State private var step = 0
    @State private var answer = ""
    @State private var mistakes = 0
    @State private var cooldownUntil: Date?
    @State private var result: CheckIn?
    @FocusState private var fieldFocused: Bool

    init(morning: Morning, settings: WakeCheckSettings) {
        self.morning = morning
        self.settings = settings
        _input = State(initialValue: settings.method)
        _problems = State(initialValue: (0..<3).map { _ in Self.newProblem(for: settings.method) })
    }

    private static func newProblem(for method: WakeCheckMethod) -> MathProblem {
        switch method {
        case .keypad: MathProblem.random()
        case .fingers: MathProblem.random(answerIn: fingerAnswers)
        }
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 1.0, green: 0.62, blue: 0.25),
                                    Color(red: 0.92, green: 0.30, blue: 0.45)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            if let result {
                doneView(result)
            } else {
                challengeView
            }
        }
        .foregroundStyle(.white)
        .sensoryFeedback(.error, trigger: mistakes)
        .sensoryFeedback(.success, trigger: step)
    }

    // MARK: - Challenge

    private var challengeView: some View {
        VStack(spacing: 20) {
            VStack(spacing: 6) {
                Text(morning.isTest ? "Test run" : "Good morning")
                    .font(.headline)
                    .opacity(0.85)
                if morning.deadline > .now {
                    Text("Deadline in \(Text(morning.deadline, style: .relative))")
                        .font(.subheadline)
                } else {
                    Text("Your deadline has passed. Get up now")
                        .font(.subheadline.bold())
                }
            }
            .padding(.top, 24)

            Spacer(minLength: 0)

            // One layout for both orientations, so turning the phone keeps the answer view (and
            // the camera and hold inside it) instead of building a new one.
            contentLayout {
                VStack(spacing: 12) {
                    problemView
                    if isSideBySide { mistakeText }
                }
                .frame(maxWidth: isSideBySide ? .infinity : nil)
                answerView
                    .frame(maxWidth: isSideBySide ? .infinity : nil)
                if !isSideBySide { mistakeText }
            }

            Spacer(minLength: 0)

            Button("Not now") { model.postponeChallenge() }
                .font(.footnote.weight(.semibold))
                .frame(minWidth: Theme.minTapSize, minHeight: Theme.minTapSize)
                .contentShape(Rectangle())
                .buttonStyle(PressableButtonStyle())
                .opacity(0.85)
        }
        .padding(24)
    }

    /// Landscape with the camera: the problem beside the camera, so both fit.
    private var isSideBySide: Bool {
        input == .fingers && verticalSizeClass == .compact
    }

    private var contentLayout: AnyLayout {
        isSideBySide ? AnyLayout(HStackLayout(spacing: 24)) : AnyLayout(VStackLayout(spacing: 20))
    }

    private var problemView: some View {
        VStack(spacing: input == .fingers ? 12 : 20) {
            Text("Prove you're awake")
                .font(.title2.bold())
            Text(input == .fingers
                 ? "Problem \(step + 1) of \(problems.count) · Show the answer with your fingers"
                 : "Problem \(step + 1) of \(problems.count)")
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .opacity(0.85)

            Text("\(problems[step].text) = ?")
                .font(.system(size: 56, weight: .bold, design: .rounded))
                .monospacedDigit()
                .minimumScaleFactor(0.5)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private var mistakeText: some View {
        if mistakes > 0 {
            Text("Not quite. Try again")
                .font(.footnote.bold())
        }
    }

    @ViewBuilder
    private var answerView: some View {
        switch input {
        case .keypad:
            TextField("Answer", text: $answer)
                .keyboardType(.numberPad)
                .font(.system(size: 36, weight: .semibold, design: .rounded))
                .multilineTextAlignment(.center)
                .padding(.vertical, 12)
                .background(Color.white.opacity(0.2), in: RoundedRectangle(cornerRadius: 16))
                .focused($fieldFocused)
                .onChange(of: answer) { _, newValue in check(newValue) }
                // Also when the fingers method falls back to the keypad.
                .onAppear { fieldFocused = true }
        case .fingers:
            HandAnswerView(cooldownUntil: cooldownUntil, mistakes: mistakes,
                           allowsFallback: settings.allowsKeypadFallback,
                           onAnswer: answerWithFingers,
                           onUseKeypad: switchToKeypad)
        }
    }

    /// The fingers method falls back to typing. The problems left become keypad problems:
    /// answers of 1 to 5 could be guessed by tapping digits, since the keypad has no pause.
    private func switchToKeypad() {
        input = .keypad
        problems = MathProblem.replacingUnsolved(problems, from: step)
        answer = ""
        cooldownUntil = nil
    }

    /// The keypad: a wrong answer counts only once it has as many digits as the right one.
    private func check(_ text: String) {
        let expected = problems[step].answer
        guard let value = MathProblem.number(from: text) else { return }
        if value == expected {
            advance()
        } else if text.count >= String(expected).count {
            registerMistake()
        }
    }

    /// The fingers: a count held for a second.
    private func answerWithFingers(_ count: Int) {
        guard result == nil else { return }
        if count == problems[step].answer {
            advance()
        } else {
            registerMistake()
            cooldownUntil = .now.addingTimeInterval(Self.fingerCooldown)
        }
    }

    private func advance() {
        answer = ""
        if step + 1 < problems.count {
            step += 1
        } else {
            fieldFocused = false
            withAnimation { result = model.completeCheckIn(for: morning) }
        }
    }

    /// A wrong answer: the problem is replaced, so guessing through answers doesn't work.
    private func registerMistake() {
        mistakes += 1
        answer = ""
        problems[step] = Self.newProblem(for: input)
    }

    // MARK: - Done

    private func doneView(_ checkIn: CheckIn) -> some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: checkIn.wasOnTime ? "sun.max.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 72))
            Text(checkIn.wasOnTime ? "You're up!" : "You're up, a bit late")
                .font(.largeTitle.bold())
            Text(checkIn.wasOnTime
                 ? "\(checkIn.minutesBeforeDeadline) min before your deadline."
                 : "\(-checkIn.minutesBeforeDeadline) min after your deadline.")
                .font(.title3)
            Text("The rest of this morning's alarms are cancelled.")
                .font(.subheadline)
                .opacity(0.85)
            if !checkIn.isTest {
                Text("On-time streak: \(model.onTimeStreak)")
                    .font(.headline)
                    .padding(.top, 8)
            }
            Spacer()
            Button("Start my day") {
                model.closeChallenge()
            }
            .buttonStyle(FilledButtonStyle(fill: .white, foreground: Theme.alarm))
        }
        .multilineTextAlignment(.center)
        .padding(24)
    }
}

// MARK: - Math problems

nonisolated struct MathProblem {
    let text: String
    let answer: Int

    /// The number in a typed answer. The number pad types the digits of the phone's language
    /// ("٩٦" is 96), which `Int` doesn't read. Nil when it's not all digits.
    static func number(from text: String) -> Int? {
        let digits = text.map(\.wholeNumberValue)
        guard !digits.isEmpty, digits.count <= 9, digits.allSatisfy({ (0...9).contains($0 ?? -1) }) else { return nil }
        return digits.reduce(0) { $0 * 10 + ($1 ?? 0) }
    }

    /// The keypad's problems: answers up to 118.
    static func random() -> MathProblem {
        switch Int.random(in: 0..<3) {
        case 0:
            let a = Int.random(in: 12...59), b = Int.random(in: 12...59)
            return MathProblem(text: "\(a) + \(b)", answer: a + b)
        case 1:
            let a = Int.random(in: 40...99), b = Int.random(in: 11...39)
            return MathProblem(text: "\(a) − \(b)", answer: a - b)
        default:
            let a = Int.random(in: 3...9), b = Int.random(in: 6...12)
            return MathProblem(text: "\(a) × \(b)", answer: a * b)
        }
    }

    /// The same kinds of sums with a small answer, picked first and built around: "47 − 43",
    /// "36 ÷ 9", "7 × 8 − 53", "23 + 19 − 38". Every number shown is positive for answers 1…9.
    static func random(answerIn range: ClosedRange<Int>) -> MathProblem {
        assert(range.lowerBound >= 1 && range.upperBound <= 9, "built for small answers")
        let result = Int.random(in: range)
        switch Int.random(in: 0..<4) {
        case 0:
            let b = Int.random(in: 12...59)
            return MathProblem(text: "\(b + result) − \(b)", answer: result)
        case 1:
            let b = Int.random(in: 3...12)
            return MathProblem(text: "\(b * result) ÷ \(b)", answer: result)
        case 2:
            let a = Int.random(in: 3...9), b = Int.random(in: 6...12)
            return MathProblem(text: "\(a) × \(b) − \(a * b - result)", answer: result)
        default:
            let a = Int.random(in: 12...39), b = Int.random(in: 12...39)
            return MathProblem(text: "\(a) + \(b) − \(a + b - result)", answer: result)
        }
    }

    /// After a switch to the keypad: the problems before `step` are solved and stay, the rest
    /// become keypad problems.
    static func replacingUnsolved(_ problems: [MathProblem], from step: Int) -> [MathProblem] {
        problems.indices.map { $0 < step ? problems[$0] : random() }
    }
}
