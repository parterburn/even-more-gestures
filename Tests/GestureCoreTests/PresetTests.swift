import XCTest
import CoreGraphics
@testable import GestureCore

final class PresetTests: XCTestCase {
    @MainActor func testSafeDefaultsAndExplicitOverrides() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("overrides.json")
        let store = PresetStore(file:file)
        XCTAssertEqual(store.presets.count,68)
        XCTAssertNil(store.error)
        for id in ["com.apple.Terminal","com.googlecode.iterm2"] { XCTAssertNil(store.plan(action:.closeTab,bundleIdentifier:id)) }
        for id in ["com.apple.Preview","com.apple.Photos","com.apple.Maps"] { XCTAssertNil(store.plan(action:.nextTab,bundleIdentifier:id)) }
        XCTAssertNil(store.plan(action:.closeTab,bundleIdentifier:"unknown.app"))
        XCTAssertNil(store.plan(action:.reopenClosedTab,bundleIdentifier:"com.apple.finder"))
        // Never File › Close Window: with 2+ tabs its live shortcut is ⇧⌘W, which closes every tab.
        XCTAssertEqual(store.plan(action:.closeTab,bundleIdentifier:"com.apple.finder")?.menuPaths,[["File","Close Tab"]])
        XCTAssertEqual(store.plan(action:.closeTab,bundleIdentifier:"com.apple.finder")?.shortcut,"cmd+w")
        XCTAssertNotNil(store.plan(action:.nextTab,bundleIdentifier:"unknown.app"))
        store.setOverride(.custom("cmd+w"),action:.closeTab,bundleIdentifier:"com.apple.Terminal")
        XCTAssertEqual(store.plan(action:.closeTab,bundleIdentifier:"com.apple.Terminal")?.shortcut,"cmd+w")
        store.setEnabled(false,bundleIdentifier:"com.apple.Terminal")
        XCTAssertNil(store.plan(action:.closeTab,bundleIdentifier:"com.apple.Terminal"))
        let reload = PresetStore(file:file)
        XCTAssertFalse(reload.isEnabled(bundleIdentifier:"com.apple.Terminal"))
        XCTAssertEqual(reload.overrideMode(action:.closeTab,bundleIdentifier:"com.apple.Terminal"),.custom("cmd+w"))
    }
    @MainActor func testOffAndInvalidShortcutDoNotFallBack() {
        let store = PresetStore(file:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        store.setOverride(.off,action:.nextTab,bundleIdentifier:"com.apple.Safari")
        XCTAssertNil(store.plan(action:.nextTab,bundleIdentifier:"com.apple.Safari"))
        store.setOverride(.custom("plain text"),action:.newTab,bundleIdentifier:"com.apple.Safari")
        XCTAssertNil(store.plan(action:.newTab,bundleIdentifier:"com.apple.Safari"))
    }
    @MainActor func testRemovingAnAppKeepsItsCustomSettingsForReadding() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("overrides.json")
        let store = PresetStore(file: file)
        store.setOverride(.custom("cmd+shift+k"), action: .closeTab, bundleIdentifier: "com.example.App")
        store.setEnabled(false, bundleIdentifier: "com.example.App")
        store.removeApp(bundleIdentifier: "com.example.App")
        XCTAssertTrue(store.isRemoved(bundleIdentifier: "com.example.App"))
        XCTAssertFalse(store.isEnabled(bundleIdentifier: "com.example.App"))
        XCTAssertEqual(store.overrideMode(action: .closeTab, bundleIdentifier: "com.example.App"), .custom("cmd+shift+k"))

        let reload = PresetStore(file: file)
        XCTAssertTrue(reload.isRemoved(bundleIdentifier: "com.example.App"))
        XCTAssertEqual(reload.overrideMode(action: .closeTab, bundleIdentifier: "com.example.App"), .custom("cmd+shift+k"))
        reload.addApp(bundleIdentifier: "com.example.App", name: "Example App")
        XCTAssertFalse(reload.isRemoved(bundleIdentifier: "com.example.App"))
        XCTAssertTrue(reload.isEnabled(bundleIdentifier: "com.example.App"))
        XCTAssertEqual(reload.overrideMode(action: .closeTab, bundleIdentifier: "com.example.App"), .custom("cmd+shift+k"))
    }
    @MainActor func testResetAppClearsChangesButKeepsAddedApps() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("overrides.json")
        let store = PresetStore(file:file)
        store.setEnabled(false, bundleIdentifier:"com.apple.Safari")
        store.setOverride(.off, action:.closeTab, bundleIdentifier:"com.apple.Safari")
        store.resetApp(bundleIdentifier:"com.apple.Safari")
        XCTAssertNil(store.overrides["com.apple.Safari"])
        store.addApp(bundleIdentifier:"com.example.Added", name:"Added")
        store.setCustom("cmd+k", label:"Go", action:.newTab, bundleIdentifier:"com.example.Added")
        store.setEnabled(false, bundleIdentifier:"com.example.Added")
        store.resetApp(bundleIdentifier:"com.example.Added")
        let added = store.overrides["com.example.Added"]
        XCTAssertEqual(added?.name, "Added")
        XCTAssertEqual(added?.enabled, true)
        XCTAssertEqual(added?.actions, [:])
        XCTAssertEqual(added?.labels, [:])
    }

    @MainActor func testRequestedSidebarDefaults() {
        let store = PresetStore(file:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        XCTAssertEqual(store.plan(action:.toggleLeftSidebar,bundleIdentifier:"com.apple.Maps")?.shortcut,"cmd+ctrl+s")
        XCTAssertEqual(store.plan(action:.toggleLeftSidebar,bundleIdentifier:"com.google.Chrome")?.shortcut,"cmd+shift+l")
        XCTAssertEqual(store.plan(action:.toggleRightSidebar,bundleIdentifier:"com.google.Chrome")?.shortcut,"ctrl+g")
        XCTAssertEqual(store.plan(action:.toggleLeftSidebar,bundleIdentifier:"net.whatsapp.WhatsApp")?.shortcut,"alt+cmd+s")
        XCTAssertEqual(store.plan(action:.toggleLeftSidebar,bundleIdentifier:"com.google.GeminiMacOS")?.menuPaths,[["View","Toggle Sidebar"]])
        XCTAssertNil(store.plan(action:.nextTab,bundleIdentifier:"com.google.GeminiMacOS"))
        XCTAssertEqual(store.plan(action:.newTab,bundleIdentifier:"com.google.GeminiMacOS")?.shortcut,"cmd+shift+o")
        XCTAssertEqual(store.plan(action:.toggleLeftSidebar,bundleIdentifier:"dev.warp.Warp-Stable")?.shortcut,"cmd+\\")
        XCTAssertEqual(store.plan(action:.closeTab,bundleIdentifier:"dev.warp.Warp-Stable")?.shortcut,"cmd+w")
        XCTAssertEqual(store.plan(action:.closeTab,bundleIdentifier:"com.mitchellh.ghostty")?.shortcut,"cmd+w")
        XCTAssertEqual(store.plan(action:.newTab,bundleIdentifier:"dev.warp.Warp-Stable")?.shortcut,"cmd+t")
        XCTAssertEqual(store.plan(action:.nextTab,bundleIdentifier:"net.whatsapp.WhatsApp")?.shortcut,"cmd+shift+]")
        XCTAssertEqual(store.plan(action:.closeTab,bundleIdentifier:"net.whatsapp.WhatsApp")?.shortcut,"escape")
        XCTAssertEqual(store.plan(action:.newTab,bundleIdentifier:"net.whatsapp.WhatsApp")?.shortcut,"cmd+n")
        XCTAssertEqual(store.plan(action:.nextTab,bundleIdentifier:"com.apple.MobileSMS")?.menuPaths,[["Window","Go to Next Conversation"]])
        XCTAssertEqual(store.plan(action:.previousTab,bundleIdentifier:"com.apple.MobileSMS")?.shortcut,"ctrl+shift+tab")
        XCTAssertEqual(store.plan(action:.toggleRightSidebar,bundleIdentifier:"com.apple.MobileSMS")?.shortcut,"alt+cmd+i")
        for id in ["com.google.Chrome","com.brave.Browser","com.microsoft.edgemac","company.thebrowser.Browser"] {
            XCTAssertEqual(store.plan(action:.nextTab,bundleIdentifier:id)?.menuPaths.first,["Tab","Select Next Tab"],id)
            XCTAssertEqual(store.plan(action:.previousTab,bundleIdentifier:id)?.menuPaths.first,["Tab","Select Previous Tab"],id)
        }
        for id in ["com.openai.chat","com.openai.codex"] {
            XCTAssertEqual(store.plan(action:.toggleLeftSidebar,bundleIdentifier:id)?.shortcut,"cmd+b")
            XCTAssertEqual(store.plan(action:.toggleRightSidebar,bundleIdentifier:id)?.shortcut,"cmd+alt+b")
        }
        let appleSidebars: [(String, String, String?)] = [
            ("com.apple.Notes", "Show Sidebar", "ctrl+cmd+s"),
            ("com.apple.reminders", "Show Sidebar", "alt+cmd+s"),
            ("com.apple.iCal", "Show Calendar List", nil),
            ("com.apple.mail", "Show Sidebar", "ctrl+cmd+s"),
        ]
        for (id, menuItem, shortcut) in appleSidebars {
            let plan = store.plan(action:.toggleLeftSidebar,bundleIdentifier:id)
            XCTAssertTrue(plan?.menuPaths.contains(["View", menuItem]) == true, id)
            XCTAssertEqual(plan?.shortcut, shortcut, id)
            if id != "com.apple.mail" { XCTAssertNil(store.plan(action:.closeTab,bundleIdentifier:id), id) }
        }
        XCTAssertNotNil(store.plan(action:.nextTab,bundleIdentifier:"com.apple.mail"))
        // Mail: pinch closes a tab only through its Close Tab menu item, so it never closes the last viewer window.
        XCTAssertEqual(store.plan(action:.closeTab,bundleIdentifier:"com.apple.mail")?.menuPaths,[["File","Close Tab"]])
        XCTAssertNil(store.plan(action:.closeTab,bundleIdentifier:"com.apple.mail")?.shortcut)
        XCTAssertEqual(store.plan(action:.newTab,bundleIdentifier:"com.apple.mail")?.menuPaths,[["File","New Viewer Tab"]])
        XCTAssertEqual(store.plan(action:.newTab,bundleIdentifier:"com.apple.mail")?.shortcut,"alt+shift+cmd+n")
        XCTAssertNotNil(KeyShortcut.parse("alt+shift+cmd+n"))
        XCTAssertEqual(store.plan(action:.toggleLeftSidebar,bundleIdentifier:"com.apple.Preview")?.shortcut,"alt+cmd+1")
        XCTAssertEqual(store.plan(action:.toggleRightSidebar,bundleIdentifier:"com.apple.Preview")?.shortcut,"alt+cmd+2")
        XCTAssertEqual(store.plan(action:.toggleLeftSidebar,bundleIdentifier:"com.apple.AddressBook")?.shortcut,"ctrl+cmd+s")
        XCTAssertNil(store.plan(action:.closeTab,bundleIdentifier:"com.apple.AddressBook"))
        XCTAssertEqual(store.plan(action:.toggleRightSidebar,bundleIdentifier:"com.anthropic.claudefordesktop")?.shortcut,"cmd+.")
        XCTAssertTrue(store.plan(action:.toggleLeftSidebar,bundleIdentifier:"com.anthropic.claudefordesktop")?.menuPaths.contains(["View","Toggle Sidebar"]) == true)
        XCTAssertNotNil(KeyShortcut.parse("cmd+."))
        let chatgpt = "com.openai.chat"
        XCTAssertTrue(store.plan(action:.nextTab,bundleIdentifier:chatgpt)?.menuPaths.contains(["View","Next Sidebar Item"]) == true)
        XCTAssertEqual(store.plan(action:.nextTab,bundleIdentifier:chatgpt)?.shortcut,"alt+cmd+]")
        XCTAssertEqual(store.plan(action:.previousTab,bundleIdentifier:chatgpt)?.shortcut,"alt+cmd+[")
        XCTAssertNil(store.plan(action:.closeTab,bundleIdentifier:chatgpt))
        XCTAssertEqual(store.plan(action:.newTab,bundleIdentifier:chatgpt)?.shortcut,"cmd+n")
        XCTAssertNil(store.plan(action:.nextTab,bundleIdentifier:"com.openai.codex"))
        XCTAssertEqual(store.plan(action:.nextTab,bundleIdentifier:"com.microsoft.Excel")?.shortcut,"alt+right")
        XCTAssertEqual(store.plan(action:.previousTab,bundleIdentifier:"com.microsoft.Excel")?.shortcut,"alt+left")
        XCTAssertNil(store.plan(action:.closeTab,bundleIdentifier:"com.microsoft.Excel"))
        XCTAssertNotNil(KeyShortcut.parse("alt+right"))
        let claude = "com.anthropic.claudefordesktop"
        XCTAssertEqual(store.plan(action:.nextTab,bundleIdentifier:claude)?.shortcut,"cmd+shift+]")
        XCTAssertEqual(store.plan(action:.previousTab,bundleIdentifier:claude)?.shortcut,"cmd+shift+[")
        XCTAssertNil(store.plan(action:.closeTab,bundleIdentifier:claude))
        XCTAssertEqual(store.plan(action:.newTab,bundleIdentifier:claude)?.shortcut,"cmd+n")
        XCTAssertEqual(store.preset(for:"com.openai.codex")?.name,"Codex")
        XCTAssertEqual(store.preset(for:"com.google.antigravity-ide")?.name,"Antigravity IDE")
        XCTAssertEqual(store.plan(action:.toggleRightSidebar,bundleIdentifier:"com.google.antigravity-ide")?.shortcut,"cmd+alt+b")
        XCTAssertEqual(store.preset(for:"com.panic.Transmit")?.name,"Transmit")
        XCTAssertEqual(store.plan(action:.nextTab,bundleIdentifier:"com.panic.Transmit")?.menuPaths,[["Window","Select Next Tab"]])
        XCTAssertNil(store.plan(action:.toggleLeftSidebar,bundleIdentifier:"com.panic.Transmit"))
        XCTAssertEqual(store.plan(action:.toggleLeftSidebar,bundleIdentifier:"company.thebrowser.Browser")?.shortcut,"cmd+s")
        XCTAssertEqual(store.plan(action:.toggleLeftSidebar,bundleIdentifier:"notion.id")?.shortcut,"cmd+\\")
        XCTAssertNotNil(KeyShortcut.parse("cmd+\\"))
        // Notico wraps Notion's web editor, so Notion's sidebar key works; it has no tabs.
        XCTAssertEqual(store.plan(action:.toggleLeftSidebar,bundleIdentifier:"com.dabbledev.Notico")?.shortcut,"cmd+\\")
        XCTAssertNil(store.plan(action:.nextTab,bundleIdentifier:"com.dabbledev.Notico"))
        for id in ["notion.id","com.dabbledev.Notico"] { XCTAssertEqual(store.plan(action:.toggleRightSidebar,bundleIdentifier:id)?.shortcut,"cmd+j",id) }
        XCTAssertNil(store.plan(action:.closeTab,bundleIdentifier:"com.dabbledev.Notico"))
        XCTAssertEqual(store.plan(action:.toggleRightSidebar,bundleIdentifier:"dev.zed.Zed")?.shortcut,"cmd+r")
        XCTAssertEqual(store.plan(action:.newTab,bundleIdentifier:"dev.zed.Zed")?.shortcut,"cmd+n")
        XCTAssertEqual(store.plan(action:.newTab,bundleIdentifier:"com.sublimetext.4")?.shortcut,"cmd+n")
        for id in ["com.microsoft.VSCode","com.todesktop.230313mzl4w4u92","com.exafunction.windsurf","com.google.antigravity-ide"] { XCTAssertEqual(store.plan(action:.newTab,bundleIdentifier:id)?.shortcut,"cmd+n") }
        XCTAssertEqual(store.plan(action:.toggleLeftSidebar,bundleIdentifier:"com.tinyspeck.slackmacgap")?.shortcut,"cmd+shift+d")
        XCTAssertEqual(store.plan(action:.toggleLeftSidebar,bundleIdentifier:"com.spotify.client")?.shortcut,"alt+shift+l")
        XCTAssertEqual(store.plan(action:.toggleRightSidebar,bundleIdentifier:"com.spotify.client")?.shortcut,"alt+shift+r")
        XCTAssertNotNil(KeyShortcut.parse("alt+shift+l"))
        XCTAssertNil(store.plan(action:.nextTab,bundleIdentifier:"com.tinyspeck.slackmacgap"))
        XCTAssertEqual(store.plan(action:.nextTab,bundleIdentifier:"com.sublimetext.4")?.shortcut,"cmd+alt+right")
        for id in ["com.google.Chrome.beta","com.google.Chrome.canary","com.vivaldi.Vivaldi","com.operasoftware.Opera","org.mozilla.firefoxdeveloperedition","app.zen-browser.zen","com.apple.SafariTechnologyPreview"] {
            XCTAssertEqual(store.plan(action:.closeTab,bundleIdentifier:id)?.shortcut,"cmd+w",id)
        }
        for id in ["com.apple.iWork.Pages","com.apple.iWork.Numbers","com.apple.iWork.Keynote"] {
            XCTAssertEqual(store.plan(action:.toggleRightSidebar,bundleIdentifier:id)?.shortcut,"alt+cmd+i",id)
            XCTAssertNotNil(store.plan(action:.nextTab,bundleIdentifier:id),id)
            XCTAssertNil(store.plan(action:.closeTab,bundleIdentifier:id),id)
        }
        for id in ["com.apple.Music","com.apple.podcasts","com.apple.MobileSMS","com.apple.iBooksX","com.apple.freeform"] {
            XCTAssertTrue(store.plan(action:.toggleLeftSidebar,bundleIdentifier:id)?.menuPaths.contains(["View","Show Sidebar"]) == true,id)
            XCTAssertNil(store.plan(action:.toggleLeftSidebar,bundleIdentifier:id)?.shortcut,id)
        }
        // Raycast's AI Chat window. Raycast has no menu bar, so these are shortcuts only, and
        // they apply to every Raycast window since presets match by app, not by window.
        XCTAssertEqual(store.preset(for:"com.raycast.macos")?.name,"Raycast")
        let raycast: [GestureAction: String] = [.toggleLeftSidebar:"cmd+shift+s", .toggleRightSidebar:"cmd+shift+,", .newTab:"cmd+n", .previousTab:"ctrl+cmd+up", .nextTab:"ctrl+cmd+down"]
        for (action, keys) in raycast {
            XCTAssertEqual(store.plan(action:action,bundleIdentifier:"com.raycast.macos")?.shortcut,keys,action.rawValue)
            XCTAssertEqual(store.plan(action:action,bundleIdentifier:"com.raycast.macos")?.menuPaths,[],action.rawValue)
        }
        XCTAssertNil(store.plan(action:.closeTab,bundleIdentifier:"com.raycast.macos"))
        XCTAssertEqual(KeyShortcut.parse("cmd+shift+,")?.key,",")
        XCTAssertEqual(KeyShortcut.parse("ctrl+cmd+up")?.modifiers,[.maskControl,.maskCommand])
        // Superhuman uses single-key shortcuts: rotate moves between split inboxes, pinch marks done,
        // spread pops out a new compose window, and Esc backs out of a thread.
        XCTAssertEqual(store.preset(for:"com.superhuman.electron")?.name,"Superhuman")
        let superhuman: [GestureAction: String] = [.nextTab:"tab", .previousTab:"shift+tab", .closeTab:"e", .newTab:"shift+c", .toggleLeftSidebar:"escape", .toggleRightSidebar:"cmd+shift+j"]
        for (action, keys) in superhuman {
            XCTAssertEqual(store.plan(action:action,bundleIdentifier:"com.superhuman.electron")?.shortcut,keys,action.rawValue)
            XCTAssertNotNil(KeyShortcut.parse(keys),keys)
        }
        XCTAssertNil(store.plan(action:.reopenClosedTab,bundleIdentifier:"com.superhuman.electron"))
        XCTAssertEqual(KeyShortcut.parse("shift+c"),KeyShortcut(key:"c",modifiers:[.maskShift]))
        // Single keys that would type are held back while a text field has focus; Esc never types.
        for keys in ["e","shift+c","tab","shift+tab","\\","space","left"] { XCTAssertTrue(KeyShortcut.parse(keys)!.typesText,keys) }
        for keys in ["escape","cmd+shift+j","ctrl+tab","alt+e"] { XCTAssertFalse(KeyShortcut.parse(keys)!.typesText,keys) }
        XCTAssertTrue(ActionExecutor.isTextInput(role:"AXTextArea",hasEditableAncestor:false))
        XCTAssertTrue(ActionExecutor.isTextInput(role:"AXTextField",hasEditableAncestor:false))
        XCTAssertTrue(ActionExecutor.isTextInput(role:"AXStaticText",hasEditableAncestor:true))
        XCTAssertFalse(ActionExecutor.isTextInput(role:"AXWebArea",hasEditableAncestor:false))
        XCTAssertFalse(ActionExecutor.isTextInput(role:nil,hasEditableAncestor:false))
        // Claude Duet: swipes toggle the sidebar and side pane, rotate moves between chats, and
        // spread opens a new task. Menus first; New Task has no known shortcut, so it is menu-only.
        let duet = "com.anthropic.aibo.macOS"
        XCTAssertEqual(store.preset(for:duet)?.name,"Claude Duet")
        let duetKeys: [GestureAction: String] = [.toggleLeftSidebar:"ctrl+cmd+s", .toggleRightSidebar:"ctrl+cmd+i", .previousTab:"cmd+shift+[", .nextTab:"cmd+shift+]"]
        for (action, keys) in duetKeys {
            XCTAssertEqual(store.plan(action:action,bundleIdentifier:duet)?.shortcut,keys,action.rawValue)
            XCTAssertNotNil(KeyShortcut.parse(keys),keys)
        }
        XCTAssertTrue(store.plan(action:.toggleLeftSidebar,bundleIdentifier:duet)?.menuPaths.contains(["View","Hide Sidebar"]) == true)
        XCTAssertTrue(store.plan(action:.toggleRightSidebar,bundleIdentifier:duet)?.menuPaths.contains(["View","Show Side Pane"]) == true)
        XCTAssertEqual(store.plan(action:.nextTab,bundleIdentifier:duet)?.menuPaths,[["Go","Next Chat"]])
        XCTAssertEqual(store.plan(action:.newTab,bundleIdentifier:duet)?.menuPaths.first,["Task","New Task"])
        XCTAssertNil(store.plan(action:.newTab,bundleIdentifier:duet)?.shortcut)
        XCTAssertNil(store.plan(action:.closeTab,bundleIdentifier:duet))
        // Duet is its own app; the Claude desktop preset is unchanged.
        XCTAssertEqual(store.plan(action:.toggleRightSidebar,bundleIdentifier:"com.anthropic.claudefordesktop")?.shortcut,"cmd+.")
        // 1Password 8: swipe toggles the left sidebar with cmd+shift+d; nothing else is mapped.
        let onePassword = "com.1password.1password"
        XCTAssertEqual(store.preset(for:onePassword)?.name,"1Password")
        XCTAssertEqual(store.plan(action:.toggleLeftSidebar,bundleIdentifier:onePassword)?.shortcut,"cmd+shift+d")
        XCTAssertNotNil(KeyShortcut.parse("cmd+shift+d"))
        for action in [GestureAction.toggleRightSidebar,.nextTab,.previousTab,.newTab,.closeTab] { XCTAssertNil(store.plan(action:action,bundleIdentifier:onePassword),action.rawValue) }
    }
    @MainActor func testEnablingRemovedAppRestoresItsPreservedSettings() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PresetStore(file: directory.appendingPathComponent("overrides.json"))
        store.setOverride(.custom("cmd+shift+k"), action: .closeTab, bundleIdentifier: "com.example.App")
        store.removeApp(bundleIdentifier: "com.example.App")
        store.setEnabled(true, bundleIdentifier: "com.example.App")
        XCTAssertTrue(store.isEnabled(bundleIdentifier: "com.example.App"))
        XCTAssertFalse(store.isRemoved(bundleIdentifier: "com.example.App"))
        XCTAssertEqual(store.plan(action: .closeTab, bundleIdentifier: "com.example.App")?.shortcut, "cmd+shift+k")
    }
    func testShortcutParserAcceptsSingleKeysAndRejectsInvalidModifiers() {
        XCTAssertNil(KeyShortcut.parse("bad+t")); XCTAssertNil(KeyShortcut.parse("cmd+")); XCTAssertNil(KeyShortcut.parse("cmd+tt"))
        XCTAssertNotNil(KeyShortcut.parse("cmd+shift+]")); XCTAssertNotNil(KeyShortcut.parse("ctrl+tab"))
        // Single keys work too, for apps with single-key shortcuts.
        XCTAssertNotNil(KeyShortcut.parse("escape")); XCTAssertNotNil(KeyShortcut.parse("c")); XCTAssertNotNil(KeyShortcut.parse("\\")); XCTAssertNotNil(KeyShortcut.parse("shift+t"))
    }
    func testAXCommandIsImplicitUnlessNoCommandBitSet() {
        XCTAssertEqual(KeyShortcut.flagsFromAX(0),.maskCommand)
        XCTAssertEqual(KeyShortcut.flagsFromAX(1),[.maskCommand,.maskShift])
        XCTAssertEqual(KeyShortcut.flagsFromAX(12),.maskControl)
        XCTAssertEqual(KeyShortcut.flagsFromAX(8),[])
    }
    @MainActor func testEveryBundledFallbackParses() {
        let store = PresetStore(file:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        for preset in store.presets { for action in preset.actions.values { if let keys = action.shortcut { XCTAssertNotNil(KeyShortcut.parse(keys),"\(preset.name): \(keys)") } } }
    }
}
