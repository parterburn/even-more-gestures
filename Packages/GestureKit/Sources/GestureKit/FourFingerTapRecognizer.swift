import Foundation

/// Which half of the trackpad a four-finger tap landed on.
public enum TapSide: String, Equatable, Sendable { case left, right }

/// Recognizes a short, stationary four-finger tap and reports which half of the trackpad it
/// was on, by the fingers' center. A tap centered in the middle `deadZone` does nothing, so
/// a tap near the center never toggles the wrong sidebar. macOS has no four-finger tap of its
/// own, and a four-finger swipe moves, so neither is mistaken for this.
/// Fingers may land and lift over several frames. Call it from the same serial owner as
/// `GestureEngine`.
public final class FourFingerTapRecognizer {
    private enum State { case idle, landing, tracking, lifting, cancelled }
    private var state: State = .idle
    private var firstTimestamp = 0.0
    private var lastTimestamp: Double?
    private var baseline = ContactFrame()
    private var lastFrame = ContactFrame()

    /// All four fingers must be down within this long of the first.
    static let landingGrace = 0.120
    /// From the first finger landing to the last lifting.
    static let maximumDuration = 0.350
    static let maximumTravel = 0.030
    /// Centers between these x positions (0 is the left edge, 1 the right) are ignored.
    public static let deadZone = 0.40...0.60

    public init() {}

    /// Consume this touch until every finger lifts when another gesture has fired.
    public func cancel() { state = .cancelled }

    public func reset() {
        state = .idle
        lastTimestamp = nil
        baseline = ContactFrame()
        lastFrame = ContactFrame()
    }

    public func process(contacts: [TouchContact], timestamp: Double) -> TapSide? {
        contacts.withUnsafeBufferPointer { process(contacts: $0, timestamp: timestamp) }
    }

    public func process(contacts: UnsafeBufferPointer<TouchContact>, timestamp: Double) -> TapSide? {
        guard timestamp.isFinite, lastTimestamp.map({ timestamp >= $0 }) ?? true else {
            state = .cancelled
            return nil
        }
        lastTimestamp = timestamp

        if contacts.isEmpty {
            defer { reset() }
            guard state == .tracking || state == .lifting, timestamp - firstTimestamp <= Self.maximumDuration + 1e-9,
                  baseline.count == 4 else { return nil }
            let x = baseline.center.x
            if x < Self.deadZone.lowerBound { return .left }
            if x > Self.deadZone.upperBound { return .right }
            return nil
        }
        // Five contacts, or an invalid one, can't be a four-finger tap.
        guard let current = ContactFrame(contacts) else { state = .cancelled; return nil }

        switch state {
        case .idle:
            firstTimestamp = timestamp
            baseline = current
            state = current.count == 4 ? .tracking : .landing
        case .landing:
            guard timestamp - firstTimestamp <= Self.landingGrace + 1e-9,
                  current.containsIDs(of: baseline), isStationary(current) else { state = .cancelled; return nil }
            if current.count > baseline.count { baseline = merged(current) }
            if current.count == 4 { state = .tracking }
        case .tracking, .lifting:
            guard timestamp - firstTimestamp <= Self.maximumDuration + 1e-9,
                  lastFrame.containsIDs(of: current), isStationary(current) else { state = .cancelled; return nil }
            if current.count < 4 { state = .lifting }
        case .cancelled:
            return nil
        }
        lastFrame = current
        return nil
    }

    /// The new frame, keeping each earlier finger at the spot where it landed.
    private func merged(_ current: ContactFrame) -> ContactFrame {
        var result = ContactFrame()
        for i in 0..<current.count {
            var contact = current[i]
            for j in 0..<baseline.count where baseline[j].id == contact.id { contact = baseline[j] }
            result.append(contact)
        }
        return result
    }

    private func isStationary(_ current: ContactFrame) -> Bool {
        for i in 0..<current.count {
            for j in 0..<baseline.count where baseline[j].id == current[i].id {
                if hypot(current[i].x - baseline[j].x, current[i].y - baseline[j].y) > Self.maximumTravel { return false }
            }
        }
        return true
    }
}
