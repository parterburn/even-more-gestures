import AppKit
import OSLog
import Combine
import IOKit
import GestureKit
import TouchBridge

enum ThreeFingerClickAction: String, CaseIterable {
    case middleClick, optionClick
    var title: String { self == .middleClick ? "Middle click" : "Option-click" }
}

final class ThreeFingerContactState {
    /// Finger travel (normalized trackpad units) after which a three-finger touch counts as a
    /// drag rather than a resting press. macOS three-finger drag only presses the button once
    /// the fingers move, while a physical click lands with the fingers still.
    static let dragTravel = 0.008
    private struct Touch {
        var ids: (Int32, Int32, Int32)
        var start: ((Double, Double), (Double, Double), (Double, Double))
        var moved = false
    }
    private let lock = NSLock()
    private var touches: [UInt: Touch] = [:]
    /// Count-only update, for callers without positions; such a touch never counts as moved.
    func update(device: UInt, count: Int) {
        lock.lock(); defer { lock.unlock() }
        if count == 3 {
            if touches[device] == nil { touches[device] = Touch(ids: (0, 0, 0), start: ((0, 0), (0, 0), (0, 0))) }
        } else { touches.removeValue(forKey: device) }
    }
    func update(device: UInt, contacts: UnsafeBufferPointer<TouchContact>, valid: Bool) {
        lock.lock(); defer { lock.unlock() }
        guard valid, contacts.count == 3 else { touches.removeValue(forKey: device); return }
        let a = contacts[0], b = contacts[1], c = contacts[2]
        func start(_ id: Int32, in touch: Touch) -> (Double, Double)? {
            if touch.ids.0 == id { return touch.start.0 }
            if touch.ids.1 == id { return touch.start.1 }
            if touch.ids.2 == id { return touch.start.2 }
            return nil
        }
        if var touch = touches[device], let sa = start(a.id, in: touch), let sb = start(b.id, in: touch), let sc = start(c.id, in: touch) {
            if !touch.moved {
                let travel = max(hypot(a.x - sa.0, a.y - sa.1), hypot(b.x - sb.0, b.y - sb.1), hypot(c.x - sc.0, c.y - sc.1))
                if travel >= Self.dragTravel { touch.moved = true; touches[device] = touch }
            }
        } else {
            // A new set of three fingers starts measuring from where they are now.
            touches[device] = Touch(ids: (a.id, b.id, c.id), start: ((a.x, a.y), (b.x, b.y), (c.x, c.y)))
        }
    }
    func reset() { lock.lock(); touches.removeAll(); lock.unlock() }
    func hasThreeFingerContacts() -> Bool { lock.lock(); defer { lock.unlock() }; return !touches.isEmpty }
    /// True when any current three-finger touch has slid since it landed.
    func threeFingersHaveMoved() -> Bool { lock.lock(); defer { lock.unlock() }; return touches.values.contains { $0.moved } }
}

/// How many fingers are on each trackpad, for code outside the touch thread.
final class FingerCountState {
    private struct Touch { var count = 0; var sawFour = false; var lastFour: TimeInterval = 0 }
    /// A Dock swipe can start a moment after a quick flick's first or last finger has moved on.
    static let recentFour: TimeInterval = 0.25
    private let lock = NSLock()
    private var touches: [UInt: Touch] = [:]
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    func update(device: UInt, count: Int) {
        lock.lock(); defer { lock.unlock() }
        var touch = touches[device] ?? Touch()
        touch.count = count
        if count == 4 { touch.sawFour = true; touch.lastFour = now() }
        if count == 0 { touch.sawFour = false }
        touches[device] = touch
    }
    func reset() { lock.lock(); touches.removeAll(); lock.unlock() }
    /// A four-finger touch is under way: four fingers are down, or were during this touch (one
    /// may have lifted early or a thumb landed), or were a moment ago.
    func fourFingersDown() -> Bool {
        lock.lock(); defer { lock.unlock() }
        let time = now()
        return touches.values.contains { ($0.count >= 3 && $0.sawFour) || time - $0.lastFour <= Self.recentFour }
    }
    /// Current finger counts, for diagnostics.
    func describe() -> String { lock.lock(); defer { lock.unlock() }; return touches.values.map { "\($0.count)\($0.sawFour ? "*" : "")" }.joined(separator: ",") }
}

