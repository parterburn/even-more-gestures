import XCTest
@testable import EvenMoreGestures

final class DockSwipeGuardTests: XCTestCase {
    private let began: Int64 = 1, changed: Int64 = 2, ended: Int64 = 4, cancelled: Int64 = 8
    private let horizontal: Int64 = 1, vertical: Int64 = 2
    private var clock: TimeInterval = 100

    private func makeGuard(suppress: @escaping () -> Bool) -> DockSwipeGuard {
        let guardian = DockSwipeGuard()
        guardian.shouldSuppress = suppress
        guardian.now = { [unowned self] in self.clock }
        return guardian
    }

    private func swipe(_ guardian: DockSwipeGuard, motion: Int64, phase: Int64) -> (Bool, Bool) {
        clock += 0.016
        let dock = guardian.shouldDrop(type: 30, hidType: 23, motion: motion, phase: phase)
        let gesture = guardian.shouldDrop(type: 29, hidType: 23, motion: motion, phase: phase)
        return (dock, gesture)
    }

    func testDropsWholeHorizontalSwipeDecidedOnItsFirstEvent() {
        var suppress = true
        let guardian = makeGuard { suppress }
        XCTAssertTrue(swipe(guardian, motion: horizontal, phase: began) == (true, true))
        // A finger lifting mid-swipe must not hand the rest of the swipe to the Dock.
        suppress = false
        XCTAssertTrue(swipe(guardian, motion: horizontal, phase: changed) == (true, true))
        XCTAssertTrue(swipe(guardian, motion: horizontal, phase: ended) == (true, true))
        // The next swipe gets its own decision.
        XCTAssertTrue(swipe(guardian, motion: horizontal, phase: began) == (false, false))
        XCTAssertTrue(swipe(guardian, motion: horizontal, phase: changed) == (false, false))
        XCTAssertTrue(swipe(guardian, motion: horizontal, phase: cancelled) == (false, false))
    }

    func testPassedSwipeStaysWithTheDockEvenIfFourFingersArriveLater() {
        var suppress = false
        let guardian = makeGuard { suppress }
        XCTAssertTrue(swipe(guardian, motion: horizontal, phase: began) == (false, false))
        suppress = true
        XCTAssertTrue(swipe(guardian, motion: horizontal, phase: changed) == (false, false))
        XCTAssertTrue(swipe(guardian, motion: horizontal, phase: ended) == (false, false))
    }

    func testVerticalSwipesAndOtherGesturesAlwaysPass() {
        let guardian = makeGuard { true }
        XCTAssertTrue(swipe(guardian, motion: vertical, phase: began) == (false, false))
        XCTAssertTrue(swipe(guardian, motion: vertical, phase: ended) == (false, false))
        // Not a dock swipe (for example a magnify or rotate gesture event).
        XCTAssertFalse(guardian.shouldDrop(type: 29, hidType: 8, motion: horizontal, phase: began))
        XCTAssertFalse(guardian.shouldDrop(type: 22, hidType: 23, motion: horizontal, phase: began))
    }

    func testStaleSwipeWithoutAnEndDoesNotCaptureTheNextOne() {
        var suppress = true
        let guardian = makeGuard { suppress }
        XCTAssertTrue(swipe(guardian, motion: horizontal, phase: began) == (true, true))
        clock += 5
        suppress = false
        XCTAssertTrue(swipe(guardian, motion: horizontal, phase: began) == (false, false))
    }

    func testLoneEndEventDoesNotStartASwipe() {
        var suppress = true
        let guardian = makeGuard { suppress }
        clock += 5
        XCTAssertFalse(guardian.shouldDrop(type: 29, hidType: 23, motion: horizontal, phase: ended))
        suppress = false
        XCTAssertTrue(swipe(guardian, motion: horizontal, phase: began) == (false, false))
    }

    func testDropsWholeSystemPinchDecidedOnItsFirstEvent() {
        var suppress = true
        let guardian = DockSwipeGuard()
        guardian.shouldSuppressPinch = { suppress }
        guardian.now = { [unowned self] in self.clock }
        clock += 0.016; XCTAssertTrue(guardian.shouldDropPinch(phase: began))
        suppress = false
        clock += 0.016; XCTAssertTrue(guardian.shouldDropPinch(phase: changed))
        clock += 0.016; XCTAssertTrue(guardian.shouldDropPinch(phase: ended))
        // The next pinch gets its own decision.
        clock += 0.016; XCTAssertFalse(guardian.shouldDropPinch(phase: began))
        suppress = true
        clock += 0.016; XCTAssertFalse(guardian.shouldDropPinch(phase: changed))
        // A pinch that never ended doesn't capture the next one.
        clock += 1; XCTAssertTrue(guardian.shouldDropPinch(phase: began))
    }
}
