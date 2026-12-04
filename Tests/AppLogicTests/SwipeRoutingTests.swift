import XCTest
@testable import AppLogic

final class SwipeRoutingTests: XCTestCase {
    private let command = SwipeRouting.Held(command: true)
    private let option = SwipeRouting.Held(other: true)
    private let commandShift = SwipeRouting.Held(command: true, other: true)

    func testDefaultPlainSwipeIsSidebarAndAnyModifierGoesToSpaces() {
        XCTAssertTrue(SwipeRouting.isSidebarSwipe(held: .none, commandForSidebars: false))
        XCTAssertFalse(SwipeRouting.isSidebarSwipe(held: command, commandForSidebars: false))
        XCTAssertFalse(SwipeRouting.isSidebarSwipe(held: option, commandForSidebars: false))
        XCTAssertFalse(SwipeRouting.isSidebarSwipe(held: commandShift, commandForSidebars: false))
    }

    func testFlippedPlainSwipeGoesToSpacesAndCommandAloneIsSidebar() {
        XCTAssertFalse(SwipeRouting.isSidebarSwipe(held: .none, commandForSidebars: true))
        XCTAssertTrue(SwipeRouting.isSidebarSwipe(held: command, commandForSidebars: true))
        XCTAssertFalse(SwipeRouting.isSidebarSwipe(held: option, commandForSidebars: true))
        XCTAssertFalse(SwipeRouting.isSidebarSwipe(held: commandShift, commandForSidebars: true))
    }
}
