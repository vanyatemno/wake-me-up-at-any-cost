import Foundation
import CoreGraphics

// Pure geometry: counts raised fingers from a hand's joints, and decides when a count has been
// held long enough to be an answer. No Vision or camera here, so it can be unit tested.

/// The 21 joints Vision finds on a hand.
nonisolated enum HandJoint: CaseIterable, Hashable {
    case wrist
    case thumbCMC, thumbMP, thumbIP, thumbTip
    case indexMCP, indexPIP, indexDIP, indexTip
    case middleMCP, middlePIP, middleDIP, middleTip
    case ringMCP, ringPIP, ringDIP, ringTip
    case littleMCP, littlePIP, littleDIP, littleTip
}

nonisolated enum Finger: CaseIterable, Hashable {
    case thumb, index, middle, ring, little

    /// One letter per finger, for the debug row: T I M R L.
    var letter: String {
        switch self {
        case .thumb: "T"
        case .index: "I"
        case .middle: "M"
        case .ring: "R"
        case .little: "L"
        }
    }
}

nonisolated struct JointPoint: Equatable {
    var point: CGPoint
    var confidence: Float
}

/// One hand's joints in pixel space: a normalized point times the image's width and height.
/// Pixels keep distances true, which normalized coordinates of a non-square frame don't.
nonisolated struct HandSkeleton: Equatable {
    var joints: [HandJoint: JointPoint]

    init(joints: [HandJoint: JointPoint]) {
        self.joints = joints
    }

    /// From Vision's normalized points (origin bottom left) and the frame's size in pixels.
    init(normalized: [HandJoint: JointPoint], imageSize: CGSize) {
        joints = normalized.mapValues { joint in
            JointPoint(point: CGPoint(x: joint.point.x * imageSize.width,
                                      y: (1 - joint.point.y) * imageSize.height),
                       confidence: joint.confidence)
        }
    }

    /// The joint's position, if Vision is sure enough about it.
    func point(_ joint: HandJoint, minConfidence: Float = FingerCounter.minConfidence) -> CGPoint? {
        guard let found = joints[joint], found.confidence >= minConfidence else { return nil }
        return found.point
    }

    /// Wrist to the base of the middle finger: the hand's size, whatever its distance to the camera.
    var palmSize: CGFloat? {
        guard let wrist = point(.wrist), let middle = point(.middleMCP) else { return nil }
        return wrist.distance(to: middle)
    }
}

/// Which fingers are raised. Only distances and angles are used, so the result doesn't change
/// when the hand turns or moves closer, and the camera's frames never need rotating.
nonisolated enum FingerCounter {
    /// Below this, a joint is Vision's guess: it can show a finger is lowered, never that it's
    /// raised. An unsure wrist or palm makes the whole reading unknown.
    static let minConfidence: Float = 0.3
    /// A long finger is raised when its tip is this much farther from the wrist than its middle
    /// knuckle (PIP). A curled finger's tip folds back towards the palm.
    static let reachRatio: CGFloat = 1.1
    /// …and when it's about straight: the angle base knuckle – middle knuckle – tip, in degrees.
    static let straightAngle: CGFloat = 150
    /// The thumb's angle MP – IP – tip, in degrees.
    static let thumbStraightAngle: CGFloat = 150
    /// A raised thumb's tip is at least this many palm sizes from the base of the index finger.
    /// A thumb folded against the index finger or across the palm is closer.
    static let thumbReach: CGFloat = 0.5

    private static let longFingers: [(Finger, mcp: HandJoint, pip: HandJoint, tip: HandJoint)] = [
        (.index, .indexMCP, .indexPIP, .indexTip),
        (.middle, .middleMCP, .middlePIP, .middleTip),
        (.ring, .ringMCP, .ringPIP, .ringTip),
        (.little, .littleMCP, .littlePIP, .littleTip),
    ]

    /// Nil when the wrist or palm is missing or unsure, when a joint is missing altogether, or
    /// when a finger Vision is unsure about looks raised.
    static func extendedFingers(_ hand: HandSkeleton) -> [Finger: Bool]? {
        guard let wrist = hand.point(.wrist), let palm = hand.palmSize, palm > 0 else { return nil }
        var result: [Finger: Bool] = [:]

        for (finger, mcp, pip, tip) in longFingers {
            let raised = isRaised([mcp, pip, tip], in: hand) { joints in
                let (mcp, pip, tip) = (joints[0], joints[1], joints[2])
                let reaches = wrist.distance(to: tip) > reachRatio * wrist.distance(to: pip)
                let straight = angle(at: pip, from: mcp, to: tip) >= straightAngle
                return reaches && straight
            }
            guard let raised else { return nil }
            result[finger] = raised
        }

        let thumbRaised = isRaised([.thumbMP, .thumbIP, .thumbTip, .indexMCP, .littleMCP], in: hand) { joints in
            let (mp, ip, tip, indexMCP, littleMCP) = (joints[0], joints[1], joints[2], joints[3], joints[4])
            let straight = angle(at: ip, from: mp, to: tip) >= thumbStraightAngle
            let pointsAway = tip.distance(to: littleMCP) > ip.distance(to: littleMCP)
            let clearOfIndex = tip.distance(to: indexMCP) >= thumbReach * palm
            return straight && pointsAway && clearOfIndex
        }
        guard let thumbRaised else { return nil }
        result[.thumb] = thumbRaised

        return result
    }

    /// Applies a finger's rule to its joints. With every joint sure, the rule decides. With some
    /// unsure, Vision's guesses for them are still used, but only to say "lowered": a raised
    /// finger is in plain view, while a folded one's tip hides behind the palm or the other
    /// fingers. Nil when unsure joints look raised, or when a joint is missing altogether.
    private static func isRaised(_ joints: [HandJoint], in hand: HandSkeleton,
                                 rule: ([CGPoint]) -> Bool) -> Bool? {
        let guesses = joints.compactMap { hand.joints[$0]?.point }
        guard guesses.count == joints.count else { return nil }
        let raised = rule(guesses)
        let sure = joints.allSatisfy { hand.point($0) != nil }
        if sure { return raised }
        return raised ? nil : false
    }

    /// How many fingers are raised (0…5), or nil when the hand isn't clear enough.
    static func count(_ hand: HandSkeleton) -> Int? {
        extendedFingers(hand)?.values.filter { $0 }.count
    }

    /// The angle at `vertex` between the lines to `a` and `b`, in degrees (0…180).
    static func angle(at vertex: CGPoint, from a: CGPoint, to b: CGPoint) -> CGFloat {
        let v1 = CGVector(dx: a.x - vertex.x, dy: a.y - vertex.y)
        let v2 = CGVector(dx: b.x - vertex.x, dy: b.y - vertex.y)
        let lengths = hypot(v1.dx, v1.dy) * hypot(v2.dx, v2.dy)
        guard lengths > 0 else { return 0 }
        let cosine = max(-1, min(1, (v1.dx * v2.dx + v1.dy * v2.dy) / lengths))
        return acos(cosine) * 180 / .pi
    }
}

