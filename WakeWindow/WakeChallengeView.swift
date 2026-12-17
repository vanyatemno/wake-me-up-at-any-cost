import SwiftUI

/// Full-screen "prove you're awake" check. Solving it cancels the rest of the morning's alarms.
struct WakeChallengeView: View {
    let morning: Morning

    @Environment(WakeModel.self) private var model
    @State private var problems = (0..<3).map { _ in MathProblem.random() }
    @State private var step = 0
    @State private var answer = ""
    @State private var mistakes = 0
    @State private var result: CheckIn?
    @FocusState private var fieldFocused: Bool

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

            Spacer()

            Text("Prove you're awake")
                .font(.title2.bold())
            Text("Problem \(step + 1) of \(problems.count)")
                .font(.subheadline)
                .opacity(0.85)

            Text("\(problems[step].text) = ?")
                .font(.system(size: 56, weight: .bold, design: .rounded))
                .monospacedDigit()
                .minimumScaleFactor(0.5)
                .lineLimit(1)

            TextField("Answer", text: $answer)
                .keyboardType(.numberPad)
                .font(.system(size: 36, weight: .semibold, design: .rounded))
                .multilineTextAlignment(.center)
                .padding(.vertical, 12)
                .background(Color.white.opacity(0.2), in: RoundedRectangle(cornerRadius: 16))
                .focused($fieldFocused)
                .onChange(of: answer) { _, newValue in check(newValue) }

            if mistakes > 0 {
                Text("Not quite. Try again")
                    .font(.footnote.bold())
            }

            Spacer()

            Button("Not now") { model.postponeChallenge() }
                .font(.footnote)
                .opacity(0.8)
                .padding(.bottom, 8)
        }
        .padding(24)
        .onAppear { fieldFocused = true }
    }

    private func check(_ text: String) {
        let expected = problems[step].answer
        guard let value = Int(text) else { return }
        if value == expected {
            answer = ""
            if step + 1 < problems.count {
                step += 1
            } else {
                fieldFocused = false
                withAnimation { result = model.completeCheckIn(for: morning) }
            }
        } else if text.count >= String(expected).count {
            mistakes += 1
            answer = ""
            problems[step] = MathProblem.random()
        }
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
            Button {
                model.closeChallenge()
            } label: {
                Text("Start my day")
                    .font(.headline)
                    .foregroundStyle(Color.orange)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(.white)
        }
        .multilineTextAlignment(.center)
        .padding(24)
    }
}

// MARK: - Math problems

struct MathProblem {
    let text: String
    let answer: Int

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
}
