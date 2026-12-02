import Foundation

/// A contact in normalized trackpad coordinates, with positive y pointing up.
public struct TouchContact: Codable, Equatable, Sendable {
    public let id: Int32
    public let x: Double
    public let y: Double

    public init(id: Int32, x: Double, y: Double) {
        self.id = id
        self.x = x
        self.y = y
    }
}

public enum GestureEvent: String, Codable, Equatable, Sendable {
    case rotateClockwise
    case rotateCounterclockwise
    case pinchIn
    case pinchOut
    case swipeLeft
    case swipeRight
}

public struct GestureConfiguration: Codable, Equatable, Sendable {
    /// Degrees between rotation actions, clamped to the supported 20–45° range.
    public var rotationStepDegrees: Double {
        didSet { rotationStepDegrees = Self.clamped(rotationStepDegrees) }
    }

    public var pinchFingerCount: Int {
        didSet { pinchFingerCount = pinchFingerCount == 2 ? 2 : 3 }
    }

    /// On: one rotation can switch several tabs, and holding still after a large rotation
    /// keeps switching, like key repeat. Off: each rotation switches exactly one tab.
    public var continuousRotation: Bool

    public init(rotationStepDegrees: Double = 30, pinchFingerCount: Int = 3, continuousRotation: Bool = true) {
        self.rotationStepDegrees = Self.clamped(rotationStepDegrees)
        self.pinchFingerCount = pinchFingerCount == 2 ? 2 : 3
        self.continuousRotation = continuousRotation
    }

    private static func clamped(_ value: Double) -> Double {
        value.isFinite ? min(45, max(20, value)) : 30
    }

    private enum CodingKeys: String, CodingKey { case rotationStepDegrees, pinchFingerCount, continuousRotation }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(rotationStepDegrees: try container.decode(Double.self, forKey: .rotationStepDegrees),
                  pinchFingerCount: try container.decodeIfPresent(Int.self, forKey: .pinchFingerCount) ?? 3,
                  continuousRotation: try container.decodeIfPresent(Bool.self, forKey: .continuousRotation) ?? true)
    }
}

/// A reusable recognizer. Call it from one serial owner, using monotonic seconds.
///
/// A session begins on the first contact and ends after every contact lifts, or,
/// once it has fired, after every contact that took part in it has lifted (so a
/// quick follow-up gesture can start while the last finger of the previous one is
/// still leaving the pad). It permits fingers to land during an initial 100 ms
/// grace period, requiring the final contact set to remain stable for 50 ms. Four
/// contacts arm at once, because no further finger can join a valid session.
/// Motion during that period is measured from the last additional finger's
/// landing. Once armed, changing IDs or contact count cancels the session, except
/// that a committed four-finger swipe may lose one finger. The caller should omit
/// lifted contacts and cancel/reset when its input source stops or changes devices.
///
/// State uses four inline contact slots; processing allocates only emitted events.
public final class GestureEngine {
    public var configuration: GestureConfiguration {
        didSet {
            // A settings change must not turn an in-progress touch into an action.
            if configuration != oldValue, state != .idle { state = .cancelled }
        }
    }

    private enum State { case idle, landing, tracking, rotating, consumed, cancelled }
    private var state: State = .idle
    private var baseline = ContactFrame()
    private var lastFrame = ContactFrame()
    private var firstTimestamp = 0.0
    private var stableTimestamp = 0.0
    private var lastTimestamp: Double?
    private var totalRotation = 0.0
    private var rotationRemainder = 0.0
    private var centroidTravel = 0.0
    private var spreadTravel = 0.0
    private var swipeCommitted = false
    /// The swipe that already fired while these four fingers stay down. Another swipe can fire
    /// without lifting: the opposite way at once, or the same way after the fingers pause.
    private var lastSwipe: GestureEvent?
    /// When the four fingers last moved, to detect a pause between swipes.
    private var stillSince = 0.0
    /// Largest |rotation| reached in the current two-finger session.
    private var peakRotation = 0.0
    /// Hold-to-repeat: the rotation where the fingers last came to rest, and when.
    private var holdAnchor = 0.0
    private var holdStart = 0.0
    private var nextRepeat: Double?
    /// Set when the fingers turn back after passing the threshold; no more repeats this session.
    private var repeatLocked = false
    /// Contacts from a fired gesture that have not lifted yet.
    private var lingering = ContactFrame()

