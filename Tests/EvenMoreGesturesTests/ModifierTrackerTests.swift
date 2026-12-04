import XCTest
@testable import EvenMoreGestures

final class ModifierTrackerTests: XCTestCase {
    func testTracksRealPressesAndDropsMissedReleases() {
        let tracker = ModifierTracker()
        var down: Set<CGKeyCode> = []
        tracker.systemKeyDown = { down.contains($0) }
        XCTAssertFalse(tracker.anyHeld())
        // Left ⌘ pressed.
        down = [55]; tracker.update(keyCode: 55, flags: CGEventFlags.maskCommand.rawValue | 0x08)
        XCTAssertTrue(tracker.anyHeld())
        XCTAssertEqual(tracker.heldFlags(), .maskCommand)
        // Right ⌘ pressed too, then left released: still held.
        down = [55, 54]; tracker.update(keyCode: 54, flags: CGEventFlags.maskCommand.rawValue | 0x18)
        down = [54]; tracker.update(keyCode: 55, flags: CGEventFlags.maskCommand.rawValue | 0x10)
        XCTAssertTrue(tracker.anyHeld())
        // The release of right ⌘ was missed, but the system shows it up: not held.
        down = []
        XCTAssertFalse(tracker.anyHeld())
    }

    func testHeldFlagsDropsMissedReleases() {
        let tracker = ModifierTracker()
        var down: Set<CGKeyCode> = [55, 58]
        tracker.systemKeyDown = { down.contains($0) }
        tracker.update(keyCode: 55, flags: CGEventFlags.maskCommand.rawValue | 0x08)
        tracker.update(keyCode: 58, flags: CGEventFlags([.maskCommand, .maskAlternate]).rawValue | 0x28)
        XCTAssertEqual(tracker.heldFlags(), [.maskCommand, .maskAlternate])
        // ⌥'s release was missed: ⌘ alone remains, so a flipped-mode swipe still counts.
        down = [55]
        XCTAssertEqual(tracker.heldFlags(), .maskCommand)
    }

    func testPostedShortcutFlagsAloneNeverCountAsHeld() {
        let tracker = ModifierTracker()
        // The system state reports ⌘ down after our post, but no real press was seen.
        tracker.systemKeyDown = { _ in true }
        XCTAssertFalse(tracker.anyHeld())
        XCTAssertEqual(tracker.heldFlags(), [])
    }
}
