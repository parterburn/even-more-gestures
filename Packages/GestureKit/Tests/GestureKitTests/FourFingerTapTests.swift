import XCTest
@testable import GestureKit

final class FourFingerTapTests: XCTestCase {
    /// Four fingers centered at `x`.
    private func fingers(at x: Double) -> [TouchContact] {
        [-0.09, -0.03, 0.03, 0.09].enumerated().map { TouchContact(id: Int32($0.offset + 1), x: x + $0.element, y: 0.5) }
    }

    private func tap(at x: Double, length: Double = 0.15) -> TapSide? {
        let recognizer = FourFingerTapRecognizer()
        let points = fingers(at: x)
        XCTAssertNil(recognizer.process(contacts: points, timestamp: 0))
        XCTAssertNil(recognizer.process(contacts: points, timestamp: length / 2))
        XCTAssertNil(recognizer.process(contacts: points, timestamp: length))
        return recognizer.process(contacts: [], timestamp: length + 0.01)
    }

    func testTapOnEachHalfPicksThatSide() {
        XCTAssertEqual(tap(at: 0.25), .left)
        XCTAssertEqual(tap(at: 0.75), .right)
    }

    func testTapInTheMiddleDoesNothing() {
        XCTAssertNil(tap(at: 0.5))
        XCTAssertNil(tap(at: 0.42))
        XCTAssertNil(tap(at: 0.58))
    }

    func testStaggeredLandingAndLiftingCountsOnce() {
        let recognizer = FourFingerTapRecognizer()
        let points = fingers(at: 0.25)
        XCTAssertNil(recognizer.process(contacts: Array(points.prefix(2)), timestamp: 0))
        XCTAssertNil(recognizer.process(contacts: Array(points.prefix(3)), timestamp: 0.03))
        XCTAssertNil(recognizer.process(contacts: points, timestamp: 0.06))
        XCTAssertNil(recognizer.process(contacts: Array(points.suffix(2)), timestamp: 0.15))
        XCTAssertEqual(recognizer.process(contacts: [], timestamp: 0.18), .left)
        XCTAssertNil(recognizer.process(contacts: [], timestamp: 0.2))
    }

    func testHoldingTooLongIsNotATap() {
        XCTAssertNil(tap(at: 0.25, length: 0.5))
    }

    func testThreeFingersAreNotAFourFingerTap() {
        let recognizer = FourFingerTapRecognizer()
        let points = Array(fingers(at: 0.25).prefix(3))
        _ = recognizer.process(contacts: points, timestamp: 0)
        XCTAssertNil(recognizer.process(contacts: [], timestamp: 0.1))
    }

    func testFourthFingerLandingLateIsNotATap() {
        // Three fingers rest, then a fourth taps: not a four-finger tap.
        let recognizer = FourFingerTapRecognizer()
        let points = fingers(at: 0.25)
        _ = recognizer.process(contacts: Array(points.prefix(3)), timestamp: 0)
        _ = recognizer.process(contacts: points, timestamp: 0.2)
        _ = recognizer.process(contacts: Array(points.prefix(3)), timestamp: 0.25)
        XCTAssertNil(recognizer.process(contacts: [], timestamp: 0.3))
    }

    func testSwipeIsNotATap() {
        let recognizer = FourFingerTapRecognizer()
        _ = recognizer.process(contacts: fingers(at: 0.25), timestamp: 0)
        _ = recognizer.process(contacts: fingers(at: 0.35), timestamp: 0.1)
        XCTAssertNil(recognizer.process(contacts: [], timestamp: 0.15))
    }

    func testFiveFingersCancel() {
        let recognizer = FourFingerTapRecognizer()
        _ = recognizer.process(contacts: fingers(at: 0.25), timestamp: 0)
        _ = recognizer.process(contacts: fingers(at: 0.25) + [TouchContact(id: 9, x: 0.05, y: 0.2)], timestamp: 0.05)
        _ = recognizer.process(contacts: fingers(at: 0.25), timestamp: 0.1)
        XCTAssertNil(recognizer.process(contacts: [], timestamp: 0.15))
    }

    func testAddingAFingerAfterLiftingStartsCancels() {
        let recognizer = FourFingerTapRecognizer()
        let points = fingers(at: 0.75)
        _ = recognizer.process(contacts: points, timestamp: 0)
        _ = recognizer.process(contacts: Array(points.prefix(3)), timestamp: 0.05)
        _ = recognizer.process(contacts: points, timestamp: 0.08)
        XCTAssertNil(recognizer.process(contacts: [], timestamp: 0.12))
    }
}