    private static let landingGrace = 0.100
    private static let stableGrace = 0.050
    private static let rotationLock = 12.0 * Double.pi / 180
    private static let epsilon = 1e-12
    /// Normalized trackpad units are wider than they are tall, so 1.2 here is
    /// roughly 30° from horizontal on the physical surface (1.5 was roughly 25°).
    private static let swipeAxisRatio = 1.2
    /// Recorded swipes on Paul's trackpad fired after 0.16-0.50 of travel at 0.14, which felt
    /// sluggish; 0.10 fires about a third sooner while staying past the 0.06 commit point.
    private static let swipeDistance = 0.10
    /// Travel after which a four-finger swipe survives one finger lifting early.
    private static let swipeCommitDistance = 0.06
    /// Holding four fingers still this long after a swipe lets the same swipe fire again.
    static let swipeRearmPause = 0.150
    /// Frame-to-frame finger travel below this counts as holding still.
    private static let swipeStillTravel = 0.002
    /// Total rotation (degrees from where the fingers landed) before holding still repeats.
    /// A two-finger twist tops out around 90–120° for most hands; tune against the peak
    /// rotation logged by the app (see FrameProcessor) rather than by guesswork.
    static let holdRepeatThresholdDegrees = 90.0
    /// How long the fingers must stay still past the threshold before the first repeat.
    static let holdRepeatDelay = 0.400
    /// Time between repeats once repeating.
    static let holdRepeatInterval = 0.175
    /// Rotation smaller than this counts as holding still (trackpad contacts wobble).
    private static let holdJitter = 4.0 * Double.pi / 180

    /// Diagnostics for four-finger swipes: why a session armed, fired or was dropped.
    public var trace: ((String) -> Void)?

    public init(configuration: GestureConfiguration = .init()) {
        self.configuration = configuration
    }

    public func reset() {
        state = .idle
        baseline = ContactFrame()
        lastFrame = ContactFrame()
        lastTimestamp = nil
        totalRotation = 0
        rotationRemainder = 0
        centroidTravel = 0
        spreadTravel = 0
        swipeCommitted = false
        lastSwipe = nil
        stillSince = 0
        lingering = ContactFrame()
        peakRotation = 0
        holdAnchor = 0
        holdStart = 0
        nextRepeat = nil
        repeatLocked = false
    }

    /// The largest rotation, in degrees, of the two-finger session that just ended, if it
    /// became a rotation. Read once after a frame with no contacts; used to tune the
    /// hold-to-repeat threshold against real hands.
    public private(set) var lastRotationPeakDegrees: Double?

    public func process(contacts: [TouchContact], timestamp: Double) -> [GestureEvent] {
        contacts.withUnsafeBufferPointer { process(contacts: $0, timestamp: timestamp) }
    }