final class FrameProcessor {
    private var engines: [UInt: GestureEngine] = [:]
    private var tapRecognizers: [UInt: ThreeFingerTapRecognizer] = [:]
    private var sidebarTapRecognizers: [UInt: FourFingerTapRecognizer] = [:]
    private var lastGeneration: UInt64 = 0
    private var down = Set<UInt>()
    private var blocked = Set<UInt>()
    private let threeFingerContacts: ThreeFingerContactState
    var deliver: ((GestureEvent, UInt64) -> Void)?
    var deliverTap: ((UInt64) -> Void)?
    var deliverSidebarTap: ((TapSide, UInt64) -> Void)?
    let fingerCount = FingerCountState()
    init(threeFingerContacts: ThreeFingerContactState) { self.threeFingerContacts = threeFingerContacts }
    /// Peak rotation per session, so the hold-to-repeat threshold can be tuned against real hands:
    /// log stream --level info --predicate 'subsystem == "app.evenmoregestures.mac" AND category == "rotation"'
    private static let rotationLog = Logger(subsystem: "app.evenmoregestures.mac", category: "rotation")
    /// Four-finger swipe diagnostics, on with: defaults write app.evenmoregestures.mac logDockSwipes -bool YES
    static let swipeLog = Logger(subsystem: "app.evenmoregestures.mac", category: "dockswipe")
    static let tracing = UserDefaults.standard.bool(forKey: "logDockSwipes")
    func process(device: UInt, contacts: UnsafePointer<EMGContact>?, count: Int32, timestamp: Double, generation: UInt64, rotation: Double, pinchFingers: Int32, continuous: Bool = true) {
        if generation != lastGeneration {
            if Self.tracing, !down.isEmpty { Self.swipeLog.info("Touch reset while fingers down; ignoring them until they lift") }
            blocked.formUnion(down)
            engines.removeAll(keepingCapacity: true); tapRecognizers.removeAll(keepingCapacity: true); sidebarTapRecognizers.removeAll(keepingCapacity: true); threeFingerContacts.reset(); lastGeneration = generation
        }
        // Five or more contacts arrive as five; only four counts as a four-finger touch.
        fingerCount.update(device: device, count: Int(count))
        if count == 0 { down.remove(device); blocked.remove(device) }
        else { down.insert(device) }
        guard !blocked.contains(device) else { return }
        let engine: GestureEngine
        if let existing = engines[device] { engine = existing }
        else {
            engine = GestureEngine(configuration: .init(rotationStepDegrees: rotation, pinchFingerCount: Int(pinchFingers), continuousRotation: continuous))
            if Self.tracing { engine.trace = { Self.swipeLog.info("Engine: \($0, privacy: .public)") } }
            engines[device] = engine
        }
        let events = withUnsafeTemporaryAllocation(of: TouchContact.self, capacity: 5) { buffer -> [GestureEvent] in
            let n = min(5, max(0, Int(count)))
            var validContacts = true
            for i in 0..<n {
                let point = contacts![i]
                if !point.x.isFinite || !point.y.isFinite || !(0...1).contains(point.x) || !(0...1).contains(point.y) {
                    validContacts = false
                }
                for j in 0..<i where contacts![j].id == point.id { validContacts = false }
                buffer.initializeElement(at: i, to: TouchContact(id: point.id, x: point.x, y: point.y))
            }
            defer { buffer.baseAddress?.deinitialize(count: n) }
            let points = UnsafeBufferPointer(start: buffer.baseAddress, count: n)
            threeFingerContacts.update(device: device, contacts: points, valid: validContacts)
            let tapRecognizer: ThreeFingerTapRecognizer
            if let existing = tapRecognizers[device] { tapRecognizer = existing }
            else { tapRecognizer = ThreeFingerTapRecognizer(); tapRecognizers[device] = tapRecognizer }
            let sidebarTapRecognizer: FourFingerTapRecognizer
            if let existing = sidebarTapRecognizers[device] { sidebarTapRecognizer = existing }
            else { sidebarTapRecognizer = FourFingerTapRecognizer(); sidebarTapRecognizers[device] = sidebarTapRecognizer }
            let tapped = tapRecognizer.process(contacts: points, timestamp: timestamp)
            let sidebarTap = sidebarTapRecognizer.process(contacts: points, timestamp: timestamp)
            let events = engine.process(contacts: points, timestamp: timestamp)
            if !events.isEmpty { tapRecognizer.cancel(); sidebarTapRecognizer.cancel() }
            if tapped && events.isEmpty { deliverTap?(generation) }
            if let sidebarTap, events.isEmpty {
                if Self.tracing { Self.swipeLog.info("4-finger tap \(sidebarTap.rawValue, privacy: .public)") }
                deliverSidebarTap?(sidebarTap, generation)
            }
            return events
        }
        if count == 0, continuous, let peak = engine.lastRotationPeakDegrees {
            Self.rotationLog.info("Rotation peak \(Int(peak.rounded()), privacy: .public)°")
        }
        for event in events { deliver?(event, generation) }
    }
}
@MainActor final class TouchInputController: ObservableObject {
    @Published private(set) var status = "Accessibility permission needed"
    @Published private(set) var deviceCount = 0
    @Published private(set) var isRunning = false
    var onGesture: ((GestureEvent) -> Void)?
    var onThreeFingerTap: (() -> Void)?
    /// A 4-finger tap on the left or right half of the trackpad.
    var onSidebarTap: ((TapSide) -> Void)?
    /// A physical 3-finger press landed. The in-app demo handles it here, because a 3-finger
    /// press never reaches its link as a click.
    var onThreeFingerClick: (() -> Void)?
    var shouldHandleClick: () -> Bool = { !NSApp.isActive && AXIsProcessTrusted() } {
        didSet { clickController.shouldHandle = shouldHandleClick }
    }
    private var rotation = 30.0
    private var pinchFingers: Int32 = 3
    private var continuous = true
    private let threeFingerContacts = ThreeFingerContactState()
    private lazy var processor = FrameProcessor(threeFingerContacts: threeFingerContacts)
    private lazy var clickController = ThreeFingerClickController(threeFingerContacts: threeFingerContacts)
    private var threeFingerClickEnabled = false
    private var threeFingerTapEnabled = false
    private var threeFingerClickAction: ThreeFingerClickAction = .middleClick
    private var observers: [NSObjectProtocol] = []
    private var port: IONotificationPortRef?
    private var added: io_iterator_t = 0
    private var removed: io_iterator_t = 0
    private var reconnect: DispatchWorkItem?
    private var suspended = false
    init() {
        clickController.shouldHandle = { [weak self] in self?.shouldHandleClick() ?? false }
        clickController.onPhysicalClick = { [weak self] in
            MainActor.assumeIsolated { self?.resetGestureSessions(); self?.onThreeFingerClick?() }
        }
        processor.deliver = { [weak self] event, generation in
            DispatchQueue.main.async {
                guard EMGGeneration() == generation, let self, self.isRunning else { return }
                self.onGesture?(event)
            }
        }
        processor.deliverSidebarTap = { [weak self] side, generation in
            DispatchQueue.main.async {
                guard EMGGeneration() == generation, let self, self.isRunning else { return }
                self.onSidebarTap?(side)
            }
        }
        processor.deliverTap = { [weak self] generation in
            DispatchQueue.main.async {
                guard EMGGeneration() == generation, let self, self.isRunning else { return }
                self.onThreeFingerTap?()
            }
        }
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleReconnect() }
        })
        observers.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        })
        port = IONotificationPortCreate(kIOMainPortDefault)
        if let port {
            IONotificationPortSetDispatchQueue(port, .main)
            let context = Unmanaged.passUnretained(self).toOpaque()
            for kind in [kIOFirstMatchNotification, kIOTerminatedNotification] {
                var iterator: io_iterator_t = 0
                IOServiceAddMatchingNotification(port, kind, IOServiceMatching("AppleMultitouchDevice"), { context, iterator in
                    while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
                    guard let context else { return }
                    DispatchQueue.main.async {
                        Unmanaged<TouchInputController>.fromOpaque(context).takeUnretainedValue().scheduleReconnect()
                    }
                }, context, &iterator)
                while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
                if kind == kIOFirstMatchNotification { added = iterator } else { removed = iterator }
            }
        }
    }
    /// `withoutPermission` is for the in-app demo only: reading touches needs no permission,
    /// and every action on another app still checks Accessibility.
    func start(withoutPermission: Bool = false) {
        guard !suspended else { return }
        guard withoutPermission || AXIsProcessTrusted() else { stop(); status = "Accessibility permission needed"; return }
        clickController.stop()
        threeFingerContacts.reset()
        EMGReset(rotation, pinchFingers, continuous)
        let count = EMGStart({ device, contacts, count, time, generation, rotation, pinchFingers, continuous, context in
            guard let context else { return }
            Unmanaged<FrameProcessor>.fromOpaque(context).takeUnretainedValue().process(device: device, contacts: contacts, count: count, timestamp: time, generation: generation, rotation: rotation, pinchFingers: pinchFingers, continuous: continuous)
        }, Unmanaged.passUnretained(processor).toOpaque())
        deviceCount = max(0, Int(count)); isRunning = count > 0
        status = String(cString: EMGError())
        updateClickMonitoring()
    }
    /// Three fingers are on the trackpad now. The demo uses it to tell a 3-finger click from a plain one.
    func threeFingersDown() -> Bool { threeFingerContacts.hasThreeFingerContacts() }
    /// Four fingers are on a trackpad now, so a Dock swipe starting now is a 4-finger swipe.
    func fourFingersDown() -> Bool { isRunning && processor.fingerCount.fourFingersDown() }
    func fingerCountDescription() -> String { "\(isRunning ? "" : "stopped ")\(processor.fingerCount.describe())" }
    /// A physical 3-finger press in the last second. The demo uses it to ignore the plain click
    /// that the same press may also deliver to its link.
    func threeFingerPressedRecently() -> Bool { Date().timeIntervalSince(clickController.lastThreeFingerPress) < 1 }
    func stop() { clickController.stop(); EMGStop(); threeFingerContacts.reset(); processor.fingerCount.reset(); isRunning = false; deviceCount = 0 }
    func suspend() { suspended = true; reconnect?.cancel(); stop() }
    func resume() { suspended = false; start() }
    func resetGestureSessions() { EMGReset(rotation, pinchFingers, continuous); threeFingerContacts.reset() }
    func setRotationStep(_ degrees: Double) { rotation = degrees; resetGestureSessions() }
    func setContinuousRotation(_ enabled: Bool) { continuous = enabled; resetGestureSessions() }
    func setPinchFingers(_ count: Int) { pinchFingers = count == 2 ? 2 : 3; resetGestureSessions() }
    func setThreeFingerClick(enabled: Bool, action: ThreeFingerClickAction) {
        threeFingerClickEnabled = enabled
        threeFingerClickAction = action
        clickController.action = action
        clickController.remapEnabled = enabled
        updateClickMonitoring()
    }
    func setThreeFingerTap(enabled: Bool) {
        threeFingerTapEnabled = enabled
        resetGestureSessions()
        updateClickMonitoring()
    }
    private func updateClickMonitoring() {
        // Even tap-only mode must observe physical clicks so they cannot also fire a tap.
        if isRunning && (threeFingerClickEnabled || threeFingerTapEnabled) { clickController.start() }
        else { clickController.stop() }
    }
    @discardableResult func performThreeFingerTap() -> Bool { clickController.perform(action: threeFingerClickAction) }
    func scheduleReconnect() {
        guard !suspended else { return }
        reconnect?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.start() }
        reconnect = item; DispatchQueue.main.asyncAfter(deadline: .now()+0.8, execute: item)
    }
}

