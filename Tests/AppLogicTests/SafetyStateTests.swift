import XCTest
@testable import AppLogic

final class SafetyStateTests: XCTestCase {
    func testUndoIsProcessScopedAndExpiresAfterItsWindow() {
        var state = UndoWindow()
        let start = Date(timeIntervalSince1970: 100)
        state.didClose(pid: 12, supportsReopen: true, now: start)
        XCTAssertTrue(state.shouldReopen(pid: 12, now: start.addingTimeInterval(1.249)))
        XCTAssertFalse(state.shouldReopen(pid: 13, now: start))
        XCTAssertFalse(state.shouldReopen(pid: 12, now: start.addingTimeInterval(1.25)))
        state.clear()
        XCTAssertFalse(state.shouldReopen(pid: 12, now: start))
    }
    func testUnsupportedCloseClearsExistingUndo() {
        var state = UndoWindow()
        state.didClose(pid: 12, supportsReopen: true)
        state.didClose(pid: 12, supportsReopen: false)
        XCTAssertFalse(state.shouldReopen(pid: 12))
    }
    func testTimedPauseExpiresAndTogglingResumesImmediately() {
        var state = PauseState()
        let start = Date(timeIntervalSince1970: 100)
        state.pauseForHour(now: start)
        XCTAssertTrue(state.isPaused(at: start.addingTimeInterval(3599)))
        XCTAssertEqual(state.remainingTime(at: start.addingTimeInterval(3570)), 30)
        XCTAssertFalse(state.isPaused(at: start.addingTimeInterval(3600)))
        XCTAssertNil(state.remainingTime(at: start.addingTimeInterval(3600)))
        state.toggle(now: start)
        XCTAssertFalse(state.isPaused(at: start))
        state.toggle(now: start)
        XCTAssertTrue(state.isPaused(at: start.addingTimeInterval(99999)))
    }
}

final class LimitedHintTests: XCTestCase {
    func testShowsOncePerLaunchUpToTheLimit() {
        var saved = 0
        func launch() -> LimitedHint { LimitedHint(maximumShows: 3, load: { saved }, store: { saved = $0 }) }
        for expected in 1...3 {
            var hint = launch()
            XCTAssertTrue(hint.shouldShow())
            XCTAssertFalse(hint.shouldShow(), "only once per launch")
            XCTAssertEqual(saved, expected)
        }
        var hint = launch()
        XCTAssertFalse(hint.shouldShow(), "never after the limit")
        XCTAssertEqual(saved, 3)
    }
}
