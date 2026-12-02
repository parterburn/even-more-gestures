import AppKit
import ApplicationServices

/// The normal window under the mouse pointer, found from the window server's front-to-back list.
/// Reading window bounds and owners needs no Screen Recording permission (titles would).
struct PointerTarget: Equatable {
    let pid: pid_t
    /// Window server bounds, top-left origin.
    let bounds: CGRect

    static func window(at mouse: NSPoint = NSEvent.mouseLocation) -> PointerTarget? {
        // NSEvent uses a bottom-left origin on the primary screen; the window list uses top-left.
        guard let primary = NSScreen.screens.first else { return nil }
        let point = CGPoint(x: mouse.x, y: primary.frame.maxY - mouse.y)
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for info in list {
            // Layer 0 holds ordinary app windows; menus, the Dock, HUDs and overlays sit above it.
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  (info[kCGWindowAlpha as String] as? Double).map({ $0 > 0 }) ?? true,
                  let dictionary = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dictionary), bounds.contains(point),
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t else { continue }
            return PointerTarget(pid: pid, bounds: bounds)
        }
        return nil
    }

    /// Raises the matching window and activates its app, as clicking the window would.
    static func focus(_ target: PointerTarget, app: NSRunningApplication) {
        raise(target)
        app.activate()
    }

    /// Makes the pointed window its app's main window, unless it already is.
    static func raise(_ target: PointerTarget) {
        let element = AXUIElementCreateApplication(target.pid)
        AXUIElementSetMessagingTimeout(element, 0.25)
        var main: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXMainWindowAttribute as CFString, &main) == .success, let main,
           CFGetTypeID(main) == AXUIElementGetTypeID(), matches(main as! AXUIElement, target) { return }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value) == .success, let windows = value as? [AXUIElement] else { return }
        for window in windows where matches(window, target) {
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
            return
        }
    }

    private static func matches(_ window: AXUIElement, _ target: PointerTarget) -> Bool {
        guard let frame = frame(of: window) else { return false }
        return abs(frame.minX - target.bounds.minX) < 2 && abs(frame.minY - target.bounds.minY) < 2
            && abs(frame.width - target.bounds.width) < 2 && abs(frame.height - target.bounds.height) < 2
    }

    private static func frame(of window: AXUIElement) -> CGRect? {
        var position: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &position) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &size) == .success,
              let position, let size, CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin), AXValueGetValue(size as! AXValue, .cgSize, &extent) else { return nil }
        return CGRect(origin: origin, size: extent)
    }
}
