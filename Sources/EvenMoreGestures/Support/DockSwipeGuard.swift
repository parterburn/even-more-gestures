import AppKit
import OSLog

/// Keeps macOS from switching Spaces when a four-finger sideways swipe is one of ours.
///
/// With "Swipe between full-screen applications" on four fingers (and on a fresh Mac a
/// four-finger sideways swipe switches Spaces either way), the Dock turns the same swipe EMG
/// uses for sidebars into a Space change. The desktop slides or rubber-bands while the app's
/// sidebar toggles, which is the jerk people feel.
///
/// The WindowServer delivers that swipe to the Dock as private "dock control" events (type 30)
/// with a companion gesture event (type 29). A session event tap sees them before the Dock
/// does, and dropping them stops the Space change. Other tools that take over this swipe
/// (iss, InstantSpaceSwitcher) work the same way. We only ever drop a whole swipe, decided on
/// its first event, so the Dock never sees half a gesture and can't get stuck mid-transition.
/// Vertical swipes (Mission Control, App Exposé) always pass.
///
/// The same tap also keeps the system's 2-finger pinch (magnify) from the front app when EMG
/// uses that pinch there. Otherwise Safari, for one, zooms or opens Tab Overview on the same
/// pinch that closes or opens a tab.
final class DockSwipeGuard {
    /// Undocumented CGEvent fields and values, as used by the Dock's gesture events.
    enum Field {
        static let hidType = CGEventField(rawValue: 110)!
        static let swipeMotion = CGEventField(rawValue: 123)!
        static let phase = CGEventField(rawValue: 132)!
    }
    static let gestureType: UInt32 = 29
    static let dockControlType: UInt32 = 30
    /// kIOHIDEventTypeDockSwipe.
    static let dockSwipeHIDType: Int64 = 23
    /// kIOHIDEventTypeZoom: the system's pinch, which apps receive as magnify events.
    static let zoomHIDType: Int64 = 8
    /// A pinch with no event for this long is over, even if its end never arrived.
    static let pinchStaleAfter: TimeInterval = 0.3
    static let horizontalMotion: Int64 = 1
    /// IOHIDEventPhase bits that end a gesture: ended, cancelled.
    static let endingPhases: Int64 = 0x4 | 0x8
    /// A swipe with no event for this long is over, even if its end never arrived.
    static let staleAfter: TimeInterval = 1.0

    private static let log = Logger(subsystem: "app.evenmoregestures.mac", category: "dockswipe")

    /// Whether the swipe now starting should be kept from the Dock. Called on the main thread.
    var shouldSuppress: () -> Bool = { false }
    /// Whether the system pinch now starting should be kept from the front app. Called on the main thread.
    var shouldSuppressPinch: () -> Bool = { false }
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    /// Logs each Dock swipe event's fields, to check the private constants on a new macOS.
    var verbose = UserDefaults.standard.bool(forKey: "logDockSwipes")

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    /// The decision for the swipe in progress: nil between swipes.
    private var suppressing: Bool?
    private var lastEventTime: TimeInterval = 0
    /// The decision for the swipe that just ended, for its stragglers.
    private var lastDecision = false
    /// The decision for the system pinch in progress: nil between pinches.
    private var suppressingPinch: Bool?
    private var lastPinchTime: TimeInterval = 0

    deinit { stop() }

    var isRunning: Bool { eventTap != nil }

    func start() {
        guard eventTap == nil, AXIsProcessTrusted() else { return }
        let types: UInt64 = (1 << UInt64(Self.gestureType)) | (1 << UInt64(Self.dockControlType))
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: CGEventMask(types), callback: { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            return Unmanaged<DockSwipeGuard>.fromOpaque(context).takeUnretainedValue().handle(type: type, event: event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            Self.log.error("Could not create the Dock swipe event tap")
            return
        }
        eventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    func stop() {
        suppressing = nil; suppressingPinch = nil
        guard let tap = eventTap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        if let source = runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        runLoopSource = nil
        eventTap = nil
    }

    func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // A swipe we were dropping may have reached the Dock while the tap was off; start clean.
            suppressing = nil; suppressingPinch = nil
            if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        if type.rawValue == Self.gestureType, event.getIntegerValueField(Field.hidType) == Self.zoomHIDType {
            return shouldDropPinch(phase: event.getIntegerValueField(Field.phase)) ? nil : Unmanaged.passUnretained(event)
        }
        return shouldDrop(type: type.rawValue, hidType: event.getIntegerValueField(Field.hidType),
                          motion: event.getIntegerValueField(Field.swipeMotion),
                          phase: event.getIntegerValueField(Field.phase)) ? nil : Unmanaged.passUnretained(event)
    }

    /// Decides once per system pinch, on its first event, and holds that decision until the pinch
    /// ends, so an app never sees half a pinch.
    func shouldDropPinch(phase: Int64) -> Bool {
        if verbose { Self.log.info("System pinch phase \(phase, privacy: .public)") }
        let time = now()
        if suppressingPinch != nil, time - lastPinchTime > Self.pinchStaleAfter { suppressingPinch = nil }
        lastPinchTime = time
        let decision = suppressingPinch ?? shouldSuppressPinch()
        if suppressingPinch == nil, decision { Self.log.info("Kept a 2-finger pinch from the front app") }
        suppressingPinch = phase & Self.endingPhases != 0 ? nil : decision
        return decision
    }

    /// Decides once per swipe, on its first event, and holds that decision until the swipe ends,
    /// so a swipe is either the Dock's from start to end or never reaches it.
    func shouldDrop(type: UInt32, hidType: Int64, motion: Int64, phase: Int64) -> Bool {
        guard type == Self.gestureType || type == Self.dockControlType, hidType == Self.dockSwipeHIDType else { return false }
        if verbose { Self.log.info("Dock swipe type \(type, privacy: .public) motion \(motion, privacy: .public) phase \(phase, privacy: .public)") }
        let time = now(), previous = lastEventTime
        if suppressing != nil, time - previous > Self.staleAfter { suppressing = nil }
        lastEventTime = time
        let ending = phase & Self.endingPhases != 0
        let decision: Bool
        if let suppressing { decision = suppressing }
        else if ending {
            // A straggler from the swipe that just ended (its companion gesture event can trail
            // the dock control end). Treat it like that swipe, and don't start a new one.
            return time - previous <= 0.2 ? lastDecision : false
        } else {
            decision = motion == Self.horizontalMotion && shouldSuppress()
            suppressing = decision
            if decision { Self.log.info("Kept a 4-finger swipe from switching Spaces") }
        }
        // The Dock pairs each dock control event with a gesture event; the swipe ends on the
        // dock control event's end phase.
        if type == Self.dockControlType, ending { suppressing = nil }
        lastDecision = decision
        return decision
    }
}
