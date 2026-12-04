import Foundation

/// Which side of the resting fingers a tip-tap landed on.
public enum TipTapSide: String, Equatable, Sendable { case left, right }

/// Recognizes a four-finger tip-tap: three fingers rest still on the trackpad, then a fourth
/// taps briefly to their left or right. The side decides which sidebar toggles, so it never
/// needs a sideways swipe and leaves macOS's four-finger Spaces swipe alone.
///
/// The three resting fingers must be down and still for `minimumRest` before the tap lands,
/// so four fingers landing together (the start of a swipe) never count. The tap must lift
/// within `maximumTap` without moving, while the resting fingers stay put. A tap between the
/// resting fingers is ignored. Keeping the three fingers down allows another tip-tap.
/// Call it from the same serial owner as `GestureEngine`.
public final class FourFingerTipTapRecognizer {
    private enum State: Equatable {
        case idle
        /// Three fingers down and still since `since`.
        case resting(since: Double)
        /// A fourth finger landed at `start`.
        case tapping(start: Double)
        /// Wait for every finger to lift.
        case cancelled
    }
    private var state: State = .idle
    private var lastTimestamp: Double?
    /// The resting fingers, where they were when they settled (or when the tap landed).
    private var resting = ContactFrame()
    private var tap = TouchContact(id: 0, x: 0, y: 0)

    static let minimumRest = 0.150
    static let maximumTap = 0.300
    static let maximumTravel = 0.025

    public init() {}

    /// Consume this touch until every finger lifts when another gesture has fired.
    public func cancel() { state = .cancelled }

    public func reset() {
        state = .idle
        lastTimestamp = nil
        resting = ContactFrame()
    }

    public func process(contacts: [TouchContact], timestamp: Double) -> TipTapSide? {
        contacts.withUnsafeBufferPointer { process(contacts: $0, timestamp: timestamp) }
    }

    public func process(contacts: UnsafeBufferPointer<TouchContact>, timestamp: Double) -> TipTapSide? {
        if contacts.isEmpty { reset(); return nil }
        guard timestamp.isFinite, lastTimestamp.map({ timestamp >= $0 }) ?? true else {
            state = .cancelled
            return nil
        }
        lastTimestamp = timestamp
        guard state != .cancelled else { return nil }
        // Five contacts, or an invalid one, end the touch for this recognizer.
        guard let current = ContactFrame(contacts) else { state = .cancelled; return nil }

        switch state {
        case .idle:
            if current.count == 3 { settle(current, at: timestamp) }
            else if current.count == 4 { state = .cancelled }
        case .resting(let since):
            switch current.count {
            case 3:
                // Moving or swapping fingers restarts the rest.
                if !current.hasSameIDs(as: resting) || !isStill(current) { settle(current, at: timestamp) }
            case 4:
                guard timestamp - since >= Self.minimumRest - 1e-9, current.containsIDs(of: resting), isStill(current),
                      let newcomer = newContact(in: current) else { state = .cancelled; return nil }
                tap = newcomer
                resting = current.keepingIDs(of: resting)
                state = .tapping(start: timestamp)
            default:
                state = .idle
            }
        case .tapping(let start):
            guard timestamp - start <= Self.maximumTap + 1e-9, current.containsIDs(of: resting), isStill(current) else {
                state = .cancelled
                return nil
            }
            switch current.count {
            case 4:
                guard let moved = position(of: tap.id, in: current),
                      hypot(moved.x - tap.x, moved.y - tap.y) <= Self.maximumTravel else { state = .cancelled; return nil }
            case 3:
                let side = side(of: tap)
                settle(current, at: timestamp)
                return side
            default:
                state = .cancelled
            }
        case .cancelled:
            break
        }
        return nil
    }

    private func settle(_ frame: ContactFrame, at timestamp: Double) {
        resting = frame
        state = .resting(since: timestamp)
    }

    /// Every resting finger that is still down is within `maximumTravel` of where it settled.
    private func isStill(_ current: ContactFrame) -> Bool {
        for i in 0..<resting.count {
            guard let point = position(of: resting[i].id, in: current) else { continue }
            if hypot(point.x - resting[i].x, point.y - resting[i].y) > Self.maximumTravel { return false }
        }
        return true
    }

    private func newContact(in current: ContactFrame) -> TouchContact? {
        for i in 0..<current.count where position(of: current[i].id, in: resting) == nil { return current[i] }
        return nil
    }

    private func position(of id: Int32, in frame: ContactFrame) -> TouchContact? {
        for i in 0..<frame.count where frame[i].id == id { return frame[i] }
        return nil
    }

    private func side(of tap: TouchContact) -> TipTapSide? {
        var minX = 1.0, maxX = 0.0
        for i in 0..<resting.count { minX = min(minX, resting[i].x); maxX = max(maxX, resting[i].x) }
        if tap.x < minX { return .left }
        if tap.x > maxX { return .right }
        return nil
    }
}
