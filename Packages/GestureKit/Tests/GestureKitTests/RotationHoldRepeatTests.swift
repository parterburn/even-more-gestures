import XCTest
@testable import GestureKit

final class RotationHoldRepeatTests: XCTestCase {
    func pair(_ degrees: Double) -> [TouchContact] {
        let a = degrees * .pi / 180
        return [.init(id:1,x:0.5+cos(a)*0.15,y:0.5+sin(a)*0.15),.init(id:2,x:0.5-cos(a)*0.15,y:0.5-sin(a)*0.15)]
    }
    func engine(_ enabled: Bool = true) -> GestureEngine {
        let e = GestureEngine(configuration:.init(rotationHoldRepeat:enabled))
        _ = e.process(contacts:pair(0),timestamp:0)
        _ = e.process(contacts:pair(0),timestamp:0.11)
        return e
    }
    /// Turns in 10° frames from `from` to `to`, 10 ms apart, starting at `start`. Returns the events and end time.
    func turn(_ e: GestureEngine, from: Double, to: Double, start: Double) -> ([GestureEvent], Double) {
        var events: [GestureEvent] = []; var t = start
        let dir = to > from ? 10.0 : -10.0
        for angle in stride(from: from + dir, through: to, by: dir) { t += 0.01; events += e.process(contacts:pair(angle),timestamp:t) }
        return (events, t)
    }
    /// Holds still at `angle` until `until`, 10 ms frames, with ±1° wobble. Returns (time, event) pairs.
    func hold(_ e: GestureEngine, at angle: Double, from start: Double, until end: Double) -> [(Double, GestureEvent)] {
        var out: [(Double, GestureEvent)] = []; var t = start; var i = 0
        while t < end - 1e-9 { t += 0.01; i += 1; for ev in e.process(contacts:pair(angle + (i % 2 == 0 ? 1 : -1)),timestamp:t) { out.append((t, ev)) } }
        return out
    }

    func testOffByDefault() {
        let e = engine(false)
        let (_, t) = turn(e, from:0, to:-120, start:0.11)
        XCTAssertTrue(hold(e, at:-120, from:t, until:t + 1.5).isEmpty)
        XCTAssertFalse(GestureConfiguration().rotationHoldRepeat)
    }
    func testNoRepeatBelowThreshold() {
        let e = engine()
        let (events, t) = turn(e, from:0, to:-80, start:0.11)
        XCTAssertEqual(events, [.rotateClockwise, .rotateClockwise])
        XCTAssertTrue(hold(e, at:-80, from:t, until:t + 1.5).isEmpty)
    }
    func testRepeatsClockwiseAfterDelayThenAtInterval() {
        let e = engine()
        let (events, t) = turn(e, from:0, to:-100, start:0.11)
        XCTAssertEqual(events, [.rotateClockwise, .rotateClockwise, .rotateClockwise])
        let repeats = hold(e, at:-100, from:t, until:t + 1.0)
        XCTAssertEqual(repeats.map(\.1), Array(repeating: .rotateClockwise, count: 4))
        XCTAssertEqual(repeats[0].0 - t, GestureEngine.holdRepeatDelay, accuracy: 0.011)
        XCTAssertEqual(repeats[1].0 - repeats[0].0, GestureEngine.holdRepeatInterval, accuracy: 0.011)
    }
    func testRepeatsCounterclockwise() {
        let e = engine()
        let (_, t) = turn(e, from:0, to:100, start:0.11)
        let repeats = hold(e, at:100, from:t, until:t + 0.6)
        XCTAssertEqual(repeats.map(\.1), [.rotateCounterclockwise, .rotateCounterclockwise])
    }
    func testTurningFurtherRestartsTheHoldClock() {
        let e = engine()
        var (_, t) = turn(e, from:0, to:-100, start:0.11)
        XCTAssertTrue(hold(e, at:-100, from:t, until:t + 0.3).isEmpty)
        t += 0.3
        let more: [GestureEvent]
        (more, t) = turn(e, from:-100, to:-120, start:t)
        XCTAssertEqual(more, [.rotateClockwise])
        XCTAssertTrue(hold(e, at:-120, from:t, until:t + 0.39).isEmpty)
    }
    func testTurningBackStopsRepeatingForTheSession() {
        let e = engine()
        var (_, t) = turn(e, from:0, to:-100, start:0.11)
        XCTAssertFalse(hold(e, at:-100, from:t, until:t + 0.6).isEmpty)
        t += 0.6
        let back: [GestureEvent]
        (back, t) = turn(e, from:-100, to:-90, start:t)
        XCTAssertTrue(back.allSatisfy { $0 == .rotateCounterclockwise })
        XCTAssertTrue(hold(e, at:-90, from:t, until:t + 1.5).isEmpty)
    }
    func testLiftingStopsAndReportsPeak() {
        let e = engine()
        let (_, t) = turn(e, from:0, to:-110, start:0.11)
        XCTAssertFalse(hold(e, at:-110, from:t, until:t + 0.5).isEmpty)
        XCTAssertEqual(e.process(contacts:[], timestamp:t + 0.51), [])
        XCTAssertEqual(try XCTUnwrap(e.lastRotationPeakDegrees), 111, accuracy: 0.5)
        XCTAssertEqual(e.process(contacts:pair(-110), timestamp:t + 0.6), [])
        XCTAssertEqual(e.process(contacts:pair(-110), timestamp:t + 1.5), [])
    }
    func testOldConfigurationDecodesWithRepeatOff() throws {
        let old = try JSONDecoder().decode(GestureConfiguration.self,from:Data(#"{"rotationStepDegrees":30,"pinchFingerCount":2}"#.utf8))
        XCTAssertFalse(old.rotationHoldRepeat)
    }
}
