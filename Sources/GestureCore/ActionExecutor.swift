import AppKit
import ApplicationServices
import Carbon

public struct KeyShortcut: Equatable {
    public let key: String
    public let modifiers: CGEventFlags
    /// Keys without ⌘, ⌃ or ⌥ are allowed, such as Esc or C, for apps whose shortcuts are
    /// single keys (Notion Calendar, Superhuman). Those that would type are skipped while a text field has focus.
    public static func parse(_ text: String) -> KeyShortcut? {
        let parts = text.lowercased().split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        guard let key = parts.last, !key.isEmpty else { return nil }
        var flags: CGEventFlags = []
        for part in parts.dropLast() {
            switch part {
            case "cmd", "command": flags.insert(.maskCommand)
            case "shift": flags.insert(.maskShift)
            case "ctrl", "control": flags.insert(.maskControl)
            case "alt", "option": flags.insert(.maskAlternate)
            default: return nil
            }
        }
        guard key.count == 1 || ["tab", "left", "right", "up", "down", "return", "escape", "space", "delete"].contains(key) else { return nil }
        return KeyShortcut(key: key, modifiers: flags)
    }
    /// True for a key without ⌘, ⌃ or ⌥ that a text field would take as input: a character,
    /// Tab, Return, Space, Delete or an arrow. Esc is left out: it never types.
    public var typesText: Bool {
        modifiers.intersection([.maskCommand, .maskControl, .maskAlternate]).isEmpty && key != "escape"
    }
    public static func flagsFromAX(_ mask: Int) -> CGEventFlags {
        var flags: CGEventFlags = mask & 8 == 0 ? [.maskCommand] : []
        if mask & 1 != 0 { flags.insert(.maskShift) }
        if mask & 2 != 0 { flags.insert(.maskAlternate) }
        if mask & 4 != 0 { flags.insert(.maskControl) }
        return flags
    }
}

public enum KeyboardLayout {
    public static func resolve(_ key: String) -> (CGKeyCode, CGEventFlags)? {
        let special: [String: CGKeyCode] = ["tab":48,"left":123,"right":124,"up":126,"down":125,"return":36,"escape":53,"space":49,"delete":51]
        if let code = special[key] { return (code, []) }
        if Thread.isMainThread { return resolveTextKeyOnMain(key) }
        return DispatchQueue.main.sync { resolveTextKeyOnMain(key) }
    }
    private static func resolveTextKeyOnMain(_ key: String) -> (CGKeyCode, CGEventFlags)? {
        guard let input = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(input, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
        let layout = UnsafeRawPointer(CFDataGetBytePtr(data)).assumingMemoryBound(to: UCKeyboardLayout.self)
        for (carbonFlags, eventFlags) in [(0, CGEventFlags()), (shiftKey, .maskShift), (optionKey, .maskAlternate), (shiftKey | optionKey, [.maskShift, .maskAlternate])] {
            for code in UInt16(0)..<128 {
                var dead: UInt32 = 0
                var length = 0
                var chars = [UniChar](repeating: 0, count: 8)
                let result = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), UInt32(carbonFlags >> 8), UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 8, &length, &chars)
                if result == noErr, length > 0, String(utf16CodeUnits: chars, count: length).lowercased() == key.lowercased() { return (code, eventFlags) }
            }
        }
        return nil
    }
}