/// What the camera saw in one frame.
nonisolated struct HandReading: Equatable {
    /// Raised fingers, or nil when no hand (or no clear hand) is in view.
    var count: Int?
    /// Each finger's state, for the debug row. Nil with `count`.
    var fingers: [Finger: Bool]?
    /// Seconds on a monotonic clock (`ProcessInfo.systemUptime`).
    var time: TimeInterval
}

/// Turns a stream of finger counts into answers: a count from 1 to 5 becomes an answer once it's
/// been held for `holdDuration`. Frames that disagree for less than `glitchTolerance` are ignored,
/// so one bad frame doesn't restart the hold. After an answer, the same count is ignored until
/// a different reading has lasted `releaseDuration`, so it can't be judged twice by accident.
nonisolated struct HoldTimer {
    static let holdDuration: TimeInterval = 1.0
    static let glitchTolerance: TimeInterval = 0.25
    /// How long a different reading (another count, a fist, no hand) must last, once it has
    /// taken over, before the last answer can be given again. Longer than a tracking dropout,
    /// so losing the hand for a moment doesn't count as lowering it.
    static let releaseDuration: TimeInterval = 0.5
    static let answers = 1...5

    /// The reading being held (nil = no hand, 0 = fist). Nil before the first reading too.
    private(set) var candidate: Int?
    /// The last answer. It can't be given again until a different reading has lasted `releaseDuration`.
    private(set) var blocked: Int?
    private var hasCandidate = false
    private var since: TimeInterval = 0
    private var lastAgreeing: TimeInterval = 0
    /// When the previous reading came in, whatever it was.
    private var lastFed: TimeInterval?

    /// Feeds one reading. Returns the answer when one is complete, else nil.
    mutating func feed(_ count: Int?, at time: TimeInterval) -> Int? {
        let gap = lastFed.map { time - $0 } ?? 0
        lastFed = time
        if gap > Self.glitchTolerance {
            // No frames for a while (the app was in the background, the camera paused): what
            // was held before doesn't count, so the hold starts over.
            clearProgress()
        }
        if !hasCandidate {
            start(count, at: time)
        } else if count == candidate {
            lastAgreeing = time
        } else if time - lastAgreeing > Self.glitchTolerance {
            start(count, at: time)
        } else {
            return nil   // a glitch, or the start of a change: wait and see
        }
        if candidate != blocked, time - since >= Self.releaseDuration {
            blocked = nil   // the hand really changed
        }
        guard let held = candidate, Self.answers.contains(held), held != blocked,
              time - since >= Self.holdDuration
        else { return nil }
        blocked = held
        return held
    }

    /// The current count is a possible answer that's being held (drives the ring and "Hold it…").
    var isHolding: Bool {
        guard hasCandidate, let held = candidate else { return false }
        return Self.answers.contains(held) && held != blocked
    }

    /// How far the current hold is, 0…1.
    func progress(at time: TimeInterval) -> Double {
        guard isHolding else { return 0 }
        return min(1, max(0, (time - since) / Self.holdDuration))
    }

    /// Forgets the hold in progress but keeps the last answer blocked. Used while the camera
    /// pauses after a wrong answer.
    mutating func clearProgress() {
        hasCandidate = false
        candidate = nil
    }

    private mutating func start(_ count: Int?, at time: TimeInterval) {
        candidate = count
        hasCandidate = true
        since = time
        lastAgreeing = time
    }
}

extension CGPoint {
    nonisolated func distance(to other: CGPoint) -> CGFloat {
        hypot(x - other.x, y - other.y)
    }
}
