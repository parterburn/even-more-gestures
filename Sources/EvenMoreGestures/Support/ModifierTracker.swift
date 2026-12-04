import AppKit

/// Which modifier keys the person is physically holding.
///
/// macOS's own modifier state can't answer this. A shortcut EMG posts at the HID level carries
/// its modifiers as flags, and the system then reports ⌘ or ⇧ as down (in both the flags state
/// and the per-key state) until some later real input clears it, sometimes seconds later.
/// Gestures stand down while a modifier is held, so that skipped the swipes right after a
/// sidebar toggle. This watches real modifier key presses instead, skipping EMG's own events.
final class ModifierTracker {
    /// Marks events EMG posts, so trackers and taps can tell them from real input.
    static let syntheticEventMarker: Int64 = 0x454D47
    /// Device-dependent (left/right) modifier bits in CGEventFlags, by key code.
    static let keyMasks: [Int64: UInt64] = [
        55: 0x08, 54: 0x10,        // left, right ⌘
        56: 0x02, 60: 0x04,        // left, right ⇧
        58: 0x20, 61: 0x40,        // left, right ⌥
        59: 0x01, 62: 0x2000       // left, right ⌃
    ]
    private let lock = NSLock()
    private var held = Set<Int64>()
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    /// Whether a key is down per the system, used to drop a key whose release we missed.
    var systemKeyDown: (CGKeyCode) -> Bool = { CGEventSource.keyState(.hidSystemState, key: $0) }

    deinit { stop() }

    func start() {
        guard eventTap == nil, AXIsProcessTrusted() else { return }
        let types = CGEventMask(1 << CGEventType.flagsChanged.rawValue)
        // An active tap that passes everything through: a listen-only keyboard tap would need
        // the separate Input Monitoring permission, while this one runs on Accessibility.
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .defaultTap,
                                          eventsOfInterest: types, callback: { _, type, event, context in
            if let context { Unmanaged<ModifierTracker>.fromOpaque(context).takeUnretainedValue().handle(type: type, event: event) }
            return Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        eventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    func stop() {
        lock.lock(); held.removeAll(); lock.unlock()
        guard let tap = eventTap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        if let source = runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        runLoopSource = nil
        eventTap = nil
    }

    var isRunning: Bool { eventTap != nil }

    func handle(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lock.lock(); held.removeAll(); lock.unlock()
            if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: true) }
            return
        }
        guard type == .flagsChanged, event.getIntegerValueField(.eventSourceUserData) != Self.syntheticEventMarker else { return }
        update(keyCode: event.getIntegerValueField(.keyboardEventKeycode), flags: event.flags.rawValue)
    }

    func update(keyCode: Int64, flags: UInt64) {
        guard let mask = Self.keyMasks[keyCode] else { return }
        lock.lock(); defer { lock.unlock() }
        if flags & mask != 0 { held.insert(keyCode) } else { held.remove(keyCode) }
    }

    /// True while the person holds ⌘, ⇧, ⌥ or ⌃. A key counts only if we saw it pressed and the
    /// system still has it down, so a release we missed (the tap was off) can't stick.
    func anyHeld() -> Bool {
        lock.lock(); defer { lock.unlock() }
        dropMissedReleases()
        return !held.isEmpty
    }

    /// The modifier flags the person is holding: which keys make a 4-finger swipe a sidebar
    /// swipe, and what to restore in the system state after a post. Same rule as `anyHeld`.
    func heldFlags() -> CGEventFlags {
        lock.lock(); defer { lock.unlock() }
        dropMissedReleases()
        var flags: CGEventFlags = []
        for key in held {
            switch key {
            case 55, 54: flags.insert(.maskCommand)
            case 56, 60: flags.insert(.maskShift)
            case 58, 61: flags.insert(.maskAlternate)
            default: flags.insert(.maskControl)
            }
        }
        return flags
    }

    /// Call with the lock held.
    private func dropMissedReleases() { held = held.filter { systemKeyDown(CGKeyCode($0)) } }
}