final class ThreeFingerClickController {
    private static let syntheticEventMarker: Int64 = 0x454D47
    var action: ThreeFingerClickAction = .middleClick
    var remapEnabled = true
    var shouldHandle: () -> Bool = { !NSApp.isActive && AXIsProcessTrusted() }
    var onPhysicalClick: (() -> Void)?
    /// When the last physical 3-finger press landed.
    private(set) var lastThreeFingerPress = Date.distantPast
    var cursorLocation: () -> CGPoint? = { CGEvent(source: nil)?.location }
    var postEvent: (CGEvent) -> Void = { $0.post(tap: .cghidEventTap) }
    var isSystemThreeFingerDragEnabled: () -> Bool = ThreeFingerClickController.systemThreeFingerDragEnabled
    private let threeFingerContacts: ThreeFingerContactState
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private struct PendingClick {
        let action: ThreeFingerClickAction
        var location: CGPoint
        let flags: CGEventFlags
        let clickCount: Int64
    }
    private var pending: PendingClick?
    init(threeFingerContacts: ThreeFingerContactState) { self.threeFingerContacts = threeFingerContacts }
    deinit { stop() }

    func start() {
        guard eventTap == nil, AXIsProcessTrusted() else { return }
        let types = (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.leftMouseUp.rawValue) | (1 << CGEventType.leftMouseDragged.rawValue)
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: CGEventMask(types), callback: { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            return Unmanaged<ThreeFingerClickController>.fromOpaque(context).takeUnretainedValue().handle(type: type, event: event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        eventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    func stop() {
        if let pending {
            post(action: pending.action, type: pending.action == .middleClick ? .otherMouseUp : .leftMouseUp,
                 location: pending.location, flags: pending.flags, clickCount: pending.clickCount)
            self.pending = nil
        }
        guard let tap = eventTap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        if let source = runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        runLoopSource = nil
        eventTap = nil
    }

    @discardableResult func perform(action: ThreeFingerClickAction) -> Bool {
        guard shouldHandle(), pending == nil, let location = cursorLocation() else { return false }
        guard post(action: action, type: action == .middleClick ? .otherMouseDown : .leftMouseDown, location: location) else { return false }
        return post(action: action, type: action == .middleClick ? .otherMouseUp : .leftMouseUp, location: location)
    }

    func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        if event.getIntegerValueField(.eventSourceUserData) == Self.syntheticEventMarker {
            return Unmanaged.passUnretained(event)
        }
        switch type {
        case .leftMouseDown:
            guard threeFingerContacts.hasThreeFingerContacts() else { return Unmanaged.passUnretained(event) }
            // With macOS three-finger drag on, sliding three fingers makes the system press the
            // left button itself to select text or move things. That is not a click: leave it alone.
            // Read this before onPhysicalClick, which clears the contact state.
            let isSystemDrag = threeFingerContacts.threeFingersHaveMoved() && isSystemThreeFingerDragEnabled()
            // A system drag press must not reset gesture sessions: it lands mid-pinch whenever three
            // fingers move, so resetting there made a 3-finger pinch or spread impossible.
            if isSystemDrag { return Unmanaged.passUnretained(event) }
            // Reset the touch generation before routing a real click, including when click remapping
            // is off, so a click can never also fire a tap or pinch.
            lastThreeFingerPress = Date()
            onPhysicalClick?()
            guard remapEnabled, shouldHandle(),
                  post(action: action, type: action == .middleClick ? .otherMouseDown : .leftMouseDown,
                       location: event.location, flags: event.flags, clickCount: event.getIntegerValueField(.mouseEventClickState)) else {
                return Unmanaged.passUnretained(event)
            }
            pending = PendingClick(action: action, location: event.location, flags: event.flags, clickCount: event.getIntegerValueField(.mouseEventClickState))
            return nil
        case .leftMouseDragged:
            guard var pending else { return Unmanaged.passUnretained(event) }
            pending.location = event.location
            self.pending = pending
            post(action: pending.action, type: pending.action == .middleClick ? .otherMouseDragged : .leftMouseDragged,
                 location: event.location, flags: pending.flags, clickCount: pending.clickCount)
            return nil
        case .leftMouseUp:
            guard let pending else { return Unmanaged.passUnretained(event) }
            self.pending = nil
            post(action: pending.action, type: pending.action == .middleClick ? .otherMouseUp : .leftMouseUp,
                 location: event.location, flags: pending.flags, clickCount: pending.clickCount)
            return nil
        default:
            return Unmanaged.passUnretained(event)
        }
    }

    /// Whether macOS three-finger drag is on. Re-reads the stored settings each time, because
    /// this process keeps a cached copy of another app's preferences and the person may turn
    /// the setting on or off while the app runs. The trackpad domains hold the setting on the
    /// built-in and Bluetooth trackpads; the per-host global key mirrors it on current macOS.
    static func systemThreeFingerDragEnabled() -> Bool {
        let domains = ["com.apple.AppleMultitouchTrackpad", "com.apple.driver.AppleBluetoothMultitouch.trackpad"]
        for domain in domains {
            CFPreferencesAppSynchronize(domain as CFString)
            if (CFPreferencesCopyAppValue("TrackpadThreeFingerDrag" as CFString, domain as CFString) as? Bool) == true { return true }
        }
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        let global = CFPreferencesCopyValue("com.apple.trackpad.threeFingerDragGesture" as CFString, kCFPreferencesAnyApplication,
                                            kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        return (global as? Bool) == true || (global as? Int).map { $0 != 0 } == true
    }

    @discardableResult private func post(action: ThreeFingerClickAction, type: CGEventType, location: CGPoint, flags: CGEventFlags = [], clickCount: Int64 = 1) -> Bool {
        guard let source = CGEventSource(stateID: .privateState) else { return false }
        let button: CGMouseButton = action == .middleClick ? .center : .left
        guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: location, mouseButton: button) else { return false }
        event.flags = flags
        if action == .optionClick { event.flags.insert(.maskAlternate) }
        event.setIntegerValueField(.mouseEventClickState, value: clickCount)
        event.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventMarker)
        postEvent(event)
        return true
    }
}
