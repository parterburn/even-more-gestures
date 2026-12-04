import AppKit
import SwiftUI
import AppLogic
import OSLog

/// The "Spread to reopen" hint after a pinch closes a tab: a small glass capsule near the top of
/// the window that lost the tab, where tabs usually sit. It never takes focus or clicks, and a bar
/// drains over the reopen window so it's clear how long a spread still reopens.
@MainActor final class ReopenHintPresenter {
    private var panel: NSPanel?
    private var dismiss: DispatchWorkItem?
    private static let size = NSSize(width: 210, height: 44)
    /// Below a typical title bar, toolbar and tab strip.
    private static let offsetFromWindowTop: CGFloat = 84

    func show(pid: Int32) {
        present(ReopenHintView(duration: UndoWindow.duration, systemGlass: Self.hasSystemGlass), size: Self.size, pid: pid, duration: UndoWindow.duration)
    }

    /// The tip for a 4-finger swipe EMG kept from switching Spaces in a full-screen app.
    func showSpacesHint(pid: Int32) {
        // Centered and solid, unlike the reopen hint: it has to catch the eye mid-swipe in a full-screen app.
        present(SpacesHintView(), size: Self.spacesHintSize, pid: pid, duration: 5, centered: true, glass: false, overFullScreen: true)
        if FrameProcessor.tracing, let panel {
            let frame = panel.frame
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak panel] in
                guard let panel else { return }
                FrameProcessor.swipeLog.info("Spaces tip panel at \(Int(frame.minX), privacy: .public),\(Int(frame.minY), privacy: .public) visible \(panel.isVisible, privacy: .public) on active space \(panel.isOnActiveSpace, privacy: .public) alpha \(panel.alphaValue, privacy: .public)")
                // TEMP diagnostics: what the window server has for this window.
                let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(panel.windowNumber)) as? [[String: Any]])?.first
                FrameProcessor.swipeLog.info("Spaces tip window server: number \(panel.windowNumber, privacy: .public) occlusion visible \(panel.occlusionState.contains(.visible), privacy: .public) info \(String(describing: info), privacy: .public) app hidden \(NSApp.isHidden, privacy: .public)")
            }
        }
    }
    private static let spacesHintSize = NSSize(width: 460, height: 96)

    private func present<Content: View>(_ view: Content, size: NSSize, pid: Int32, duration: TimeInterval, centered: Bool = false, glass: Bool = true, overFullScreen: Bool = false) {
        dismiss?.cancel(); panel?.close()
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating; panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.ignoresMouseEvents = true; panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        if overFullScreen {
            // Above a full-screen app and its menu bar, and on whichever Space is active,
            // even one that's still settling after a switch.
            panel.level = .statusBar
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel.hidesOnDeactivate = false
        }
        let hosting = NSHostingView(rootView: view)
        panel.contentView = (glass ? Self.glassContainer(for: hosting, size: size) : nil) ?? hosting
        panel.setFrameOrigin(origin(pid: pid, size: size, centered: centered))
        panel.alphaValue = 0
        panel.orderFrontRegardless(); self.panel = panel
        NSAnimationContext.runAnimationGroup { $0.duration = 0.12; panel.animator().alphaValue = 1 }
        // The hint only announces the reopen window, so it fades out as the window closes.
        let item = DispatchWorkItem { [weak self, weak panel] in
            guard let panel else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.15; panel.animator().alphaValue = 0 }) {
                MainActor.assumeIsolated { panel.close(); if self?.panel === panel { self?.panel = nil } }
            }
        }
        dismiss = item
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, duration - 0.15), execute: item)
    }

    #if compiler(>=6.2)
    static var hasSystemGlass: Bool { if #available(macOS 26, *) { return true } else { return false } }
    #else
    static var hasSystemGlass: Bool { false }
    #endif

    /// The window's own Liquid Glass (NSGlassEffectView), which refracts what's behind the panel.
    /// SwiftUI's glassEffect inside a transparent panel has nothing of the window to sample and reads as flat.
    private static func glassContainer(for content: NSView, size: NSSize) -> NSView? {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView(frame: NSRect(origin: .zero, size: size))
            glass.cornerRadius = size.height / 2
            glass.contentView = content
            return glass
        }
        #endif
        return nil
    }

    /// Centered near the top of the app's focused window, or the top of the screen when the window can't be read.
    private func origin(pid: Int32, size: NSSize, centered: Bool = false) -> NSPoint {
        if let frame = Self.focusedWindowFrame(pid: pid) {
            let screen = NSScreen.screens.first { $0.frame.intersects(frame) } ?? NSScreen.main
            var point = NSPoint(x: frame.midX - size.width / 2, y: centered ? frame.midY - size.height / 2 : frame.maxY - Self.offsetFromWindowTop - size.height / 2)
            if let visible = screen?.visibleFrame {
                point.x = min(max(point.x, visible.minX + 8), visible.maxX - size.width - 8)
                point.y = min(max(point.y, visible.minY + 8), visible.maxY - size.height - 8)
            }
            return point
        }
        let visible = NSScreen.main?.visibleFrame ?? .zero
        return NSPoint(x: visible.midX - size.width / 2, y: centered ? visible.midY - size.height / 2 : visible.maxY - Self.offsetFromWindowTop - size.height / 2)
    }

    /// The focused window's frame in AppKit coordinates (origin bottom-left of the primary screen).
    private static func focusedWindowFrame(pid: Int32) -> NSRect? {
        let app = AXUIElementCreateApplication(pid)
        var windowRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &windowRef) == .success,
              let windowRef, CFGetTypeID(windowRef) == AXUIElementGetTypeID() else { return nil }
        let window = windowRef as! AXUIElement
        var positionRef: CFTypeRef?, sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &positionRef) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let positionRef, let sizeRef else { return nil }
        var position = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(positionRef as! AXValue, .cgPoint, &position),
              AXValueGetValue(sizeRef as! AXValue, .cgSize, &size), size.width > 0, size.height > 0 else { return nil }
        // Accessibility measures from the top-left of the primary screen.
        guard let primaryHeight = NSScreen.screens.first?.frame.height else { return nil }
        return NSRect(x: position.x, y: primaryHeight - position.y - size.height, width: size.width, height: size.height)
    }
}