    public func process(contacts: UnsafeBufferPointer<TouchContact>, timestamp: Double) -> [GestureEvent] {
        if contacts.isEmpty {
            if baseline.count == 4, state == .tracking || state == .landing {
                let moved = lastFrame.meanOffset(from: baseline).map { String(format: "%.3f,%.3f", $0.x, $0.y) } ?? "?"
                trace?("lifted without firing, offset \(moved)")
            }
            if state == .rotating || (state == .cancelled && peakRotation >= Self.rotationLock) {
                lastRotationPeakDegrees = peakRotation * 180 / .pi
            } else {
                lastRotationPeakDegrees = nil
            }
            reset()
            return []
        }
        guard state != .cancelled else { return [] }
        if state == .consumed {
            guard let current = ContactFrame(contacts) else { return [] }
            lingering = lingering.keepingIDs(of: current)
            guard lingering.count == 0 else { return [] }
            // Every finger from the fired gesture has lifted; what remains starts a new one.
            reset()
        }
        guard timestamp.isFinite, lastTimestamp.map({ timestamp >= $0 }) ?? true,
              let current = ContactFrame(contacts) else {
            state = .cancelled
            return []
        }
        lastTimestamp = timestamp

        if state == .idle {
            state = .landing
            firstTimestamp = timestamp
            stableTimestamp = timestamp
            baseline = current
            lastFrame = current
            return []
        }

        if state == .landing {
            if !current.hasSameIDs(as: baseline) {
                // Only additional fingers during initial landing are permissible.
                guard timestamp - firstTimestamp <= Self.landingGrace + Self.epsilon,
                      current.count > baseline.count,
                      current.containsIDs(of: baseline) else {
                    if current.count == 4 || baseline.count == 4 {
                        trace?("landing cancelled: \(baseline.count)→\(current.count) fingers after \(Int((timestamp - firstTimestamp) * 1000))ms")
                    }
                    state = .cancelled
                    return []
                }
                baseline = current
                lastFrame = current
                stableTimestamp = timestamp
            }
            guard baseline.count == 4 ||
                  (timestamp - firstTimestamp >= Self.landingGrace - Self.epsilon &&
                   timestamp - stableTimestamp >= Self.stableGrace - Self.epsilon) else { return [] }
            guard baseline.count >= 2, baseline.radius >= 0.015 else {
                state = .cancelled
                return []
            }
            if baseline.count == 4 { trace?("4 fingers armed after \(Int((timestamp - firstTimestamp) * 1000))ms") }
            state = .tracking
        }

        if baseline.count == 4 { return trackFourFingerSwipe(current) }

        guard current.hasSameIDs(as: baseline), current.radius >= 0.005 else {
            state = .cancelled
            return []
        }

        let center = current.center
        let previousCenter = lastFrame.center
        centroidTravel += hypot(center.x - previousCenter.x, center.y - previousCenter.y)
        spreadTravel += abs(current.radius - lastFrame.radius)

        var events: [GestureEvent] = []
        switch baseline.count {
        case 2:
            let previousVector = lastFrame.vector(from: baseline.first.id, to: baseline.second.id)
            let vector = current.vector(from: baseline.first.id, to: baseline.second.id)
            // atan2(cross, dot) handles the -π/+π seam and contact reordering.
            let delta = atan2(previousVector.x * vector.y - previousVector.y * vector.x,
                              previousVector.x * vector.x + previousVector.y * vector.y)
            totalRotation += delta
            rotationRemainder += delta
            peakRotation = max(peakRotation, abs(totalRotation))
            if state == .tracking, configuration.pinchFingerCount == 2 {
                guard centroidTravel < 0.08 - Self.epsilon else {
                    state = .cancelled
                    return []
                }
                let ratio = current.radius / baseline.radius
                let radialTravel = abs(current.radius - baseline.radius)
                let angularTravel = abs(totalRotation) * baseline.radius
                if radialTravel > 2 * angularTravel,
                   ratio <= 0.75 + Self.epsilon || ratio >= 1.30 - Self.epsilon {
                    consume(current)
                    return [ratio < 1 ? .pinchIn : .pinchOut]
                }
            }
            if state == .tracking,
               abs(totalRotation) >= Self.rotationLock - Self.epsilon,
               abs(totalRotation) * baseline.radius + Self.epsilon >= 2 * max(centroidTravel, spreadTravel) {
                state = .rotating
            }
            if state == .rotating {
                let step = configuration.rotationStepDegrees * .pi / 180
                while rotationRemainder >= step - Self.epsilon {
                    events.append(.rotateCounterclockwise)
                    rotationRemainder -= step
                }
                while rotationRemainder <= -step + Self.epsilon {
                    events.append(.rotateClockwise)
                    rotationRemainder += step
                }
                if !configuration.continuousRotation {
                    // One tab per gesture: the first step ends the session until the fingers lift.
                    if let first = events.first {
                        consume(current)
                        return [first]
                    }
                } else if let repeated = holdRepeat(timestamp), events.isEmpty {
                    // holdRepeat always runs, so the hold clock restarts on any turning, even a stepping frame.
                    events.append(repeated)
                }
            }
        case 3:
            guard configuration.pinchFingerCount == 3 else { state = .cancelled; return [] }
            guard centroidTravel < 0.08 - Self.epsilon else {
                state = .cancelled
                return []
            }
            let ratio = current.radius / baseline.radius
            if ratio <= 0.75 + Self.epsilon {
                events.append(.pinchIn)
                consume(current)
            } else if ratio >= 1.30 - Self.epsilon {
                events.append(.pinchOut)
                consume(current)
            }
        default:
            state = .cancelled
        }
        lastFrame = current
        return events
    }

