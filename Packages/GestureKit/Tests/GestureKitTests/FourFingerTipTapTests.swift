import XCTest
@testable import GestureKit

final class FourFingerTipTapTests: XCTestCase {
    private let rest = [
        TouchContact(id: 1, x: 0.40, y: 0.50),
        TouchContact(id: 2, x: 0.50, y: 0.55),
        TouchContact(id: 3, x: 0.60, y: 0.50)
    ]
    private let leftTap = TouchContact(id: 4, x: 0.25, y: 0.40)
    private let rightTap = TouchContact(id: 4, x: 0.75, y: 0.40)

    /// Rests three fingers from 0 to `tapAt`, taps the fourth for `tapLength`, and returns the
    /// result of each frame that could fire.
    private func tipTap(_ tap: TouchContact, tapAt: Double = 0.3, tapLength: Double = 0.1,
                        using recognizer: FourFingerTipTapRecognizer = .init()) -> TipTapSide? {
        var fired: TipTapSide?
        for t in stride(from: 0.0, to: tapAt, by: 0.05) { fired = fired ?? recognizer.process(contacts: rest, timestamp: t) }
        fired = fired ?? recognizer.process(contacts: rest + [tap], timestamp: tapAt)
        fired = fired ?? recognizer.process(contacts: rest + [tap], timestamp: tapAt + tapLength / 2)
        fired = fired ?? recognizer.process(contacts: rest, timestamp: tapAt + tapLength)
        return fired
    }

    func testTapLeftOrRightOfRestingFingersPicksThatSide() {
        XCTAssertEqual(tipTap(leftTap), .left)
        XCTAssertEqual(tipTap(rightTap), .right)
    }

    func testFiresOnLiftNotOnLanding() {
        let recognizer = FourFingerTipTapRecognizer()
        XCTAssertNil(recognizer.process(contacts: rest, timestamp: 0))
        XCTAssertNil(recognizer.process(contacts: rest, timestamp: 0.2))
        XCTAssertNil(recognizer.process(contacts: rest + [leftTap], timestamp: 0.3))
        XCTAssertEqual(recognizer.process(contacts: rest, timestamp: 0.4), .left)
        // Nothing more fires as the resting fingers lift.
        XCTAssertNil(recognizer.process(contacts: Array(rest.prefix(2)), timestamp: 0.5))
        XCTAssertNil(recognizer.process(contacts: [], timestamp: 0.6))
    }

    func testRestingFingersCanTipTapAgain() {
        let recognizer = FourFingerTipTapRecognizer()
        XCTAssertEqual(tipTap(leftTap, using: recognizer), .left)
        // Still resting: wait out the rest again, then tap the other side.
        var fired: TipTapSide?
        for t in stride(from: 0.45, to: 0.65, by: 0.05) { fired = fired ?? recognizer.process(contacts: rest, timestamp: t) }
        XCTAssertNil(fired)
        XCTAssertNil(recognizer.process(contacts: rest + [rightTap], timestamp: 0.65))
        XCTAssertEqual(recognizer.process(contacts: rest, timestamp: 0.75), .right)
    }

    func testFourFingersLandingTogetherIsNotATipTap() {
        let recognizer = FourFingerTipTapRecognizer()
        XCTAssertNil(recognizer.process(contacts: rest + [leftTap], timestamp: 0))
        XCTAssertNil(recognizer.process(contacts: rest, timestamp: 0.1))
        XCTAssertNil(recognizer.process(contacts: [], timestamp: 0.2))
    }

    func testTapTooSoonAfterRestingIsIgnored() {
        XCTAssertNil(tipTap(leftTap, tapAt: 0.1))
    }

    func testLongPressIsNotATap() {
        XCTAssertNil(tipTap(rightTap, tapLength: 0.4))
    }

    func testTapBetweenRestingFingersIsIgnored() {
        XCTAssertNil(tipTap(TouchContact(id: 4, x: 0.45, y: 0.30)))
    }

    func testMovingTapOrRestingFingersCancels() {
        let recognizer = FourFingerTipTapRecognizer()
        _ = recognizer.process(contacts: rest, timestamp: 0)
        _ = recognizer.process(contacts: rest, timestamp: 0.2)
        _ = recognizer.process(contacts: rest + [leftTap], timestamp: 0.3)
        // The tapping finger slides: that's a drag, not a tap.
        _ = recognizer.process(contacts: rest + [TouchContact(id: 4, x: 0.15, y: 0.40)], timestamp: 0.35)
        XCTAssertNil(recognizer.process(contacts: rest, timestamp: 0.4))

        let swiping = FourFingerTipTapRecognizer()
        _ = swiping.process(contacts: rest, timestamp: 0)
        _ = swiping.process(contacts: rest, timestamp: 0.2)
        _ = swiping.process(contacts: rest + [rightTap], timestamp: 0.3)
        let moved = rest.map { TouchContact(id: $0.id, x: $0.x + 0.05, y: $0.y) }
        _ = swiping.process(contacts: moved + [rightTap], timestamp: 0.35)
        XCTAssertNil(swiping.process(contacts: moved, timestamp: 0.4))
    }

    func testRestingFingersThatMoveMustSettleAgain() {
        let recognizer = FourFingerTipTapRecognizer()
        _ = recognizer.process(contacts: rest, timestamp: 0)
        let moved = rest.map { TouchContact(id: $0.id, x: $0.x, y: $0.y + 0.1) }
        // A three-finger swipe just ended here; a quick tap right after doesn't count.
        _ = recognizer.process(contacts: moved, timestamp: 0.3)
        _ = recognizer.process(contacts: moved + [leftTap], timestamp: 0.35)
        XCTAssertNil(recognizer.process(contacts: moved, timestamp: 0.4))
    }

    func testFiveFingersCancelUntilAllLift() {
        let recognizer = FourFingerTipTapRecognizer()
        _ = recognizer.process(contacts: rest, timestamp: 0)
        _ = recognizer.process(contacts: rest + [leftTap, TouchContact(id: 5, x: 0.8, y: 0.3)], timestamp: 0.2)
        _ = recognizer.process(contacts: rest, timestamp: 0.25)
        _ = recognizer.process(contacts: rest, timestamp: 0.45)
        _ = recognizer.process(contacts: rest + [leftTap], timestamp: 0.5)
        XCTAssertNil(recognizer.process(contacts: rest, timestamp: 0.55))
        XCTAssertNil(recognizer.process(contacts: [], timestamp: 0.6))
        // Once every finger lifts, the next touch starts fresh.
        XCTAssertEqual(tipTap(leftTap, using: recognizer), .left)
    }
}