private struct ReopenHintView: View {
    let duration: TimeInterval
    /// The panel itself is Liquid Glass, so the view draws no background of its own.
    let systemGlass: Bool
    @State private var remaining: CGFloat = 1
    @State private var shown = false

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 5) {
                Text("Spread to reopen").font(.system(size: 13, weight: .medium))
                // Drains over the reopen window.
                Capsule().fill(.primary.opacity(0.12)).frame(height: 3)
                    .overlay(alignment: .leading) {
                        GeometryReader { proxy in Capsule().fill(.secondary).frame(width: proxy.size.width * remaining) }
                    }
            }.fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 16).padding(.vertical, 9)
        .modifier(GlassCapsule(enabled: !systemGlass))
        .scaleEffect(shown ? 1 : 0.92)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            withAnimation(.spring(duration: 0.22)) { shown = true }
            withAnimation(.linear(duration: duration)) { remaining = 0 }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Tab closed. Spread to reopen it.")
    }
}

/// Dark and high-contrast in both light and dark mode, like the system volume HUD.
private struct SpacesHintView: View {
    @State private var shown = false

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "command").font(.system(size: 26, weight: .semibold))
            VStack(alignment: .leading, spacing: 4) {
                Text("Hold ⌘ while swiping to switch Spaces").font(.system(size: 17, weight: .semibold))
                Text("Or switch sidebars to a 4-finger tap in Settings").font(.system(size: 13)).opacity(0.75)
            }.fixedSize()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 24).padding(.vertical, 18)
        .background(RoundedRectangle(cornerRadius: 18).fill(.black.opacity(0.82)))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.15), lineWidth: 1))
        .scaleEffect(shown ? 1 : 0.9)
        .opacity(shown ? 1 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { withAnimation(.spring(duration: 0.25)) { shown = true } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Hold Command while swiping to switch Spaces, or switch sidebars to a 4-finger tap in Settings.")
    }
}

/// A vibrant material capsule where the system has no Liquid Glass.
private struct GlassCapsule: ViewModifier {
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled {
            content.background(.regularMaterial, in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        } else {
            content
        }
    }
}