    /// Key-repeat for rotation. Once the fingers have turned past the threshold and then
    /// stay still for `holdRepeatDelay`, repeat the step in the same direction every
    /// `holdRepeatInterval`. Any further turning restarts the hold clock; turning back
    /// toward the start after passing the threshold ends repeating for this session.
    /// Lifting a finger ends the session (and so the repeat) in `process`.
    private func holdRepeat(_ timestamp: Double) -> GestureEvent? {
        guard !repeatLocked else { return nil }
        let threshold = Self.holdRepeatThresholdDegrees * .pi / 180
        let moved = totalRotation - holdAnchor
        if abs(moved) > Self.holdJitter {
            if abs(holdAnchor) >= threshold - Self.epsilon, (moved > 0) != (holdAnchor > 0) {
                repeatLocked = true
                return nil
            }
            holdAnchor = totalRotation
            holdStart = timestamp
            nextRepeat = nil
            return nil
        }
        guard abs(holdAnchor) >= threshold - Self.epsilon else { return nil }
        let due = nextRepeat ?? holdStart + Self.holdRepeatDelay
        guard timestamp >= due - Self.epsilon else { return nil }
        // At most one repeat per frame, so a gap in frames never fires a burst.
        nextRepeat = max(due, timestamp - Self.holdRepeatInterval) + Self.holdRepeatInterval
        return holdAnchor > 0 ? .rotateCounterclockwise : .rotateClockwise
    }

    private func consume(_ current: ContactFrame) {
        state = .consumed
        lingering = current
    }

    private func trackFourFingerSwipe(_ current: ContactFrame) -> [GestureEvent] {
        let timestamp = lastTimestamp ?? 0
        if lastSwipe != nil {
            // After a swipe, a finger lifting ends re-arming: wait for the rest to lift as before.
            guard current.count == 4, current.hasSameIDs(as: baseline) else { consume(current); return [] }
            if let step = current.meanOffset(from: lastFrame), hypot(step.x, step.y) >= Self.swipeStillTravel {
                stillSince = timestamp
            } else if timestamp - stillSince >= Self.swipeRearmPause - Self.epsilon {
                // A pause: any swipe may fire next, measured from here.
                lastSwipe = nil
                rebaseline(current)
                return []
            }
        }
        // The ring or little finger often leaves the pad early in a quick flick. Once the
        // swipe is clearly underway, keep following the fingers that are still down.
        guard current.count == 4 || (swipeCommitted && current.count == 3),
              let offset = current.meanOffset(from: baseline) else {
            let moved = lastFrame.meanOffset(from: baseline).map { String(format: "%.3f,%.3f", $0.x, $0.y) } ?? "?"
            trace?("dropped: \(current.count) fingers (ids changed or lifted), committed \(swipeCommitted), last offset \(moved)")
            state = .cancelled
            return []
        }
        if current.count == 4 {
            let ratio = current.radius / baseline.radius
            guard ratio >= 0.85 - Self.epsilon, ratio <= 1.15 + Self.epsilon else {
                trace?(String(format: "dropped: spread ratio %.2f, offset %.3f,%.3f", ratio, offset.x, offset.y))
                if lastSwipe != nil { consume(current) } else { state = .cancelled }
                return []
            }
        }
        let dx = abs(offset.x)
        let dy = abs(offset.y)
        if dy >= 0.08, dy > dx {
            trace?(String(format: "dropped: vertical, offset %.3f,%.3f", offset.x, offset.y))
            if lastSwipe != nil { consume(current) } else { state = .cancelled }
            return []
        }
        let horizontal = dx + Self.epsilon >= Self.swipeAxisRatio * dy
        let direction: GestureEvent = offset.x < 0 ? .swipeLeft : .swipeRight
        if let lastSwipe, direction == lastSwipe {
            // Still carrying on the swipe that fired: follow the fingers, so turning back is
            // measured from where they turned, and one long swipe never fires twice.
            rebaseline(current)
            return []
        }
        if horizontal, dx >= Self.swipeCommitDistance - Self.epsilon { swipeCommitted = true }
        lastFrame = current
        guard horizontal, dx >= Self.swipeDistance - Self.epsilon else { return [] }
        trace?(String(format: "fired %@ with %d fingers, offset %.3f,%.3f", direction.rawValue, current.count, offset.x, offset.y))
        if current.count == 4 {
            // Stay armed with all four fingers down, so the next swipe needs no lift.
            lastSwipe = direction
            stillSince = timestamp
            rebaseline(current)
        } else {
            consume(current)
        }
        return [direction]
    }

