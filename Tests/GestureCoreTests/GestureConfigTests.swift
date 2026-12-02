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
                 "com.figma.Desktop":{"name":"Figma","actions":{"closeTab":"off"}}}}
        ```
        - Pinch now uses three fingers.
        """
        let config = try GestureConfig.parse(reply)
        let changes = GestureConfig.changes(config, settings: settings, overrides: overrides(), presets: store.presets)
        XCTAssertEqual(changes.map { "\($0.section)|\($0.field)|\($0.from)|\($0.to)" }, [
            "Gestures|Fingers for pinch and spread|2|3",
            "Figma (com.figma.Desktop)|App|Not in your list|Added",
            "Figma (com.figma.Desktop)|Pinch in (close tab)|Default|Off",
            "Terminal (com.apple.Terminal)|Rotate right (next tab)|Default|⇧⌘]",
            "Terminal (com.apple.Terminal)|Pinch in (close tab)|⌘W|Default"
        ])
        let merged = GestureConfig.apply(config, to: overrides())
        XCTAssertEqual(merged["com.apple.Terminal"]?.actions, ["nextTab": .custom("cmd+shift+]")])
        XCTAssertEqual(merged["com.figma.Desktop"]?.name, "Figma")
        XCTAssertEqual(merged["com.figma.Desktop"]?.actions["closeTab"], .off)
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
        XCTAssertFalse(problems(#"{"version":1,"apps":{"com.figma.Desktop":{"actions":{"closeTab":"t"}}}}"#).isEmpty)
        XCTAssertFalse(problems(#"{"version":1,"apps":{"com.figma.Desktop":{"actions":{"closeTab":"shift+t"}}}}"#).isEmpty)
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

    @MainActor func testPromptListsActionsAppsAndCurrentSettings() {
        let store = PresetStore(file: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let prompt = GestureConfig.aiPrompt(settings: settings, overrides: overrides(), presets: store.presets)
        for action in GestureAction.allCases { XCTAssertTrue(prompt.contains("- \(action.rawValue): "), action.rawValue) }
        XCTAssertTrue(prompt.contains("Safari (com.apple.Safari): nextTab=cmd+shift+]"))
        XCTAssertTrue(prompt.contains("Terminal (com.apple.Terminal):") && prompt.contains("closeTab=off"))
        XCTAssertTrue(prompt.contains("\"com.example.App\""))
        XCTAssertTrue(prompt.hasSuffix("## What I want to change\n"))
    }

    @MainActor func testReplaceOverridesPersists() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("overrides.json")
        let store = PresetStore(file: file)
        store.replaceOverrides(overrides())
        XCTAssertEqual(PresetStore(file: file).overrides, overrides())
    }
}
