import SwiftUI
import AppKit
import Combine
import ServiceManagement
import GestureKit
import GestureCore
import AppLogic
import TouchBridge

struct InstalledApp: Identifiable {
    let id: String
    let name: String
    let url: URL
    let isCustom: Bool
    /// From the app's LSApplicationCategoryType, like "Developer Tools"; "Other" when it has none.
    let category: String
    var icon: NSImage { NSWorkspace.shared.icon(forFile: url.path) }
    static func category(at url: URL) -> String {
        guard let type = Bundle(url: url)?.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String,
              type.hasPrefix("public.app-category.") else { return "Other" }
        let key = String(type.dropFirst("public.app-category.".count))
        if key.hasSuffix("games") { return "Games" }
        let names = ["developer-tools": "Developer Tools", "social-networking": "Social", "graphics-design": "Design",
                     "photography": "Photo & Video", "video": "Photo & Video", "music": "Music", "productivity": "Productivity",
                     "utilities": "Utilities", "business": "Business", "education": "Education", "entertainment": "Entertainment",
                     "finance": "Finance", "news": "News", "reference": "Reference", "lifestyle": "Lifestyle",
                     "healthcare-fitness": "Health & Fitness", "medical": "Health & Fitness", "travel": "Travel",
                     "weather": "Weather", "sports": "Sports"]
        return names[key] ?? key.split(separator: "-").map { $0.capitalized }.joined(separator: " ")
    }
}
@MainActor final class AppModel: ObservableObject {
    let store = PresetStore()
    let input = TouchInputController()
    let executor = ActionExecutor()
    let dockSwipeGuard = DockSwipeGuard()
    let modifiers = ModifierTracker()
    @Published var settingsVisible = false
    @Published var permission = AXIsProcessTrusted()
    @Published var conflicts: [String] = []
    @Published var apps: [InstalledApp] = []
    @Published var paused = false
    @Published var pauseRemaining: TimeInterval?
    @Published var lastApp: NSRunningApplication?
    @Published var lastEvent = "No gesture yet"
    /// Bumped by a horizontal 4-finger swipe while Settings is in front, so an open app's gestures go back to the grid.
    @Published var settingsBackRequest = 0
    @Published var showOnboarding: Bool
    /// The demo is open. Touch input runs for it even without Accessibility, since reading the
    /// trackpad doesn't need it; only acting on other apps does, and `handle` still checks that.
    @Published var practice = false { didSet { if practice != oldValue { updatePracticeInput() } } }
    @Published var practiceTabs = ["Tab 1", "Tab 2", "Tab 3"]
    @Published var practiceIndex = 0
    @Published var practiceClosed: String?
    @Published var practiceLeftSidebar = false
    @Published var practiceRightSidebar = false
    /// The pointer is over the demo's link, so a 3-finger tap has something to middle-click.
    var practiceLinkHovered = false
    private var practiceLinkOpenedAt = Date.distantPast
    private var practiceTabNumber = 3
    /// The demo's tab bar fits this many; more would squeeze the names.
    static let practiceTabLimit = 6
    private func nextPracticeTab(_ name: String) -> String? {
        guard practiceTabs.count < Self.practiceTabLimit else { lastEvent = "The demo holds up to \(Self.practiceTabLimit) tabs. Pinch to close one."; return nil }
        practiceTabNumber += 1
        return "\(name) \(practiceTabNumber)"
    }
    @Published var issue: String?
    @Published var rotateEnabled: Bool { didSet { save(rotateEnabled, "rotate"); input.resetGestureSessions() } }
    @Published var pinchEnabled: Bool { didSet { save(pinchEnabled, "pinch"); input.resetGestureSessions() } }
    @Published var leftEnabled: Bool { didSet { save(leftEnabled, "left"); input.resetGestureSessions() } }
    @Published var rightEnabled: Bool { didSet { save(rightEnabled, "right"); input.resetGestureSessions() } }
    /// Settings shows one 4-finger swipe toggle; it drives both directions together.
    var swipeEnabled: Bool {
        get { leftEnabled || rightEnabled }
        set { if leftEnabled != newValue { leftEnabled = newValue }; if rightEnabled != newValue { rightEnabled = newValue } }
    }
    @Published var undoEnabled: Bool { didSet { save(undoEnabled, "undo"); undo.clear() } }
    @Published var pinchFingerCount: Int { didSet { UserDefaults.standard.set(pinchFingerCount, forKey: "pinchFingers"); input.setPinchFingers(pinchFingerCount) } }
    @Published var threeFingerClick: Bool { didSet { save(threeFingerClick, "threeFingerClick"); input.setThreeFingerClick(enabled: threeFingerClick, action: .middleClick); input.setThreeFingerTap(enabled: threeFingerTapActive) } }
    /// Tap is an option of 3-finger middle click: it only works while middle click is on.
    @Published var threeFingerTap: Bool { didSet { save(threeFingerTap, "threeFingerTap"); input.setThreeFingerTap(enabled: threeFingerTapActive) } }
    var threeFingerTapActive: Bool { threeFingerClick && threeFingerTap }
    @Published var haptics: Bool { didSet { save(haptics, "haptics") } }
    @Published var invert: Bool { didSet { save(invert, "invert"); input.resetGestureSessions() } }
    /// Off (default): a 4-finger sideways swipe toggles sidebars, and in apps with a sidebar
    /// gesture it no longer switches Spaces. On: sidebars toggle with a 4-finger tap on the left
    /// or right half of the trackpad, and every swipe stays with macOS. Invert doesn't apply.
    @Published var tapSidebars: Bool { didSet { save(tapSidebars, "tapSidebars"); input.resetGestureSessions() } }
    @Published var showHUD: Bool { didSet { save(showHUD, "hud") } }
    @Published var showMenuIcon: Bool { didSet { save(showMenuIcon, "menuIcon"); onMenuVisibility?(showMenuIcon) } }
    @Published var continuousTabbing: Bool { didSet { save(continuousTabbing, "continuousTabbing"); input.setContinuousRotation(continuousTabbing) } }
    @Published var rotationStep: Double { didSet { UserDefaults.standard.set(rotationStep, forKey: "rotationStep"); input.setRotationStep(rotationStep) } }
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    /// An import waiting for the person to confirm or cancel. Nothing is applied until they do.
    @Published var importReview: ImportReview?
    /// What settings looked like before the last confirmed import, while it can still be undone.
    @Published var importUndo: ConfigSnapshot?
    @Published var configNotice: String?
    var onMenuVisibility: ((Bool) -> Void)?
    var onStatusChange: (() -> Void)?
    /// Shows the "Spread to reopen" hint over the app (by pid) that just closed a tab.
    var onReopenHint: ((Int32) -> Void)?
    /// Shows the "Hold ⌘ to switch Spaces" tip over the app (by pid).
    var onSpacesHint: ((Int32) -> Void)?
    /// In a full-screen app a 4-finger swipe is the usual way out, so the first few times EMG
    /// keeps one from switching Spaces there, say how to switch anyway.
    private var spacesHint = LimitedHint(maximumShows: 3,
                                         load: { UserDefaults.standard.integer(forKey: "spacesHintShown") },
                                         store: { UserDefaults.standard.set($0, forKey: "spacesHintShown") })
    var onCheckForUpdates: (() -> Void)?
    private var undo = UndoWindow()
    private var pause = PauseState()
    private var pauseResume: DispatchWorkItem?
    private var permissionPoller: AnyCancellable?
    private var pauseCountdown: AnyCancellable?
    private var observations: [NSObjectProtocol] = []
    private var subscriptions = Set<AnyCancellable>()
    private var sidebar: (action: GestureAction, plan: ActionPlan, pid: pid_t, time: Date)?
    private var practiceUndo = UndoWindow()
    private var routeGeneration = 0
    private var lastSpaceChange = Date.distantPast
    init() {
        let defaults = UserDefaults.standard
        // Keep in step with GestureConfig.factoryDefaults, which the AI prompt uses for "reset to defaults".
        defaults.register(defaults: ["rotate":true,"pinch":true,"left":true,"right":true,"undo":true,"threeFingerClick":true,"threeFingerTap":true,"haptics":true,"hud":true,"menuIcon":true,"rotationStep":35.0,"continuousTabbing":true,"pinchFingers":2,"tapSidebars":false])
        rotateEnabled = defaults.bool(forKey: "rotate"); pinchEnabled = defaults.bool(forKey: "pinch")
        // Left and right swipes used to be separate toggles. Keep them in step: on if either was.
        let swipe = defaults.bool(forKey: "left") || defaults.bool(forKey: "right")
        leftEnabled = swipe; rightEnabled = swipe
        defaults.set(swipe, forKey: "left"); defaults.set(swipe, forKey: "right")
        undoEnabled = defaults.bool(forKey: "undo"); haptics = defaults.bool(forKey: "haptics")
        pinchFingerCount = defaults.integer(forKey: "pinchFingers") == 2 ? 2 : 3
        threeFingerClick = defaults.bool(forKey: "threeFingerClick")
        threeFingerTap = defaults.bool(forKey: "threeFingerTap")
        // 0.2.33 and earlier offered Option-click here. Three fingers now always middle-click.
        defaults.removeObject(forKey: "threeFingerClickAction")
        invert = defaults.bool(forKey: "invert"); tapSidebars = defaults.bool(forKey: "tapSidebars"); showHUD = defaults.bool(forKey: "hud")
        showMenuIcon = defaults.bool(forKey: "menuIcon"); rotationStep = defaults.double(forKey: "rotationStep")
        continuousTabbing = defaults.bool(forKey: "continuousTabbing")
        showOnboarding = !defaults.bool(forKey: "onboarded")
        lastApp = NSWorkspace.shared.frontmostApplication
        input.onGesture = { [weak self] event in self?.handle(event) }
        input.onThreeFingerTap = { [weak self] in self?.handleThreeFingerTap() }
        input.onSidebarTap = { [weak self] side in self?.handleSidebarTap(side) }
        input.shouldHandleClick = { [weak self] in self?.canHandleExternalInput() ?? false }
        input.onThreeFingerClick = { [weak self] in self?.handleDemoThreeFingerClick() }
        executor.eventMarker = ModifierTracker.syntheticEventMarker
        executor.physicalModifiers = { [modifiers] in modifiers.heldFlags() }
        dockSwipeGuard.shouldSuppress = { [weak self] in
            MainActor.assumeIsolated { self?.shouldKeepSwipeFromDock() ?? false }
        }
        dockSwipeGuard.shouldSuppressPinch = { [weak self] in
            MainActor.assumeIsolated { self?.shouldKeepPinchFromApp() ?? false }
        }
        input.setRotationStep(rotationStep)
        input.setContinuousRotation(continuousTabbing)
        input.setPinchFingers(pinchFingerCount)
        input.setThreeFingerClick(enabled: threeFingerClick, action: .middleClick)
        input.setThreeFingerTap(enabled: threeFingerTapActive)
        store.objectWillChange.sink { [weak self] _ in
            guard let self else { return }
            self.objectWillChange.send(); self.routeGeneration += 1; self.input.resetGestureSessions(); self.executor.invalidate()
        }.store(in: &subscriptions)
        store.$presets.dropFirst().sink { [weak self] _ in
            // @Published emits before assignment; reload after the new presets are installed.
            DispatchQueue.main.async { self?.reloadApps() }
        }.store(in: &subscriptions)
        input.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &subscriptions)
        let center = NSWorkspace.shared.notificationCenter
        observations.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                self.routeGeneration += 1; self.input.resetGestureSessions()
                if app.processIdentifier != ProcessInfo.processInfo.processIdentifier { self.lastApp = app }
            }
        })
        observations.append(center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.revertSidebarIfNeeded() }
        })
        observations.append(center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.executor.invalidate() } })
        refresh()
        if !permission { startPermissionPolling() }
        // "Install updates automatically" also covers the daily gesture-defaults refresh. When it's
        // off, defaults refresh only through Check for Updates.
        Task { [weak self] in if self?.autoInstallUpdates == true { await self?.store.refreshDefaultsIfNeeded() } }
        Timer.publish(every: 86400, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            Task { @MainActor in if self?.autoInstallUpdates == true { await self?.store.refreshDefaultsIfNeeded() } }
        }.store(in: &subscriptions)
    }
    private func save(_ value: Bool, _ key: String) { UserDefaults.standard.set(value, forKey: key) }
    /// A 4-finger sideways swipe is starting. True when it will toggle a sidebar here, so macOS
    /// shouldn't also switch Spaces with it. Where it does nothing, Spaces still switch.
    private func shouldKeepSwipeFromDock() -> Bool {
        let (keep, reason) = dockSwipeDecision()
        // After returning: the event tap is waiting on this answer, and reading windows can be slow.
        if keep, !NSApp.isActive { DispatchQueue.main.async { [weak self] in self?.showSpacesHintIfFullScreen() } }
        if FrameProcessor.tracing {
            let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none"
            FrameProcessor.swipeLog.info("Dock swipe \(keep ? "kept" : "passed", privacy: .public): \(reason, privacy: .public), app \(app, privacy: .public), fingers \(self.input.fingerCountDescription(), privacy: .public)")
        }
        return keep
    }
    private func showSpacesHintIfFullScreen() {
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        let fullScreen = Self.focusedWindowIsFullScreen(pid: app.processIdentifier)
        let show = fullScreen && spacesHint.shouldShow()
        if FrameProcessor.tracing { FrameProcessor.swipeLog.info("Spaces tip: full screen \(fullScreen, privacy: .public), showing \(show, privacy: .public)") }
        guard show else { return }
        onSpacesHint?(app.processIdentifier)
    }
    private static func focusedWindowIsFullScreen(pid: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window, CFGetTypeID(window) == AXUIElementGetTypeID() else { return false }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window as! AXUIElement, "AXFullScreen" as CFString, &value) == .success else { return false }
        return (value as? Bool) ?? false
    }
    private func dockSwipeDecision() -> (Bool, String) {
        guard input.fourFingersDown() else { return (false, "not a 4-finger touch") }
        guard swipeEnabled else { return (false, "swipe off") }
        guard permission, !pause.isPaused() else { return (false, "paused or no permission") }
        guard !modifierKeyHeld() else { return (false, "modifier held") }
        // In Settings a sideways swipe goes back a page, and in the demo it shows the sidebars.
        if NSApp.isActive { return (true, "EMG in front") }
        guard !tapSidebars else { return (false, "sidebars use 4-finger taps") }
        guard let app = NSWorkspace.shared.frontmostApplication, let bundle = app.bundleIdentifier,
              store.isEnabled(bundleIdentifier: bundle) else { return (false, "app off or unknown") }
        let hasSidebar = [GestureAction.toggleLeftSidebar, .toggleRightSidebar].contains {
            isGestureEnabled($0) && store.plan(action: $0, bundleIdentifier: bundle) != nil
        }
        return hasSidebar ? (true, "sidebar gesture") : (false, "no sidebar gesture in this app")
    }
    /// The system's 2-finger pinch is starting. True when EMG uses a 2-finger pinch in the front
    /// app, so the app shouldn't also zoom or open its tab overview. Holding a modifier (⌘ to
    /// zoom) passes the pinch to the app, as EMG stands down then.
    private func shouldKeepPinchFromApp() -> Bool {
        guard pinchEnabled, pinchFingerCount == 2, canHandleExternalInput(),
              let bundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return false }
        return [GestureAction.closeTab, .newTab].contains { store.plan(action: $0, bundleIdentifier: bundle) != nil }
    }
    func refreshPermission() {
        let current = AXIsProcessTrusted()
        if current { dockSwipeGuard.start(); modifiers.start() } else { dockSwipeGuard.stop(); modifiers.stop() }
        guard current != permission else {
            if current { stopPermissionPolling() }
            if current && !paused && !input.isRunning { input.start() }
            return
        }
        permission = current
        if current {
            stopPermissionPolling()
            if !paused { input.start() }
        } else {
            input.stop()
            startPermissionPolling()
        }
        onStatusChange?()
    }
    private func updatePracticeInput() {
        guard !permission else { return }
        if practice && !paused { input.start(withoutPermission: true) } else { input.stop() }
    }
    func refresh() {
        refreshPermission()
        if permission && !paused && !input.isRunning { input.start() }
        reloadApps(); detectConflicts()
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
    func requestPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    func checkForUpdates() {
        onCheckForUpdates?()
        Task { await store.refreshDefaultsIfNeeded(force: true) }
    }
    var autoInstallUpdatesAccess: (get: () -> Bool, set: (Bool) -> Void)?
    var autoInstallUpdates: Bool {
        get { autoInstallUpdatesAccess?.get() ?? false }
        set { objectWillChange.send(); autoInstallUpdatesAccess?.set(newValue) }
    }
    func openInputMonitoring() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!) }
    func setLogin(_ value: Bool) {
        do {
            if value { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            launchAtLogin = SMAppService.mainApp.status == .enabled
            if SMAppService.mainApp.status == .requiresApproval { issue = "Allow Even More Gestures in System Settings → General → Login Items." }
        } catch { issue = "Could not change launch at login: \(error.localizedDescription)" }
    }
    func reloadApps() {
        var found: [InstalledApp] = []
        let names = Dictionary(uniqueKeysWithValues: store.presets.map { ($0.id, $0.name) })
        for bundle in Set(names.keys).union(store.overrides.keys) {
            guard !store.isRemoved(bundleIdentifier: bundle) else { continue }
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { continue }
            found.append(InstalledApp(id: bundle, name: names[bundle] ?? store.overrides[bundle]?.name ?? url.deletingPathExtension().lastPathComponent, url: url, isCustom: names[bundle] == nil, category: InstalledApp.category(at: url)))
        }
        apps = found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
    /// Returns the added app's bundle identifier, or nil if nothing was chosen.
    @discardableResult func addApp() -> String? {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.application]; panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseDirectories = false; panel.allowsMultipleSelection = false; panel.prompt = "Add App"
        guard panel.runModal() == .OK, let url = panel.url, let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return nil }
        store.addApp(bundleIdentifier: id, name: url.deletingPathExtension().lastPathComponent); reloadApps()
        return id
    }
    func removeApp(_ app: InstalledApp) {
        store.removeApp(bundleIdentifier: app.id)
        reloadApps()
    }
    func detectConflicts() {
        let running = NSWorkspace.shared.runningApplications
        conflicts = running.compactMap { app in
            guard let name = app.localizedName, ["BetterTouchTool", "TouchBridge", "Multitouch"].contains(name) else { return nil }
            return "\(name) is running. Overlapping gestures may fire twice."
        }
        if ThreeFingerClickController.systemThreeFingerDragEnabled() {
            conflicts.append("Three-finger drag is enabled. Pinching may also start a drag.")
        }
    }
    func togglePause() { pause.toggle(); updatePause() }
    func pauseForHour() {
        pause.pauseForHour(); updatePause()
        let item = DispatchWorkItem { [weak self] in self?.pause.resume(); self?.updatePause() }
        pauseResume = item; DispatchQueue.main.asyncAfter(deadline: .now()+3600, execute: item)
    }
    private func updatePause() {
        pauseResume?.cancel(); pauseResume = nil; paused = pause.isPaused()
        pauseRemaining = pause.remainingTime()
        if paused {
            input.suspend()
            if pauseRemaining != nil { startPauseCountdown() } else { stopPauseCountdown() }
        } else {
            stopPauseCountdown()
            // Clear suspension even while permission is absent, so granting it can restart input.
            input.resume()
        }
        routeGeneration += 1; undo.clear(); sidebar = nil; input.resetGestureSessions(); onStatusChange?()
    }
    private func refreshPauseCountdown() {
        guard paused else { return }
        if pause.isPaused() { pauseRemaining = pause.remainingTime() }
        else { pause.resume(); updatePause() }
    }
    private func startPermissionPolling() {
        guard permissionPoller == nil else { return }
        permissionPoller = Timer.publish(every: 1, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            self?.refreshPermission()
        }
    }
    private func stopPermissionPolling() { permissionPoller?.cancel(); permissionPoller = nil }
    private func startPauseCountdown() {
        guard pauseCountdown == nil else { return }
        pauseCountdown = Timer.publish(every: 1, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            self?.refreshPauseCountdown()
        }
    }
    private func stopPauseCountdown() { pauseCountdown?.cancel(); pauseCountdown = nil }
    func finishOnboarding() { showOnboarding = false; practice = false; UserDefaults.standard.set(true, forKey: "onboarded") }
    func handle(_ event: GestureEvent) {
        if practice && NSApp.isActive { practiceEvent(event); return }
        // In Settings, a sideways swipe acts like going back a page.
        if NSApp.isActive && (event == .swipeLeft || event == .swipeRight) { settingsBackRequest += 1; return }
        let isSwipe = event == .swipeLeft || event == .swipeRight
        // With tap sidebars, every sideways swipe belongs to macOS.
        if isSwipe && tapSidebars { return }
        guard !modifierKeyHeld(), !pause.isPaused(), permission, !NSApp.isActive,
              let app = NSWorkspace.shared.frontmostApplication, let bundle = app.bundleIdentifier,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier, store.isEnabled(bundleIdentifier: bundle) else {
            if isSwipe, FrameProcessor.tracing { FrameProcessor.swipeLog.info("Swipe not routed (modifier, pause, permission or app off)") }
            return
        }
        if isSwipe, FrameProcessor.tracing { FrameProcessor.swipeLog.info("Swipe \(event.rawValue, privacy: .public) → \(bundle, privacy: .public)") }
        let pid = app.processIdentifier
        let action: GestureAction
        switch event {
        case .rotateClockwise: guard rotateEnabled else { return }; action = .nextTab
        case .rotateCounterclockwise: guard rotateEnabled else { return }; action = .previousTab
        case .pinchIn: guard pinchEnabled else { return }; action = .closeTab
        case .pinchOut:
            guard pinchEnabled else { return }
            action = undoEnabled && undo.shouldReopen(pid: pid) ? .reopenClosedTab : .newTab
        case .swipeLeft:
            guard leftEnabled else { return }; action = invert ? .toggleRightSidebar : .toggleLeftSidebar
        case .swipeRight:
            guard rightEnabled else { return }; action = invert ? .toggleLeftSidebar : .toggleRightSidebar
        }
        perform(action, app: app, bundle: bundle, isSwipe: isSwipe)
    }
    /// A 4-finger tap on one half of the trackpad: toggle that side's sidebar.
    private func handleSidebarTap(_ side: TapSide) {
        if practice && NSApp.isActive {
            guard tapSidebars else { return }
            practiceToggleSidebar(left: side == .left); return
        }
        guard tapSidebars, swipeEnabled, !modifierKeyHeld(), !pause.isPaused(), permission, !NSApp.isActive,
              let app = NSWorkspace.shared.frontmostApplication, let bundle = app.bundleIdentifier,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier, store.isEnabled(bundleIdentifier: bundle) else { return }
        if FrameProcessor.tracing { FrameProcessor.swipeLog.info("4-finger tap \(side.rawValue, privacy: .public) → \(bundle, privacy: .public)") }
        perform(side == .left ? .toggleLeftSidebar : .toggleRightSidebar, app: app, bundle: bundle, isSwipe: true)
    }
    private func perform(_ action: GestureAction, app: NSRunningApplication, bundle: String, isSwipe: Bool) {
        let pid = app.processIdentifier
        guard let plan = store.plan(action: action, bundleIdentifier: bundle) else { return }
        let generation = routeGeneration
        let inputGeneration = EMGGeneration()
        let firedAt = Date()
        // Shortcuts are posted as if typed so global hotkeys (Chrome's ⌃G for Gemini, macOS App
        // Shortcuts) fire. Preset tab rotation stays on the app's process: it fires in quick
        // succession and HID posts of ⌃Tab would leave ⌃ in the modifier state between steps.
        let custom: Bool = { if case .custom = store.overrideMode(action: action, bundleIdentifier: bundle) { return true } else { return false } }()
        let rotation = action == .nextTab || action == .previousTab
        executor.execute(plan: plan, action: action, pid: pid, systemWide: custom || !rotation, isValid: { EMGGeneration() == inputGeneration }) { [weak self] success in
            if isSwipe, FrameProcessor.tracing { FrameProcessor.swipeLog.info("Swipe action \(action.rawValue, privacy: .public) \(success ? "ran" : "FAILED", privacy: .public)") }
            guard let self, success else { return }
            if action == .toggleLeftSidebar || action == .toggleRightSidebar {
                if self.lastSpaceChange >= firedAt && self.lastSpaceChange.timeIntervalSince(firedAt) <= 0.6 {
                    self.executor.execute(plan: plan, action: action, pid: pid, allowBackground: true) { _ in }
                } else { self.sidebar = (action, plan, pid, firedAt) }
            }
            guard self.routeGeneration == generation else { return }
            self.lastEvent = "\(action.title) · \(app.localizedName ?? bundle)"
            if self.haptics { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
            if action == .closeTab {
                let reopen = self.undoEnabled && self.store.plan(action: .reopenClosedTab, bundleIdentifier: bundle) != nil
                self.undo.didClose(pid: pid, supportsReopen: reopen)
                if reopen && self.showHUD { self.onReopenHint?(pid) }
            } else if action == .newTab || action == .reopenClosedTab { self.undo.clear() }

        }
    }
    private func handleThreeFingerTap() {
        if practice && NSApp.isActive {
            guard threeFingerTapActive else { lastEvent = "3-finger tap is off in Gestures"; return }
            if practiceLinkHovered { practiceOpenLink(newTab: true) } else { lastEvent = "Point at the link, then tap with 3 fingers" }
            return
        }
        guard threeFingerTapActive, canHandleExternalInput(), input.performThreeFingerTap() else { return }
        if let app = NSWorkspace.shared.frontmostApplication {
            let name = app.localizedName ?? "Current app"
            lastEvent = "Middle click · \(name)"
            if haptics { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        }
    }
    /// Holding ⌘, ⌥, ⌃ or ⇧ means the touch is part of something else (a modified click, a
    /// selection), so gestures stand down. Reads real key presses (see ModifierTracker): the
    /// system's modifier state also reflects shortcuts we post, which blocked the next swipes.
    private func modifierKeyHeld() -> Bool {
        if modifiers.isRunning { return modifiers.anyHeld() }
        // Without Accessibility there's no tap; the demo falls back to the system state.
        return !CGEventSource.flagsState(.hidSystemState).intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift]).isEmpty
    }
    private func canHandleExternalInput() -> Bool {
        guard !modifierKeyHeld(), !pause.isPaused(), permission, AXIsProcessTrusted(), !NSApp.isActive,
              let app = NSWorkspace.shared.frontmostApplication, let bundle = app.bundleIdentifier,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return false }
        return store.isEnabled(bundleIdentifier: bundle)
    }
    func isGestureEnabled(_ action: GestureAction) -> Bool {
        switch action {
        case .nextTab, .previousTab:
            return rotateEnabled
        case .closeTab, .newTab:
            return pinchEnabled
        case .reopenClosedTab:
            return pinchEnabled && undoEnabled
        case .toggleLeftSidebar:
            return invert ? rightEnabled : leftEnabled
        case .toggleRightSidebar:
            return invert ? leftEnabled : rightEnabled
        }
    }
    private func revertSidebarIfNeeded() {
        lastSpaceChange = Date()
        if FrameProcessor.tracing { FrameProcessor.swipeLog.info("Space changed\(self.sidebar == nil ? "" : "; reverting the sidebar toggle", privacy: .public)") }
        guard let pending = sidebar else { return }; sidebar = nil
        guard Date().timeIntervalSince(pending.time) <= 0.6 else { return }
        executor.execute(plan: pending.plan, action: pending.action, pid: pending.pid, allowBackground: true) { _ in }
    }
    private func practiceToggleSidebar(left: Bool) {
        if left { practiceLeftSidebar.toggle(); lastEvent = practiceLeftSidebar ? "Left sidebar shown" : "Left sidebar hidden" }
        else { practiceRightSidebar.toggle(); lastEvent = practiceRightSidebar ? "Right sidebar shown" : "Right sidebar hidden" }
    }
    func practiceEvent(_ event: GestureEvent) {
        switch event {
        case .rotateClockwise:
            practiceIndex = (practiceIndex+1) % max(1,practiceTabs.count); lastEvent = "Next tab"
        case .rotateCounterclockwise:
            practiceIndex = (practiceIndex+max(1,practiceTabs.count)-1) % max(1,practiceTabs.count); lastEvent = "Previous tab"
        case .pinchIn:
            guard !practiceTabs.isEmpty else { return }
            practiceClosed = practiceTabs.remove(at: min(practiceIndex,practiceTabs.count-1)); practiceIndex = max(0,min(practiceIndex,practiceTabs.count-1))
            practiceUndo.didClose(pid: 0, supportsReopen: true)
            lastEvent = "Closed tab"
        case .pinchOut:
            if practiceUndo.shouldReopen(pid: 0), let closed = practiceClosed { practiceTabs.append(closed); lastEvent = "Reopened tab" }
            else if let tab = nextPracticeTab("Tab") { practiceTabs.append(tab); lastEvent = "New tab" }
            else { return }
            practiceIndex = practiceTabs.count-1; practiceClosed = nil; practiceUndo.clear()
        case .swipeLeft, .swipeRight:
            guard !tapSidebars else { lastEvent = "Sidebars use 4-finger taps: tap on the left or right half of the trackpad."; return }
            // Same mapping as real apps, including Invert direction.
            practiceToggleSidebar(left: (event == .swipeLeft) != invert)
        }
        practiceHaptic()
    }
    /// The same light tap real gestures give, so the demo feels like the real thing.
    private func practiceHaptic() {
        if haptics { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
    }
    /// A physical 3-finger click in the demo: like a middle-click, it opens the link under the pointer in a new tab.
    private func handleDemoThreeFingerClick() {
        guard practice && NSApp.isActive else { return }
        guard threeFingerClick else { lastEvent = "3-finger click is off in Gestures"; return }
        if practiceLinkHovered { practiceOpenLink(newTab: true) } else { lastEvent = "Point at the link, then click with 3 fingers" }
    }
    /// A click on the demo's link: with 3 fingers down it's a middle click, which opens a new tab.
    func practiceLinkClicked() {
        // The plain click a 3-finger press may also deliver; the press already opened the link.
        guard !input.threeFingerPressedRecently() else { return }
        practiceOpenLink(newTab: threeFingerClick && input.threeFingersDown())
    }
    func practiceOpenLink(newTab: Bool) {
        // Without Accessibility the app can't swallow the physical click, so a 3-finger click can
        // also read as a tap. Count one link open per gesture.
        guard Date().timeIntervalSince(practiceLinkOpenedAt) > 0.5 else { return }
        practiceLinkOpenedAt = Date()
        if newTab {
            guard let tab = nextPracticeTab("Link") else { return }
            practiceTabs.append(tab); lastEvent = "Link opened in a new tab"; practiceHaptic()
        } else if !practiceTabs.isEmpty {
            practiceTabNumber += 1
            practiceTabs[min(practiceIndex,practiceTabs.count-1)] = "Link \(practiceTabNumber)"; lastEvent = "Link opened in this tab"
        }
    }
}