    private func rebaseline(_ current: ContactFrame) {
        baseline = current
        lastFrame = current
        swipeCommitted = false
        centroidTravel = 0
        spreadTravel = 0
    }
}

struct Point {
    var x: Double
    var y: Double
}

/// Inline storage avoids allocating/retaining framework buffers on the hot path.
struct ContactFrame {
    private static let empty = TouchContact(id: 0, x: 0, y: 0)
    var first = Self.empty
    var second = Self.empty
    var third = Self.empty
    var fourth = Self.empty
    var count = 0

    init() {}

    init?(_ contacts: UnsafeBufferPointer<TouchContact>) {
        guard (1...4).contains(contacts.count) else { return nil }
        count = contacts.count
        for i in 0..<count {
            let contact = contacts[i]
            guard contact.x.isFinite, contact.y.isFinite,
                  (0...1).contains(contact.x), (0...1).contains(contact.y) else { return nil }
            for j in 0..<i where contacts[j].id == contact.id { return nil }
            switch i {
            case 0: first = contact
            case 1: second = contact
            case 2: third = contact
            default: fourth = contact
            }
        }
    }

    subscript(_ index: Int) -> TouchContact {
        switch index {
        case 0: return first
        case 1: return second
        case 2: return third
        default: return fourth
        }
    }

    var center: Point {
        var x = 0.0
        var y = 0.0
        for i in 0..<count {
            x += self[i].x
            y += self[i].y
        }
        return Point(x: x / Double(count), y: y / Double(count))
    }

    /// Root mean square radius treats asymmetric three-finger arrangements evenly.
    var radius: Double {
        let center = center
        var squared = 0.0
        for i in 0..<count {
            let point = self[i]
            squared += pow(point.x - center.x, 2) + pow(point.y - center.y, 2)
        }
        return sqrt(squared / Double(count))
    }

    mutating func append(_ contact: TouchContact) {
        switch count {
        case 0: first = contact
        case 1: second = contact
        case 2: third = contact
        case 3: fourth = contact
        default: return
        }
        count += 1
    }

    /// The contacts of this frame whose IDs are also present in `other`.
    func keepingIDs(of other: ContactFrame) -> ContactFrame {
        var kept = ContactFrame()
        for i in 0..<count {
            for j in 0..<other.count where other[j].id == self[i].id { kept.append(self[i]) }
        }
        return kept
    }

    /// Mean per-finger displacement from `origin`, or nil if a contact is not in `origin`.
    func meanOffset(from origin: ContactFrame) -> Point? {
        guard count > 0 else { return nil }
        var x = 0.0
        var y = 0.0
        for i in 0..<count {
            var found = false
            for j in 0..<origin.count where origin[j].id == self[i].id {
                x += self[i].x - origin[j].x
                y += self[i].y - origin[j].y
                found = true
            }
            if !found { return nil }
        }
        return Point(x: x / Double(count), y: y / Double(count))
    }

    func containsIDs(of other: ContactFrame) -> Bool {
        for i in 0..<other.count {
            var found = false
            for j in 0..<count where self[j].id == other[i].id { found = true }
            if !found { return false }
        }
        return true
    }

    func hasSameIDs(as other: ContactFrame) -> Bool {
        count == other.count && containsIDs(of: other)
    }

    func vector(from firstID: Int32, to secondID: Int32) -> Point {
        var a = Self.empty
        var b = Self.empty
        for i in 0..<count {
            if self[i].id == firstID { a = self[i] }
            if self[i].id == secondID { b = self[i] }
        }
        return Point(x: b.x - a.x, y: b.y - a.y)
    }
}
