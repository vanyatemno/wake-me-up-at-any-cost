import Foundation
import Testing
@testable import WakeWindow

struct MathProblemTests {
    @Test func fingerProblemsHaveSmallAnswersThatMatchTheirText() throws {
        var seenAnswers = Set<Int>()
        for _ in 0..<2_000 {
            let problem = MathProblem.random(answerIn: 1...5)
            #expect((1...5).contains(problem.answer), "\(problem.text) = \(problem.answer)")
            let evaluated = try #require(Self.evaluate(problem.text), "can't evaluate \(problem.text)")
            #expect(evaluated == problem.answer, "\(problem.text) is \(evaluated), not \(problem.answer)")
            seenAnswers.insert(problem.answer)
        }
        #expect(seenAnswers == Set(1...5))
    }

    @Test func fingerProblemsUseEveryKind() {
        let operators = (0..<2_000).map { _ in Self.operators(in: MathProblem.random(answerIn: 1...5).text) }
        #expect(operators.contains(["−"]))
        #expect(operators.contains(["÷"]))
        #expect(operators.contains(["×", "−"]))
        #expect(operators.contains(["+", "−"]))
    }

    @Test func keypadProblemsStillHavePositiveAnswers() throws {
        for _ in 0..<500 {
            let problem = MathProblem.random()
            #expect(problem.answer > 0)
            #expect(try #require(Self.evaluate(problem.text)) == problem.answer)
        }
    }

    @Test func fallingBackToTheKeypadReplacesTheUnsolvedProblems() throws {
        let fingers = (0..<3).map { _ in MathProblem.random(answerIn: 1...5) }
        var replacedAnswers: [Int] = []
        for _ in 0..<200 {
            let switched = MathProblem.replacingUnsolved(fingers, from: 1)
            #expect(switched.count == 3)
            #expect(switched[0].text == fingers[0].text)   // solved: stays
            for problem in switched.dropFirst() {
                #expect(try #require(Self.evaluate(problem.text)) == problem.answer)
                replacedAnswers.append(problem.answer)
            }
        }
        // Keypad problems: almost never an answer a random tap of 1 to 5 could hit.
        #expect(replacedAnswers.filter { $0 > 5 }.count > replacedAnswers.count * 9 / 10)
    }

    // MARK: - A tiny evaluator: × and ÷ before + and −, left to right

    /// Nil if the text isn't "number (operator number)…", if a number isn't positive, or if a
    /// division isn't exact.
    private static func evaluate(_ text: String) -> Int? {
        let tokens = text.split(separator: " ").map(String.init)
        guard tokens.count % 2 == 1 else { return nil }
        var numbers: [Int] = []
        var operators: [String] = []
        for (index, token) in tokens.enumerated() {
            if index.isMultiple(of: 2) {
                guard let number = Int(token), number > 0 else { return nil }
                numbers.append(number)
            } else {
                guard ["+", "−", "×", "÷"].contains(token) else { return nil }
                operators.append(token)
            }
        }
        // First pass: × and ÷.
        var terms = [numbers[0]]
        var additive: [String] = []
        for (op, number) in zip(operators, numbers.dropFirst()) {
            switch op {
            case "×":
                terms[terms.count - 1] *= number
            case "÷":
                guard terms[terms.count - 1] % number == 0 else { return nil }
                terms[terms.count - 1] /= number
            default:
                additive.append(op)
                terms.append(number)
            }
        }
        // Second pass: + and −.
        var result = terms[0]
        for (op, term) in zip(additive, terms.dropFirst()) {
            result = op == "+" ? result + term : result - term
        }
        return result
    }

    private static func operators(in text: String) -> [String] {
        text.split(separator: " ").enumerated().filter { !$0.offset.isMultiple(of: 2) }.map { String($0.element) }
    }

    // MARK: - Typed answers

    @Test func digitsOfAnyLanguageAreRead() {
        #expect(MathProblem.number(from: "96") == 96)
        #expect(MathProblem.number(from: "٩٦") == 96)   // Arabic
        #expect(MathProblem.number(from: "۹۶") == 96)   // Persian
        #expect(MathProblem.number(from: "९६") == 96)   // Hindi
        #expect(MathProblem.number(from: "0118") == 118)
    }

    @Test func onlyDigitsAreANumber() {
        for text in ["", "-", "9a", "9 6", "1.5", "½", "十", "1234567890"] {
            #expect(MathProblem.number(from: text) == nil, "\(text)")
        }
    }
}
