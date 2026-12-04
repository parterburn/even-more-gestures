import CoreSpotlight
import AppKit
import SwiftUI
import GestureCore
import AppLogic
import Carbon
import Sparkle

@main
struct Main {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private var model: AppModel!
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private let reopenHint = ReopenHintPresenter()
    private lazy var updaterController = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    @objc private func checkForUpdatesFromMenu() { model.checkForUpdates() }
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let iconURL = Bundle.main.url(forResource:"AppIcon",withExtension:"icns"), let icon = NSImage(contentsOf:iconURL) { NSApp.applicationIconImage = icon }
        model = AppModel()
        _ = updaterController
        model.onMenuVisibility = { [weak self] shown in self?.setStatusVisible(shown) }
        model.onStatusChange = { [weak self] in self?.updateIcon() }
        model.onReopenHint = { [weak self] pid in self?.reopenHint.show(pid: pid) }
        model.onSpacesHint = { [weak self] pid in self?.reopenHint.showSpacesHint(pid: pid) }
        // TEMP diagnostics: `-debugSpacesTipAfter 8` shows the tip over the front app 8 s after launch, with no swipe.
        let debugDelay = UserDefaults.standard.double(forKey: "debugSpacesTipAfter")
        if debugDelay > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + debugDelay) { [weak self] in
                if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier { self?.reopenHint.showSpacesHint(pid: pid) }
            }
        }
        model.onCheckForUpdates = { [weak self] in self?.updaterController.checkForUpdates(nil) }
        // Sparkle keeps this choice in its own defaults (SUAutomaticallyUpdate); Info.plist sets the default.
        model.autoInstallUpdatesAccess = (
            get: { [weak self] in self?.updaterController.updater.automaticallyDownloadsUpdates ?? false },
            set: { [weak self] in self?.updaterController.updater.automaticallyDownloadsUpdates = $0 }
        )
        setStatusVisible(model.showMenuIcon)
        SpotlightIndex.indexSettings()
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        let settings = appMenu.addItem(withTitle:"Settings…",action:#selector(openSettings),keyEquivalent:","); settings.target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle:"Quit Even More Gestures",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        appMenuItem.submenu = appMenu; mainMenu.addItem(appMenuItem)
        mainMenu.addItem(Self.makeEditMenuItem())
        mainMenu.addItem(Self.makeWindowMenuItem())
        NSApp.mainMenu = mainMenu
        let launchedAtLogin = NSAppleEventManager.shared().currentAppleEvent?.paramDescriptor(forKeyword:keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if !launchedAtLogin || model.showOnboarding || CommandLine.arguments.contains("--settings") { openSettings() }
    }
    func applicationWillTerminate(_ notification: Notification) { model.input.stop() }
    // Accessory apps never show their main menu, but AppKit still routes key equivalents
    // through it. Without these items, ⌘A/⌘C/⌘V/⌘X/⌘Z/⌘W never reach text fields or windows.
    static func makeEditMenuItem() -> NSMenuItem {
        let menu = NSMenu(title:"Edit")
        menu.addItem(withTitle:"Undo",action:Selector(("undo:")),keyEquivalent:"z")
        menu.addItem(withTitle:"Redo",action:Selector(("redo:")),keyEquivalent:"Z")
        menu.addItem(.separator())
        menu.addItem(withTitle:"Cut",action:#selector(NSText.cut(_:)),keyEquivalent:"x")
        menu.addItem(withTitle:"Copy",action:#selector(NSText.copy(_:)),keyEquivalent:"c")
        menu.addItem(withTitle:"Paste",action:#selector(NSText.paste(_:)),keyEquivalent:"v")
        menu.addItem(withTitle:"Delete",action:#selector(NSText.delete(_:)),keyEquivalent:"")
        menu.addItem(withTitle:"Select All",action:#selector(NSText.selectAll(_:)),keyEquivalent:"a")
        let item = NSMenuItem(title:"Edit",action:nil,keyEquivalent:""); item.submenu = menu
        return item
    }
    static func makeWindowMenuItem() -> NSMenuItem {
        let menu = NSMenu(title:"Window")
        menu.addItem(withTitle:"Minimize",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        menu.addItem(withTitle:"Close",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        let item = NSMenuItem(title:"Window",action:nil,keyEquivalent:""); item.submenu = menu
        return item
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { openSettings(); return true }
    private func setStatusVisible(_ visible: Bool) {
        if !visible { if let item = statusItem { NSStatusBar.system.removeStatusItem(item) }; statusItem = nil; return }
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        item.button?.target = self; item.button?.action = #selector(statusClicked)
        item.button?.sendAction(on:[.leftMouseUp,.rightMouseUp])
        item.button?.toolTip = "Even More Gestures • Option-click to pause"
        statusItem = item; updateIcon()
    }
    private func updateIcon() {
        let image = NSImage(systemSymbolName: model.paused ? "hand.draw" : "hand.draw.fill", accessibilityDescription:"Even More Gestures")
        image?.isTemplate = true; statusItem?.button?.image = image
        statusItem?.button?.alphaValue = model.paused ? 0.5 : 1
    }
    @objc private func statusClicked() {
        if NSEvent.modifierFlags.contains(.option), model.permission { model.togglePause(); return }
        let menu = NSMenu(); menu.delegate = self
        statusItem?.menu = menu
        statusItem?.button?.performClick(nil)
    }
    func menuWillOpen(_ menu: NSMenu) {
        model.refreshPermission(); menu.removeAllItems()
        if !model.permission {
            let setup = menu.addItem(withTitle:"Finish Accessibility setup…",action:#selector(openSettings),keyEquivalent:"")
            setup.target = self
            setup.image = NSImage(systemSymbolName:"hand.raised.fill",accessibilityDescription:"Finish Accessibility setup")
        } else {
            let title = model.paused ? "Gestures are paused" : "Even More Gestures is on"
            let toggle = menu.addItem(withTitle:title,action:#selector(togglePause),keyEquivalent:"")
            toggle.target = self; toggle.state = model.paused ? .off : .on
        }
        if let app = model.lastApp, let id = app.bundleIdentifier {
            let enabled = model.store.isEnabled(bundleIdentifier:id)
            let item = menu.addItem(withTitle:"\(enabled ? "Disable" : "Enable") for \(app.localizedName ?? id)",action:#selector(toggleCurrentApp),keyEquivalent:"")
            item.target = self; item.representedObject = id
            let icon = app.icon?.copy() as? NSImage; icon?.size = NSSize(width:16,height:16); item.image = icon
        }
        let pause = menu.addItem(withTitle:"Pause for 1 Hour",action:#selector(pauseHour),keyEquivalent:""); pause.target = self
        menu.addItem(.separator())
        let settings = menu.addItem(withTitle:"Settings…",action:#selector(openSettings),keyEquivalent:","); settings.target = self
        // Through the model, so it also refreshes gesture defaults.
        let updates = menu.addItem(withTitle:"Check for Updates…",action:#selector(checkForUpdatesFromMenu),keyEquivalent:"")
        updates.target = self
        updates.isEnabled = updaterController.updater.canCheckForUpdates
        menu.addItem(.separator())
        menu.addItem(withTitle:"Quit Even More Gestures",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
    }
    func menuDidClose(_ menu: NSMenu) { statusItem?.menu = nil }
    @objc private func togglePause() { model.togglePause() }
    @objc private func pauseHour() { model.pauseForHour() }
    @objc private func toggleCurrentApp(_ sender: NSMenuItem) {
        guard let bundle = sender.representedObject as? String else { return }
        model.store.setEnabled(!model.store.isEnabled(bundleIdentifier:bundle),bundleIdentifier:bundle)
    }
    /// Choosing the "Trackpad Gestures" Spotlight result opens Settings.
    func application(_ application: NSApplication, continue userActivity: NSUserActivity, restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
        guard userActivity.activityType == CSSearchableItemActionType else { return false }
        openSettings()
        return true
    }
    @objc func openSettings() {
        model.refresh()
        model.settingsVisible = true
        NSApp.setActivationPolicy(.accessory)
        if settingsWindow == nil {
            let controller = NSHostingController(rootView:SettingsView(model:model))
            let window = NSWindow(contentViewController:controller)
            window.title = "Even More Gestures"; window.styleMask = [.titled,.closable,.miniaturizable,.resizable]
            window.setContentSize(NSSize(width:760,height:760)); window.minSize = NSSize(width:720,height:710)
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            window.isReleasedWhenClosed = false; window.delegate = self; window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps:true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === settingsWindow else { return }
        model.settingsVisible = false
        model.practice = false; settingsWindow?.contentViewController = nil; settingsWindow = nil
        NSApp.setActivationPolicy(.accessory)
    }
    func windowDidMiniaturize(_ notification: Notification) { model.settingsVisible = false }
    func windowDidDeminiaturize(_ notification: Notification) { model.settingsVisible = true }
    func applicationDidHide(_ notification: Notification) { model.settingsVisible = false }
    func applicationDidUnhide(_ notification: Notification) { model.settingsVisible = settingsWindow?.isVisible == true }
}
