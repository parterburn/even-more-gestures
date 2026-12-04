import Foundation

/// Who gets a 4-finger sideways swipe, EMG's sidebar gesture or macOS Spaces, given the
/// modifier keys the person is holding.
public enum SwipeRouting {
    /// The modifier keys held during a swipe, from real key presses only.
    public struct Held: Equatable {
        public var command: Bool
        /// ⌥, ⌃ or ⇧.
        public var other: Bool
        public init(command: Bool = false, other: Bool = false) { self.command = command; self.other = other }
        public static let none = Held()
        public var any: Bool { command || other }
    }

    /// True when the swipe is EMG's to toggle a sidebar with, so Spaces should not switch.
    /// - Parameter commandForSidebars: false (default): a plain swipe toggles sidebars and any
    ///   modifier hands it to Spaces. true: a plain swipe switches Spaces and ⌘ alone toggles
    ///   sidebars; ⌘ with other modifiers stays with macOS, since that's some other shortcut.
    public static func isSidebarSwipe(held: Held, commandForSidebars: Bool) -> Bool {
        commandForSidebars ? held.command && !held.other : !held.any
    }
}
