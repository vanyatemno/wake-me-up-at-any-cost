import CoreGraphics
import Foundation
import Testing
@testable import WakeWindow

struct FingerCounterTests {
    @Test(arguments: 0..<32)
    func countsEveryCombinationOfRaisedFingers(mask: Int) throws {
        let raised = Self.fingers(from: mask)
        let hand = SyntheticHand.make(raised: raised)
        let fingers = try #require(FingerCounter.extendedFingers(hand))
        for finger in Finger.allCases {
            #expect(fingers[finger] == raised.contains(finger), "\(finger) in \(raised)")
        }
        #expect(FingerCounter.count(hand) == raised.count)
    }

    @Test(arguments: [0.0, 33.0, 90.0, 180.0, 251.0])
    func countDoesNotDependOnRotationOrSize(degrees: Double) {
        for mask in 0..<32 {
            let raised = Self.fingers(from: mask)
            let hand = SyntheticHand.make(raised: raised)
                .transformed(rotation: degrees, scale: 2.7, offset: CGPoint(x: 400, y: 250))
            #expect(FingerCounter.count(hand) == raised.count, "\(raised) at \(degrees)°")
        }
    }

    @Test func aMissingJointMakesTheCountUnknown() {
        var hand = SyntheticHand.make(raised: Set(Finger.allCases))
        hand.joints[.ringTip] = nil
        #expect(FingerCounter.count(hand) == nil)
    }

    @Test func anUnsureRaisedFingerMakesTheCountUnknown() {
        var hand = SyntheticHand.make(raised: Set(Finger.allCases))
        hand.joints[.thumbTip]?.confidence = 0.1
        #expect(FingerCounter.count(hand) == nil)

        hand = SyntheticHand.make(raised: Set(Finger.allCases))
        hand.joints[.ringTip]?.confidence = 0.2
        #expect(FingerCounter.count(hand) == nil)
    }

    @Test func anUnsureFoldedFingerCountsAsLowered() {
        // One finger up, the back of the hand to the camera: the folded tips hide behind the palm.
        var hand = SyntheticHand.make(raised: [.index])
        for joint: HandJoint in [.middleTip, .ringTip, .littleTip, .ringPIP, .thumbTip] {
            hand.joints[joint]?.confidence = 0.15
        }
        #expect(FingerCounter.count(hand) == 1)
    }

    @Test func anUnsureWristMakesTheCountUnknown() {
        var hand = SyntheticHand.make(raised: [.index, .middle])
        hand.joints[.wrist]?.confidence = 0.1
        #expect(FingerCounter.count(hand) == nil)
    }

    @Test func jointsTheRuleDoesNotUseCanBeMissing() {
        var hand = SyntheticHand.make(raised: [.index, .middle])
        hand.joints[.indexDIP] = nil
        hand.joints[.thumbCMC] = nil
        #expect(FingerCounter.count(hand) == 2)
    }

    @Test func normalizedPointsBecomePixels() {
        let hand = HandSkeleton(normalized: [.wrist: JointPoint(point: CGPoint(x: 0.5, y: 0.25), confidence: 1)],
                                imageSize: CGSize(width: 1280, height: 720))
        #expect(hand.joints[.wrist]?.point == CGPoint(x: 640, y: 540))
    }

    @Test func angleIsMeasuredInDegrees() {
        let vertex = CGPoint.zero
        #expect(abs(FingerCounter.angle(at: vertex, from: CGPoint(x: 1, y: 0), to: CGPoint(x: -1, y: 0)) - 180) < 0.001)
        #expect(abs(FingerCounter.angle(at: vertex, from: CGPoint(x: 1, y: 0), to: CGPoint(x: 0, y: 3)) - 90) < 0.001)
        #expect(FingerCounter.angle(at: vertex, from: vertex, to: CGPoint(x: 1, y: 1)) == 0)
    }

    private static func fingers(from mask: Int) -> Set<Finger> {
        Set(Finger.allCases.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element))
    }
}

/// A flat hand seen from the front, wrist at the origin and fingers pointing up (+y), about
/// 100 units from the wrist to the knuckles. Raised fingers are straight; lowered ones curl back
/// over the palm, as in a fist.
enum SyntheticHand {
    static func make(raised: Set<Finger>) -> HandSkeleton {
        var joints: [HandJoint: JointPoint] = [.wrist: point(0, 0)]

        let longFingers: [(Finger, CGFloat, [HandJoint])] = [
            (.index, -30, [.indexMCP, .indexPIP, .indexDIP, .indexTip]),
            (.middle, -10, [.middleMCP, .middlePIP, .middleDIP, .middleTip]),
            (.ring, 10, [.ringMCP, .ringPIP, .ringDIP, .ringTip]),
            (.little, 30, [.littleMCP, .littlePIP, .littleDIP, .littleTip]),
        ]
        for (finger, x, names) in longFingers {
            let positions: [(CGFloat, CGFloat)] = raised.contains(finger)
                ? [(x, 100), (x, 145), (x, 175), (x, 200)]          // straight up
                : [(x, 100), (x, 130), (x + 2, 118), (x + 3, 102)]  // folded back over the knuckle
            for (name, position) in zip(names, positions) {
                joints[name] = point(position.0, position.1)
            }
        }

        joints[.thumbCMC] = point(-25, 25)
        if raised.contains(.thumb) {
            // Out to the side, away from the palm.
            joints[.thumbMP] = point(-50, 50)
            joints[.thumbIP] = point(-68, 72)
            joints[.thumbTip] = point(-95, 90)
        } else {
            // Across the palm, towards the little finger.
            joints[.thumbMP] = point(-40, 45)
            joints[.thumbIP] = point(-20, 62)
            joints[.thumbTip] = point(5, 70)
        }
        return HandSkeleton(joints: joints)
    }

    private static func point(_ x: CGFloat, _ y: CGFloat) -> JointPoint {
        JointPoint(point: CGPoint(x: x, y: y), confidence: 0.9)
    }
}

extension HandSkeleton {
    /// The same hand turned, resized and moved.
    func transformed(rotation degrees: Double, scale: CGFloat, offset: CGPoint) -> HandSkeleton {
        let radians = degrees * .pi / 180
        let (sine, cosine) = (CGFloat(sin(radians)), CGFloat(cos(radians)))
        return HandSkeleton(joints: joints.mapValues { joint in
            let p = joint.point
            let turned = CGPoint(x: (p.x * cosine - p.y * sine) * scale + offset.x,
                                 y: (p.x * sine + p.y * cosine) * scale + offset.y)
            return JointPoint(point: turned, confidence: joint.confidence)
        })
    }
}