public final class ActionExecutor {
    private let queue = DispatchQueue(label: "app.evenmoregestures.accessibility", qos: .userInteractive)
    private var cache: [String: AXUIElement] = [:]
    private let postLock = NSLock()
    private var lastSystemWidePost = Date.distantPast
    /// Set on events this executor posts, so input watchers can skip them.
    public var eventMarker: Int64 = 0
    /// The modifiers the person is physically holding. After a system-wide shortcut, the
    /// modifier state is set back to these, so the shortcut's ⌘ or ⇧ doesn't stay "down".
    public var physicalModifiers: () -> CGEventFlags = { [] }
    /// Processes whose Chromium accessibility tree this executor has asked for, so it asks once.
    private var manualAccessibility: Set<pid_t> = []
    public init() {}
    /// True shortly after a system-wide key post. Those posts carry modifier flags into the
    /// HID system state, which would otherwise read as the person holding ⌘, ⌃, ⌥ or ⇧.
    public func postedSystemWideRecently(within interval: TimeInterval = 0.3) -> Bool {
        postLock.lock(); defer { postLock.unlock() }
        return Date().timeIntervalSince(lastSystemWidePost) < interval
    }
    public func invalidate() { queue.async { self.cache.removeAll() } }
    public func execute(plan: ActionPlan, action: GestureAction, pid: pid_t, allowBackground: Bool = false, systemWide: Bool = false, isValid: @escaping () -> Bool = { true }, completion: @escaping (Bool) -> Void) {
        queue.async {
            let canExecute = {
                isValid() && NSRunningApplication(processIdentifier: pid)?.isTerminated == false && AXIsProcessTrusted() &&
                    (allowBackground || NSWorkspace.shared.frontmostApplication?.processIdentifier == pid)
            }
            guard canExecute() else {
                DispatchQueue.main.async { completion(false) }; return
            }
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.25)
            let cacheKey = "\(pid):\(action.rawValue):\(plan.menuPaths)"
            var element = self.cache[cacheKey]
            if let existing = element, self.value(existing, kAXRoleAttribute) == nil { self.cache.removeValue(forKey: cacheKey); element = nil }
            if element == nil {
                for path in plan.menuPaths {
                    if let found = self.find(path, app: app) { element = found; self.cache[cacheKey] = found; break }
                }
            }
            // Recheck after AX discovery, which may have taken time.
            guard canExecute() else {
                DispatchQueue.main.async { completion(false) }; return
            }
            var succeeded = false
            if let element {
                if (self.value(element, kAXEnabledAttribute) as? Bool) != false {
                    if let code = self.value(element, kAXMenuItemCmdVirtualKeyAttribute) as? Int,
                       let mask = self.value(element, kAXMenuItemCmdModifiersAttribute) as? Int,
                       let character = self.value(element, kAXMenuItemCmdCharAttribute) as? String,
                       !character.isEmpty, (0..<128).contains(code) {
                        succeeded = self.post(CGKeyCode(code), flags: KeyShortcut.flagsFromAX(mask), pid: pid, isValid: canExecute)
                    } else {
                        succeeded = canExecute() && AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
                    }
                }
                if !succeeded { self.cache.removeValue(forKey: cacheKey) }
            } else if let shortcut = plan.shortcut.flatMap(KeyShortcut.parse), shortcut.typesText, self.isEditingText(app: app, pid: pid) {
                // A single key such as E or Tab would type into the field the person is writing in.
                succeeded = false
            } else if let shortcut = plan.shortcut.flatMap(KeyShortcut.parse), let (code, extra) = KeyboardLayout.resolve(shortcut.key) {
                // A shortcut may be a global hotkey (macOS App Shortcuts, Chrome's ⌃G for Gemini,
                // another app's hotkey) that never sees events posted to one process, so the caller
                // asks to post it as if typed; canExecute has just confirmed this app is frontmost.
                // The caller keeps rapid preset tab rotation on the app's process.
                succeeded = self.post(code, flags: shortcut.modifiers.union(extra), pid: pid, systemWide: systemWide && !allowBackground, isValid: canExecute)
            }
            DispatchQueue.main.async { completion(succeeded) }
        }
    }
    /// True when a text role is the focused element's own role, or the element sits inside
    /// an editable web area (Chromium's contenteditable, as in Electron mail composers).
    public static func isTextInput(role: String?, hasEditableAncestor: Bool) -> Bool {
        hasEditableAncestor || [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role ?? "")
    }
    /// Whether the app's focused element takes typed text. Electron apps build their
    /// accessibility tree only once asked through AXManualAccessibility, so the first time a
    /// typing key would go to such an app this asks for it and reads focus again.
    private func isEditingText(app: AXUIElement, pid: pid_t) -> Bool {
        var focused = value(app, kAXFocusedUIElementAttribute)
        if focused == nil, !manualAccessibility.contains(pid) {
            manualAccessibility.insert(pid)
            if AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue) == .success {
                for _ in 0..<3 where focused == nil { usleep(30_000); focused = value(app, kAXFocusedUIElementAttribute) }
            }
        }
        // Unknown focus lets the key through, so the gesture still works where AX says nothing.
        guard let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return false }
        let element = focused as! AXUIElement
        return Self.isTextInput(role: value(element, kAXRoleAttribute) as? String,
                                hasEditableAncestor: value(element, "AXEditableAncestor") != nil)
    }
    private func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success ? result : nil
    }
    private func children(_ element: AXUIElement) -> [AXUIElement] { value(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
    private func find(_ path: [String], app: AXUIElement) -> AXUIElement? {
        guard let menu = value(app, kAXMenuBarAttribute), !path.isEmpty else { return nil }
        var current = menu as! AXUIElement
        for title in path {
            let direct = children(current)
            let candidates = direct + direct.filter { (value($0, kAXRoleAttribute) as? String) == kAXMenuRole }.flatMap(children)
            guard let item = candidates.first(where: { normalized(value($0, kAXTitleAttribute) as? String ?? "") == normalized(title) }) else { return nil }
            current = item
        }
        return current
    }
    // Some apps (WhatsApp) prefix menu titles with invisible direction marks (U+200E, U+200F).
    private func normalized(_ text: String) -> String {
        text.replacingOccurrences(of: "…", with: "...")
            .replacingOccurrences(of: "\u{200E}", with: "").replacingOccurrences(of: "\u{200F}", with: "")
            .trimmingCharacters(in: .whitespaces)
    }
    private func post(_ code: CGKeyCode, flags: CGEventFlags, pid: pid_t, systemWide: Bool = false, isValid: () -> Bool) -> Bool {
        guard let source = CGEventSource(stateID: .privateState), let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true), let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false) else { return false }
        down.flags = flags; up.flags = flags
        down.setIntegerValueField(.eventSourceUserData, value: eventMarker)
        up.setIntegerValueField(.eventSourceUserData, value: eventMarker)
        // Keyboard-layout lookup and AX attribute reads can outlive a focus or settings change.
        guard isValid() else { return false }
        if systemWide {
            postLock.lock(); lastSystemWidePost = Date(); postLock.unlock()
            down.post(tap: .cghidEventTap); up.post(tap: .cghidEventTap)
            // A key posted at the HID level with modifier flags leaves those modifiers "down" in
            // the system's state until some later real input. That read as the person holding ⌘
            // and skipped the next gestures, and could turn their next click into a ⌘-click.
            // Put the modifiers back to what is physically held.
            if !flags.isEmpty, let restore = CGEvent(source: source) {
                restore.type = .flagsChanged
                restore.flags = physicalModifiers()
                restore.setIntegerValueField(.eventSourceUserData, value: eventMarker)
                restore.post(tap: .cghidEventTap)
            }
        } else { down.postToPid(pid); up.postToPid(pid) }
        return true
    }
}
