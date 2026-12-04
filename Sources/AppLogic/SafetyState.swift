import Foundation

/// Undo belongs to the process that actually closed the tab, never just an app name.
public struct UndoWindow {
    /// How long a spread after a pinch-close reopens the tab instead of opening a new one.
    /// 3 s felt too long: a deliberate new-tab spread right after closing reopened instead.
    public static let duration: TimeInterval = 1.25
    private var pending: (pid: Int32, deadline: Date)?
    public init() {}
    public mutating func didClose(pid: Int32, supportsReopen: Bool, now: Date = Date()) {
        pending = supportsReopen ? (pid, now.addingTimeInterval(Self.duration)) : nil
    }
    public func shouldReopen(pid: Int32, now: Date = Date()) -> Bool {
        guard let pending else { return false }
        return pending.pid == pid && now < pending.deadline
    }
    public mutating func clear() { pending = nil }
}

public struct PauseState {
    public var indefinitely = false
    public var until: Date?
    public init() {}
    public func isPaused(at date: Date = Date()) -> Bool {
        indefinitely || (until.map { date < $0 } ?? false)
    }
    public func remainingTime(at date: Date = Date()) -> TimeInterval? {
        guard let until, until > date else { return nil }
        return until.timeIntervalSince(date)
    }
    public mutating func pauseForHour(now: Date = Date()) {
        indefinitely = false
        until = now.addingTimeInterval(3600)
    }
    public mutating func toggle(now: Date = Date()) {
        indefinitely = !isPaused(at: now)
        until = nil
    }
    public mutating func resume() { indefinitely = false; until = nil }
}

/// A tip shown only the first few times it applies, and at most once per launch, so it teaches
/// without nagging. The count persists through `store`.
public struct LimitedHint {
    public let maximumShows: Int
    private var shownThisLaunch = false
    private let load: () -> Int
    private let store: (Int) -> Void
    public init(maximumShows: Int, load: @escaping () -> Int, store: @escaping (Int) -> Void) {
        self.maximumShows = maximumShows; self.load = load; self.store = store
    }
    /// True when the hint should show now; counts it as shown.
    public mutating func shouldShow() -> Bool {
        let count = load()
        guard !shownThisLaunch, count < maximumShows else { return false }
        shownThisLaunch = true
        store(count + 1)
        return true
    }
}
