import XCTest
@testable import GestureCore

final class GestureConfigTests: XCTestCase {
    private let settings: GestureSettings = [
        .rotate: .bool(true), .pinch: .bool(true), .spreadToReopen: .bool(true), .swipeLeft: .bool(true), .swipeRight: .bool(true),
        .threeFingerClick: .bool(true), .threeFingerTap: .bool(false), .pinchFingers: .int(2), .rotationDegreesPerTab: .int(30),
        .invertSidebars: .bool(false)
    ]
    private func overrides() -> [String: AppOverride] {
        var terminal = AppOverride(); terminal.actions["closeTab"] = .custom("cmd+w")
        var custom = AppOverride(name: "Example"); custom.enabled = false; custom.actions["newTab"] = .off
        var removed = AppOverride(name: "Gone"); removed.enabled = false; removed.removed = true
        return ["com.apple.Terminal": terminal, "com.example.App": custom, "com.example.Gone": removed]
    }
    private func problems(_ text: String) -> [String] {
        do { _ = try GestureConfig.parse(text); return [] } catch let error as GestureConfigError { return error.problems } catch { return ["\(error)"] }
    }

    @MainActor func testExportRoundTripsWithNoChanges() throws {
        let store = PresetStore(file: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let data = GestureConfig.export(settings: settings, overrides: overrides(), presets: store.presets)
        let config = try GestureConfig.parse(String(decoding: data, as: UTF8.self))
        XCTAssertEqual(GestureConfig.changes(config, settings: settings, overrides: overrides(), presets: store.presets), [])
        XCTAssertEqual(GestureConfig.apply(config, to: overrides()).mapValues(\.actions), overrides().mapValues(\.actions))
        XCTAssertEqual(GestureConfig.apply(config, to: [:])["com.example.Gone"]?.removed, true)
    }

    @MainActor func testPatchChangesOnlyWhatItNames() throws {
        let store = PresetStore(file: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let reply = """
        Sure! Here’s the JSON:
        ```json
        {"format":"even-more-gestures/config","version":1,
         "gestures":{"pinchFingers":3,"rotate":true},
         "apps":{"com.apple.Terminal":{"actions":{"closeTab":"default","nextTab":"Command + Shift + ]"}},
                 "com.example.Sketchpad":{"name":"Sketchpad","actions":{"closeTab":"off"}}}}
        ```
        - Pinch now uses three fingers.
        """
        // Sketchpad is a made-up app so it never collides with a shipped preset (Figma became one in 1.0.1).
        XCTAssertNil(store.preset(for: "com.example.Sketchpad"))
        let config = try GestureConfig.parse(reply)
        let changes = GestureConfig.changes(config, settings: settings, overrides: overrides(), presets: store.presets)
        XCTAssertEqual(changes.map { "\($0.section)|\($0.field)|\($0.from)|\($0.to)" }, [
            "Gestures|Fingers for pinch and spread|2|3",
            "Sketchpad (com.example.Sketchpad)|App|Not in your list|Added",
            "Sketchpad (com.example.Sketchpad)|Pinch in (close tab)|Default|Off",
            "Terminal (com.apple.Terminal)|Rotate right (next tab)|Default|⇧⌘]",
            "Terminal (com.apple.Terminal)|Pinch in (close tab)|⌘W|Default"
        ])
        let merged = GestureConfig.apply(config, to: overrides())
        XCTAssertEqual(merged["com.apple.Terminal"]?.actions, ["nextTab": .custom("cmd+shift+]")])
        XCTAssertEqual(merged["com.example.Sketchpad"]?.name, "Sketchpad")
        XCTAssertEqual(merged["com.example.Sketchpad"]?.actions["closeTab"], .off)
        XCTAssertEqual(merged["com.example.App"], overrides()["com.example.App"], "Apps the import leaves out are untouched")
    }

    func testOlderExportsWithTheRetiredThreeFingerActionStillImport() throws {
        for value in ["\"middleClick\"", "\"optionClick\""] {
            let config = try GestureConfig.parse(#"{"version":1,"gestures":{"threeFingerAction":"# + value + #","pinch":false}}"#)
            XCTAssertEqual(config.settings, [.pinch: .bool(false)])
        }
    }

    func testRejectsUnknownKeysGesturesActionsAndBadValues() {
        XCTAssertEqual(problems(#"{"version":1,"apps":{},"theme":"dark"}"#).count, 1)
        XCTAssertTrue(problems(#"{"apps":{}}"#).contains { $0.contains("\"version\"") })
        XCTAssertFalse(problems(#"{"version":true}"#).isEmpty)
        XCTAssertFalse(problems(#"{"version":1,"format":"other"}"#).isEmpty)
        XCTAssertFalse(problems(#"{"version":1,"gestures":{"shake":true}}"#).isEmpty)
        XCTAssertFalse(problems(#"{"version":1,"gestures":{"pinch":"yes"}}"#).isEmpty)
        XCTAssertFalse(problems(#"{"version":1,"gestures":{"pinch":1}}"#).isEmpty)
        XCTAssertFalse(problems(#"{"version":1,"gestures":{"pinchFingers":4}}"#).isEmpty)
        XCTAssertFalse(problems(#"{"version":1,"gestures":{"rotationDegreesPerTab":30.5}}"#).isEmpty)
        XCTAssertFalse(problems(#"{"version":1,"apps":{"Figma":{}}}"#).isEmpty)
        XCTAssertFalse(problems(#"{"version":1,"apps":{"com.figma.Desktop":{"actions":{"zoomIn":"cmd+="}}}}"#).isEmpty)
        // Single keys are allowed, for apps with single-key shortcuts.
        XCTAssertTrue(problems(#"{"version":1,"apps":{"com.figma.Desktop":{"actions":{"closeTab":"t"}}}}"#).isEmpty)
        XCTAssertTrue(problems(#"{"version":1,"apps":{"com.figma.Desktop":{"actions":{"closeTab":"shift+t"}}}}"#).isEmpty)
        XCTAssertFalse(problems(#"{"version":1,"apps":{"com.figma.Desktop":{"actions":{"closeTab":"hyper+t"}}}}"#).isEmpty)
        XCTAssertFalse(problems(#"{"version":1,"apps":{"com.figma.Desktop":{"actions":{"closeTab":"cmd+f13"}}}}"#).isEmpty)
        XCTAssertFalse(problems(#"{"version":1,"apps":{"com.figma.Desktop":{"actions":{"closeTab":true}}}}"#).isEmpty)
        XCTAssertFalse(problems(#"{"version":1,"apps":{"com.figma.Desktop":{"enabled":true,"removed":true}}}"#).isEmpty)
        XCTAssertFalse(problems(#"{"version":1,"apps":{"com.figma.Desktop":{"script":"rm -rf"}}}"#).isEmpty)
        XCTAssertFalse(problems("not json at all").isEmpty)
        XCTAssertFalse(problems(String(repeating: " ", count: 1_000_001) + "{}").isEmpty)
        XCTAssertTrue(problems(#"{"version":1}"#).isEmpty)
    }

    func testShortcutsAreCanonicalAndRiskyOnesWarn() throws {
        XCTAssertEqual(GestureConfig.canonicalShortcut("Shift+Cmd+K"), "cmd+shift+k")
        XCTAssertEqual(GestureConfig.canonicalShortcut("option + command + left"), "cmd+alt+left")
        XCTAssertEqual(GestureConfig.canonicalShortcut("ctrl+esc"), "ctrl+escape")
        XCTAssertNil(GestureConfig.canonicalShortcut("⌘K"))
        XCTAssertNil(GestureConfig.canonicalShortcut("cmd+"))
        let config = try GestureConfig.parse(#"{"version":1,"apps":{"com.figma.Desktop":{"actions":{"closeTab":"cmd+q"}}}}"#)
        XCTAssertEqual(config.warnings.count, 1)
        XCTAssertEqual(KeyShortcut.display("alt+cmd+left"), "⌥⌘←")
    }

    @MainActor func testShortcutLabelsExportImportAndOnlyStickToCustomShortcuts() throws {
        let store = PresetStore(file: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var mail = AppOverride(); mail.actions["newTab"] = .custom("cmd+shift+c"); mail.labels["newTab"] = "Pop out compose"
        let data = GestureConfig.export(settings: settings, overrides: ["com.apple.mail": mail], presets: store.presets)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("Pop out compose"))
        let config = try GestureConfig.parse(String(decoding: data, as: UTF8.self))
        XCTAssertEqual(GestureConfig.apply(config, to: [:])["com.apple.mail"]?.label(for: .newTab), "Pop out compose")

        // A label on an action without a custom shortcut is dropped; "" clears one.
        let patch = try GestureConfig.parse(#"{"version":1,"apps":{"com.apple.mail":{"labels":{"newTab":"","closeTab":"Nope"}}}}"#)
        let merged = GestureConfig.apply(patch, to: ["com.apple.mail": mail])["com.apple.mail"]
        XCTAssertNil(merged?.label(for: .newTab))
        XCTAssertEqual(merged?.labels, [:])
        XCTAssertEqual(GestureConfig.changes(patch, settings: settings, overrides: ["com.apple.mail": mail], presets: store.presets).map(\.to), ["⇧⌘C"])

        XCTAssertFalse(problems(#"{"version":1,"apps":{"com.apple.mail":{"labels":{"newTab":"\#(String(repeating: "x", count: 41))"}}}}"#).isEmpty)
        XCTAssertFalse(problems(#"{"version":1,"apps":{"com.apple.mail":{"labels":{"newTab":"two\nlines"}}}}"#).isEmpty)
        XCTAssertFalse(problems(#"{"version":1,"apps":{"com.apple.mail":{"labels":{"swipeUp":"x"}}}}"#).isEmpty)
        XCTAssertEqual(ShortcutLabel.clean("  Pop out\ncompose  "), "Pop outcompose")
        XCTAssertNil(ShortcutLabel.clean("   "))
    }

    @MainActor func testOverridesWithoutLabelsStillDecode() throws {
        let decoded = try JSONDecoder().decode(AppOverride.self, from: Data(#"{"enabled":true,"actions":{}}"#.utf8))
        XCTAssertEqual(decoded.labels, [:])
    }

    @MainActor func testCompleteImportResetsAppsItLeavesOut() throws {
        let store = PresetStore(file: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        // "Set everything back to defaults": factory gestures and no app entries.
        var gestures: [String: Any] = [:]
        for (key, value) in GestureConfig.factoryDefaults { gestures[key.rawValue] = value.json }
        let json = try JSONSerialization.data(withJSONObject: ["format": GestureConfig.format, "version": 1, "complete": true, "gestures": gestures, "apps": [String: Any]()])
        let config = try GestureConfig.parse(String(decoding: json, as: UTF8.self))
        XCTAssertTrue(config.complete)
        XCTAssertEqual(GestureConfig.apply(config, to: overrides()), [:])
        let changes = GestureConfig.changes(config, settings: settings, overrides: overrides(), presets: store.presets)
        XCTAssertTrue(changes.contains { $0.bundleIdentifier == "com.apple.Terminal" && $0.to == "Default" })
        XCTAssertTrue(changes.contains { $0.bundleIdentifier == "com.example.App" && $0.field == "App" && $0.to == "Removed" })
        XCTAssertTrue(changes.contains { $0.field == GestureSettingKey.rotationDegreesPerTab.title && $0.to == "35°" })

        // Without "complete", leaving apps out keeps them, as before.
        let patch = try GestureConfig.parse(#"{"version":1,"apps":{}}"#)
        XCTAssertEqual(GestureConfig.apply(patch, to: overrides()), overrides())
    }

    @MainActor func testPromptHasFactoryDefaultsAndAppStatus() {
        let store = PresetStore(file: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let used = ISO8601DateFormatter().date(from: "2026-11-20T12:00:00Z")!
        let prompt = GestureConfig.aiPrompt(settings: settings, overrides: overrides(), presets: store.presets, apps: [
            "com.example.App": AppPromptStatus(name: "Example", installed: false, lastUsed: nil),
            "com.apple.Terminal": AppPromptStatus(name: "Terminal", installed: true, lastUsed: used)
        ])
        XCTAssertTrue(prompt.contains("- rotationDegreesPerTab: 35"))
        XCTAssertTrue(prompt.contains("- Example (com.example.App): added by me, not installed, no last-opened date, off"))
        XCTAssertTrue(prompt.contains("- Terminal (com.apple.Terminal): preset, installed, last opened 2026-11-2"))
        XCTAssertTrue(prompt.contains("\"complete\": true"))
    }

    @MainActor func testPromptListsActionsAppsAndCurrentSettings() {
        let store = PresetStore(file: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let prompt = GestureConfig.aiPrompt(settings: settings, overrides: overrides(), presets: store.presets)
        for action in GestureAction.allCases { XCTAssertTrue(prompt.contains("- \(action.rawValue): "), action.rawValue) }
        XCTAssertTrue(prompt.contains("Safari (com.apple.Safari): nextTab=cmd+shift+]"))
        XCTAssertTrue(prompt.contains("Terminal (com.apple.Terminal):") && prompt.contains("closeTab=off"))
        XCTAssertTrue(prompt.contains("\"com.example.App\""))
        // Pasted as is, the prompt has the AI summarize and ask first, with no blank request at the end.
        XCTAssertFalse(prompt.contains("## What I want to change"))
        XCTAssertTrue(prompt.contains("Ask what I'd like to change"))
        XCTAssertTrue(prompt.hasSuffix("```"))
    }

    @MainActor func testReplaceOverridesPersists() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("overrides.json")
        let store = PresetStore(file: file)
        store.replaceOverrides(overrides())
        XCTAssertEqual(PresetStore(file: file).overrides, overrides())
    }
}
