import Foundation

// A plain JSON view of a person's gesture settings, used for export, import and
// "Copy Prompt for AI". Import is a patch: anything a file leaves out stays as it is.
// Nothing here applies changes; callers show `changes` and apply only on confirmation.

public enum GestureSettingKey: String, CaseIterable, Comparable {
    case rotate, pinch, spreadToReopen, swipeLeft, swipeRight, threeFingerClick, threeFingerTap
    case pinchFingers, rotationDegreesPerTab, invertSidebars, continuousTabbing, tipTapSidebars

    public enum Kind: Equatable { case bool, int(ClosedRange<Int>), choice([String]) }
    public var kind: Kind {
        switch self {
        case .pinchFingers: return .int(2...3)
        case .rotationDegreesPerTab: return .int(20...45)
        default: return .bool
        }
    }
    public var title: String {
        switch self {
        case .rotate: return "2-finger rotate"
        case .pinch: return "Pinch and spread"
        case .spreadToReopen: return "Spread out to reopen a closed tab"
        case .swipeLeft: return "4-finger swipe left"
        case .swipeRight: return "4-finger swipe right"
        case .threeFingerClick: return "3-finger click opens links in new tabs"
        case .threeFingerTap: return "3-finger tap works too"
        case .pinchFingers: return "Fingers for pinch and spread"
        case .rotationDegreesPerTab: return "Rotation per tab"
        case .invertSidebars: return "Invert sidebar direction"
        case .continuousTabbing: return "Continuous tabbing"
        case .tipTapSidebars: return "Tip-tap for sidebars"
        }
    }
    public static func < (a: Self, b: Self) -> Bool { allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)! }
}

public enum GestureSettingValue: Equatable {
    case bool(Bool), int(Int), string(String)
    var json: Any {
        switch self { case .bool(let v): return v; case .int(let v): return v; case .string(let v): return v }
    }
    func display(for key: GestureSettingKey) -> String {
        switch self {
        case .bool(let v): return v ? "On" : "Off"
        case .int(let v): return key == .rotationDegreesPerTab ? "\(v)°" : "\(v)"
        case .string(let v): return v
        }
    }
}
public typealias GestureSettings = [GestureSettingKey: GestureSettingValue]

public struct AppConfigPatch: Equatable {
    public var name: String?
    public var enabled: Bool?
    public var removed: Bool?
    public var actions: [GestureAction: ActionOverride] = [:]
    /// A label to set, or "" to clear one. Kept only on actions that end up with a custom shortcut.
    public var labels: [GestureAction: String] = [:]
}

public struct GestureConfigImport: Equatable {
    public var settings: GestureSettings = [:]
    public var apps: [String: AppConfigPatch] = [:]
    /// Non-blocking notes, such as a shortcut that would quit the app.
    public var warnings: [String] = []
    /// The file is the whole desired state: apps it leaves out go back to their defaults
    /// (a preset app to its built-in behavior, an app the person added out of the list).
    public var complete = false
}

/// What the AI prompt says about each app in the person's list, so it can act on
/// requests like "remove apps I don't use" without asking.
public struct AppPromptStatus: Equatable {
    public var name: String
    public var installed: Bool
    public var lastUsed: Date?
    public init(name: String, installed: Bool, lastUsed: Date?) { self.name = name; self.installed = installed; self.lastUsed = lastUsed }
}

public struct GestureConfigChange: Equatable, Identifiable {
    public let section: String
    public let bundleIdentifier: String?
    public let field: String
    public let from: String
    public let to: String
    public var id: String { "\(bundleIdentifier ?? "settings")|\(field)" }
}

public struct GestureConfigError: Error, Equatable, LocalizedError {
    public let problems: [String]
    public var errorDescription: String? { problems.joined(separator: "\n") }
}

public enum GestureConfig {
    public static let format = "even-more-gestures/config"
    public static let version = 1
    static let maximumBytes = 1_000_000
    static let maximumApps = 500
    static let maximumProblems = 25

    /// The settings a fresh install starts with. Keep in step with `register(defaults:)` in AppModel.
    public static let factoryDefaults: GestureSettings = [
        .rotate: .bool(true), .pinch: .bool(true), .spreadToReopen: .bool(true), .swipeLeft: .bool(true), .swipeRight: .bool(true),
        .threeFingerClick: .bool(true), .threeFingerTap: .bool(true), .pinchFingers: .int(2), .rotationDegreesPerTab: .int(35),
        .invertSidebars: .bool(false), .continuousTabbing: .bool(true), .tipTapSidebars: .bool(false)
    ]

    // MARK: Export

    public static func export(settings: GestureSettings, overrides: [String: AppOverride], presets: [AppPreset]) -> Data {
        let presetNames = Dictionary(presets.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        var apps: [String: Any] = [:]
        for (bundle, item) in overrides {
            var entry: [String: Any] = ["enabled": item.enabled && !item.removed]
            if let name = presetNames[bundle] ?? item.name { entry["name"] = name }
            if item.removed { entry["removed"] = true }
            var actions: [String: String] = [:]
            for (key, value) in item.actions where GestureAction(rawValue: key) != nil {
                switch value {
                case .useDefault: continue
                case .off: actions[key] = "off"
                case .custom(let keys): actions[key] = keys
                }
            }
            if !actions.isEmpty { entry["actions"] = actions }
            var labels: [String: String] = [:]
            for action in GestureAction.allCases { if let label = item.label(for: action) { labels[action.rawValue] = label } }
            if !labels.isEmpty { entry["labels"] = labels }
            apps[bundle] = entry
        }
        var gestures: [String: Any] = [:]
        for (key, value) in settings { gestures[key.rawValue] = value.json }
        let root: [String: Any] = ["format": format, "version": version, "complete": true, "gestures": gestures, "apps": apps]
        return (try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
    }

    // MARK: Import

    /// Parses pasted or loaded text. Tolerates a surrounding ```json fence or a sentence of chat
    /// around the object, but nothing inside it: unknown keys, gestures, actions or bad shortcuts fail.
    public static func parse(_ text: String) throws -> GestureConfigImport {
        guard text.utf8.count <= maximumBytes else { throw GestureConfigError(problems: ["The file is larger than 1 MB, which is far too big for gesture settings."]) }
        guard let json = extractObject(text), let data = json.data(using: .utf8) else {
            throw GestureConfigError(problems: ["No JSON object found. Paste the whole JSON block from the reply, starting with { and ending with }."])
        }
        let root: Any
        do { root = try JSONSerialization.jsonObject(with: data) }
        catch { throw GestureConfigError(problems: ["This isn’t valid JSON: \((error as NSError).userInfo[NSDebugDescriptionErrorKey] as? String ?? error.localizedDescription)"]) }
        var problems: [String] = []
        var result = GestureConfigImport()
        guard let object = root as? [String: Any] else { throw GestureConfigError(problems: ["The top level must be a JSON object."]) }
        problems += unknownKeys(object, allowed: ["format", "version", "complete", "gestures", "apps"], at: "the top level")
        if let value = object["complete"] {
            if let flag = bool(value) { result.complete = flag } else { problems.append("\"complete\" must be true or false.") }
        }
        if let value = object["format"], (value as? String) != format { problems.append("\"format\" must be \"\(format)\".") }
        let versionNumber = object["version"] as? NSNumber
        if versionNumber == nil || isBool(versionNumber!) || versionNumber!.doubleValue != Double(version) {
            problems.append("\"version\" must be \(version).")
        }
        if let gestures = object["gestures"] {
            if let gestures = gestures as? [String: Any] { result.settings = parseSettings(gestures, problems: &problems) }
            else { problems.append("\"gestures\" must be an object.") }
        }
        if let apps = object["apps"] {
            if let apps = apps as? [String: Any] { result.apps = parseApps(apps, problems: &problems, warnings: &result.warnings) }
            else { problems.append("\"apps\" must be an object keyed by bundle identifier.") }
        }
        guard problems.isEmpty else { throw GestureConfigError(problems: Array(problems.prefix(maximumProblems))) }
        return result
    }

    static func extractObject(_ text: String) -> String? {
        var trimmed = text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
        if trimmed.hasPrefix("{") && trimmed.hasSuffix("}") { return trimmed }
        // A chat reply copied whole: use its first fenced code block.
        if let open = trimmed.range(of: "```"), let lineEnd = trimmed[open.upperBound...].firstIndex(of: "\n"),
           let close = trimmed.range(of: "```", range: lineEnd..<trimmed.endIndex) {
            trimmed = String(trimmed[lineEnd..<close.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let start = trimmed.firstIndex(of: "{"), let end = trimmed.lastIndex(of: "}"), start < end else { return nil }
        return String(trimmed[start...end])
    }

    private static func isBool(_ number: NSNumber) -> Bool { CFGetTypeID(number) == CFBooleanGetTypeID() }
    private static func bool(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, isBool(number) else { return nil }
        return number.boolValue
    }
    private static func unknownKeys(_ object: [String: Any], allowed: Set<String>, at place: String) -> [String] {
        object.keys.filter { !allowed.contains($0) }.sorted().map { "Unknown key \"\($0)\" in \(place). Allowed: \(allowed.sorted().joined(separator: ", "))." }
    }

    private static let legacyThreeFingerAction = "threeFingerAction"

    private static func parseSettings(_ object: [String: Any], problems: inout [String]) -> GestureSettings {
        var result: GestureSettings = [:]
        for name in object.keys.sorted() {
            let value = object[name]!
            // Retired setting: three fingers always middle-click now. Older exports still import.
            if name == legacyThreeFingerAction { continue }
            guard let key = GestureSettingKey(rawValue: name) else {
                problems.append("Unknown gesture setting \"\(name)\". Valid settings: \(GestureSettingKey.allCases.map(\.rawValue).joined(separator: ", ")).")
                continue
            }
            switch key.kind {
            case .bool:
                if let v = bool(value) { result[key] = .bool(v) } else { problems.append("gestures.\(name) must be true or false.") }
            case .int(let range):
                if let n = value as? NSNumber, !isBool(n), n.doubleValue == n.doubleValue.rounded(), range.contains(n.intValue) { result[key] = .int(n.intValue) }
                else { problems.append("gestures.\(name) must be a whole number from \(range.lowerBound) to \(range.upperBound).") }
            case .choice(let options):
                if let s = value as? String, options.contains(s) { result[key] = .string(s) }
                else { problems.append("gestures.\(name) must be one of: \(options.map { "\"\($0)\"" }.joined(separator: ", ")).") }
            }
        }
        return result
    }

    private static func parseApps(_ object: [String: Any], problems: inout [String], warnings: inout [String]) -> [String: AppConfigPatch] {
        if object.count > maximumApps { problems.append("Too many apps (\(object.count)). The limit is \(maximumApps)."); return [:] }
        var result: [String: AppConfigPatch] = [:]
        for bundle in object.keys.sorted() {
            guard isValidBundleIdentifier(bundle) else {
                problems.append("\"\(bundle.prefix(80))\" isn’t a valid bundle identifier, like com.apple.Safari.")
                continue
            }
            guard let entry = object[bundle] as? [String: Any] else { problems.append("apps.\(bundle) must be an object."); continue }
            problems += unknownKeys(entry, allowed: ["name", "enabled", "removed", "actions", "labels"], at: "apps.\(bundle)")
            var patch = AppConfigPatch()
            if let name = entry["name"] {
                if let name = name as? String, !name.isEmpty, name.count <= 200, name.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) { patch.name = name }
                else { problems.append("apps.\(bundle).name must be a short line of text.") }
            }
            for field in ["enabled", "removed"] {
                guard let raw = entry[field] else { continue }
                guard let value = bool(raw) else { problems.append("apps.\(bundle).\(field) must be true or false."); continue }
                if field == "enabled" { patch.enabled = value } else { patch.removed = value }
            }
            if patch.enabled == true && patch.removed == true { problems.append("apps.\(bundle) can’t be both enabled and removed.") }
            if let actions = entry["actions"] {
                if let actions = actions as? [String: Any] {
                    for name in actions.keys.sorted() {
                        guard let action = GestureAction(rawValue: name) else {
                            problems.append("Unknown action \"\(name)\" in apps.\(bundle).actions. Valid actions: \(GestureAction.allCases.map(\.rawValue).joined(separator: ", ")).")
                            continue
                        }
                        guard let text = actions[name] as? String else {
                            problems.append("apps.\(bundle).actions.\(name) must be \"default\", \"off\" or a shortcut like \"cmd+shift+k\".")
                            continue
                        }
                        switch text.trimmingCharacters(in: .whitespaces).lowercased() {
                        case "default": patch.actions[action] = .useDefault
                        case "off": patch.actions[action] = .off
                        default:
                            if let keys = canonicalShortcut(text) {
                                patch.actions[action] = .custom(keys)
                                if let risk = riskyShortcuts[keys] {
                                    warnings.append("\(displayName(patch.name, bundle)): \(action.configLabel) is set to \(KeyShortcut.display(keys)), which \(risk).")
                                }
                            } else {
                                problems.append("apps.\(bundle).actions.\(name): \"\(text.prefix(40))\" isn’t a usable shortcut. Use optional modifiers cmd, ctrl, alt, shift plus one key or tab, return, escape, space, delete, left, right, up, down. Example: \"cmd+shift+k\".")
                            }
                        }
                    }
                } else { problems.append("apps.\(bundle).actions must be an object.") }
            }
            if let labels = entry["labels"] {
                if let labels = labels as? [String: Any] {
                    for name in labels.keys.sorted() {
                        guard let action = GestureAction(rawValue: name) else {
                            problems.append("Unknown action \"\(name)\" in apps.\(bundle).labels.")
                            continue
                        }
                        guard let text = labels[name] as? String, text.isEmpty || ShortcutLabel.isValid(text) else {
                            problems.append("apps.\(bundle).labels.\(name) must be one line of text, up to \(ShortcutLabel.maximumLength) characters, or \"\" to clear it.")
                            continue
                        }
                        patch.labels[action] = text.trimmingCharacters(in: .whitespaces)
                    }
                } else { problems.append("apps.\(bundle).labels must be an object.") }
            }
            result[bundle] = patch
        }
        return result
    }

    static let riskyShortcuts: [String: String] = [
        "cmd+q": "quits the app",
        "cmd+alt+q": "quits the app and closes its windows",
        "cmd+shift+q": "logs you out of macOS",
        "cmd+alt+shift+q": "logs you out of macOS without asking",
        "cmd+ctrl+q": "locks your screen",
        "cmd+alt+escape": "opens Force Quit",
        "cmd+delete": "moves the selection to the Trash in Finder",
        "cmd+alt+delete": "deletes the selection immediately in Finder",
        "cmd+shift+delete": "empties the Trash in Finder"
    ]

    static func isValidBundleIdentifier(_ text: String) -> Bool {
        guard (3...255).contains(text.utf8.count), text.contains("."), !text.hasPrefix("."), !text.hasSuffix("."), !text.contains("..") else { return false }
        return text.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "." || $0 == "-" || $0 == "_" }
    }

    /// "Command + Shift + K" → "cmd+shift+k". Returns nil unless the result is a shortcut the app can send.
    public static func canonicalShortcut(_ text: String) -> String? {
        let compact = text.lowercased().filter { !$0.isWhitespace }
        guard !compact.isEmpty, compact.count <= 40 else { return nil }
        let parts = compact.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        guard let rawKey = parts.last, !rawKey.isEmpty else { return nil }
        let modifierNames = ["cmd": "cmd", "command": "cmd", "ctrl": "ctrl", "control": "ctrl", "alt": "alt", "option": "alt", "opt": "alt", "shift": "shift"]
        var modifiers = Set<String>()
        for part in parts.dropLast() {
            guard let name = modifierNames[part] else { return nil }
            modifiers.insert(name)
        }
        let keyAliases = ["esc": "escape", "enter": "return", "backspace": "delete", "spacebar": "space", "arrowleft": "left", "arrowright": "right", "arrowup": "up", "arrowdown": "down"]
        let key = keyAliases[rawKey] ?? rawKey
        let result = (["cmd", "ctrl", "alt", "shift"].filter(modifiers.contains) + [key]).joined(separator: "+")
        return KeyShortcut.parse(result) == nil ? nil : result
    }

    // MARK: Preview and apply

    public static func changes(_ config: GestureConfigImport, settings: GestureSettings, overrides: [String: AppOverride], presets: [AppPreset]) -> [GestureConfigChange] {
        var result: [GestureConfigChange] = []
        for key in config.settings.keys.sorted() {
            let new = config.settings[key]!
            guard let old = settings[key], old != new else { continue }
            result.append(.init(section: "Gestures", bundleIdentifier: nil, field: key.title, from: old.display(for: key), to: new.display(for: key)))
        }
        let presetNames = Dictionary(presets.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let merged = apply(config, to: overrides)
        let bundles = config.complete ? Set(config.apps.keys).union(overrides.keys) : Set(config.apps.keys)
        let sortedBundles = bundles.sorted {
            let a = presetNames[$0] ?? config.apps[$0]?.name ?? overrides[$0]?.name ?? $0, b = presetNames[$1] ?? config.apps[$1]?.name ?? overrides[$1]?.name ?? $1
            return a.localizedCaseInsensitiveCompare(b) == .orderedAscending
        }
        for bundle in sortedBundles {
            let before = overrides[bundle], after = merged[bundle] ?? AppOverride()
            let section = displayName(presetNames[bundle] ?? before?.name ?? config.apps[bundle]?.name, bundle)
            func add(_ field: String, _ from: String, _ to: String) {
                if from != to { result.append(.init(section: section, bundleIdentifier: bundle, field: field, from: from, to: to)) }
            }
            if presetNames[bundle] == nil && (before == nil || before?.removed == true) && !after.removed && merged[bundle] != nil {
                add("App", "Not in your list", "Added")
            }
            if presetNames[bundle] == nil, let before, !before.removed, merged[bundle] == nil {
                add("App", "In your list", "Removed")
                continue
            }
            add("Gestures in this app", status(before), status(after))
            for action in GestureAction.allCases {
                add(action.configLabel, describe(before, action), describe(after, action))
            }
        }
        return result
    }

    /// Returns the overrides with the import merged in. Fields the import leaves out are kept.
    public static func apply(_ config: GestureConfigImport, to overrides: [String: AppOverride]) -> [String: AppOverride] {
        var result = config.complete ? overrides.filter { config.apps[$0.key] != nil } : overrides
        for (bundle, patch) in config.apps {
            var item = result[bundle] ?? AppOverride(name: patch.name)
            if item.name == nil { item.name = patch.name }
            if let enabled = patch.enabled { item.enabled = enabled; if enabled { item.removed = false } }
            if let removed = patch.removed { item.removed = removed; if removed { item.enabled = false } }
            for (action, value) in patch.actions {
                if value == .useDefault { item.actions.removeValue(forKey: action.rawValue) } else { item.actions[action.rawValue] = value }
            }
            for (action, label) in patch.labels {
                if label.isEmpty { item.labels.removeValue(forKey: action.rawValue) } else { item.labels[action.rawValue] = label }
            }
            item.pruneLabels()
            result[bundle] = item
        }
        return result
    }

    private static func status(_ item: AppOverride?) -> String {
        guard let item else { return "On" }
        return item.removed ? "Removed from list" : item.enabled ? "On" : "Off"
    }
    private static func describe(_ item: AppOverride?, _ action: GestureAction) -> String {
        switch item?.actions[action.rawValue] ?? .useDefault {
        case .useDefault: return "Default"
        case .off: return "Off"
        case .custom(let keys): return item?.label(for: action).map { "\(KeyShortcut.display(keys)) (\($0))" } ?? KeyShortcut.display(keys)
        }
    }
    static func displayName(_ name: String?, _ bundle: String) -> String { name.map { "\($0) (\(bundle))" } ?? bundle }

    // MARK: Prompt

    public static func aiPrompt(settings: GestureSettings, overrides: [String: AppOverride], presets: [AppPreset], apps: [String: AppPromptStatus] = [:]) -> String {
        let current = String(data: export(settings: settings, overrides: overrides, presets: presets), encoding: .utf8) ?? "{}"
        let presetIDs = Set(presets.map(\.id))
        let day = DateFormatter(); day.dateFormat = "yyyy-MM-dd"; day.locale = Locale(identifier: "en_US_POSIX")
        let appLines = apps.sorted { $0.value.name.localizedCaseInsensitiveCompare($1.value.name) == .orderedAscending }.map { bundle, status -> String in
            let kind = presetIDs.contains(bundle) ? "preset" : "added by me"
            let installed = status.installed ? "installed" : "not installed"
            let used = status.lastUsed.map { "last opened \(day.string(from: $0))" } ?? "no last-opened date"
            let state = overrides[bundle].map { $0.removed ? "removed from list" : $0.enabled ? "on" : "off" } ?? "on"
            return "- \(status.name) (\(bundle)): \(kind), \(installed), \(used), \(state)"
        }.joined(separator: "\n")
        let defaultLines = factoryDefaults.keys.sorted().map { "- \($0.rawValue): \(factoryDefaults[$0]!.json)" }.joined(separator: "\n")
        let actionLines = GestureAction.allCases.map { "- \($0.rawValue): \($0.configLabel)" }.joined(separator: "\n")
        let presetLines = presets.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }.map { preset in
            let actions = GestureAction.allCases.map { action -> String in
                let off = ([.nextTab, .previousTab].contains(action) && !preset.rotateEnabled) || (action == .closeTab && !preset.closeEnabled)
                guard !off, let plan = preset.actions[action.rawValue] else { return "\(action.rawValue)=off" }
                if let keys = plan.shortcut { return "\(action.rawValue)=\(keys)" }
                return "\(action.rawValue)=menu \(plan.menuPaths.first?.joined(separator: " > ") ?? "?")"
            }
            return "- \(preset.name) (\(preset.bundleIdentifier)): \(actions.joined(separator: ", "))"
        }.joined(separator: "\n")
        return """
        You are helping me change my settings for Even More Gestures, a macOS app that turns trackpad gestures into actions in each app. I pasted this without adding a request, so start the conversation:

        1. In a few short bullets, summarize my current settings from "My current settings" below: which gestures are on, the pinch fingers and rotation step, and any apps I've customized (turned off, removed, or given custom shortcuts or labels). Use plain words, not JSON keys.
        2. Ask what I'd like to change. Offer 3 or 4 example requests that fit my settings, like "turn off pinch in Figma", "make swipe left open Slack's sidebar with cmd+shift+d, labeled Toggle sidebar", "switch pinch to 3 fingers", "remove apps I haven't opened in 3 months" or "set everything back to defaults".
        3. Don't write any JSON yet. Wait for my answer. Ask a short question if anything is unclear, such as an app's bundle identifier.
        4. Once I've said what I want, reply with the complete JSON to import, in one ```json code block, then one line per change saying what it does. I'll paste it back into the app, which shows every change before applying it.

        ## Rules for the JSON
        - Top level: {"format": "\(format)", "version": \(version), "complete": true, "gestures": {...}, "apps": {...}}. No other keys are allowed anywhere; the app rejects unknown keys.
        - Always reply with the complete config, not just the changes: start from "My current settings", apply what I asked, and include every gesture setting and every app entry I keep. Keep "complete": true. The app shows me every difference before applying it.
        - Leaving an app out of "apps" resets it: a preset app goes back to its built-in behavior and stays in my list; an app I added leaves my list. To hide a preset app from my list, keep it with "removed": true.
        - To undo one customization, drop that action (or set it to "default").
        - "apps" is keyed by the app's macOS bundle identifier (for example com.figma.Desktop). Use the exact identifier; if you aren't sure of it, say so and ask me to check with: osascript -e 'id of app "AppName"'
        - Each app may have "name" (text), "enabled" (true/false: gestures on in that app), "removed" (true hides it from the Apps list), "actions" and "labels".
        - "actions" maps an action key to "default" (the built-in behavior), "off", or a keyboard shortcut the gesture should press.
        - "labels" maps an action key to a short name for its custom shortcut, shown in the app instead of just the keys, like "Pop out compose". One line, up to \(ShortcutLabel.maximumLength) characters. Labels only apply to actions set to a shortcut; "" clears one.
        - Shortcuts are lowercase and joined with +: optional modifiers cmd, ctrl, alt, shift, then one key: a single character, or tab, return, escape, space, delete, left, right, up, down. Examples: "cmd+w", "cmd+shift+]", "ctrl+tab", "alt+cmd+left", "escape", "c". A key without cmd, ctrl or alt (other than escape) is skipped while a text field has focus, so it suits apps with single-key shortcuts. Function keys, mouse buttons, scripts and menu paths aren't supported.
        - Gestures are fixed to actions: you can change what each one does in an app, but not add new gestures.

        ## Actions (gesture: what it does by default)
        \(actionLines)
        reopenClosedTab fires when you spread out right after closing a tab; otherwise spreading out fires newTab. With "invertSidebars": true, swiping left fires toggleRightSidebar and swiping right fires toggleLeftSidebar.

        ## Global "gestures" settings
        - rotate, pinch, spreadToReopen, swipeLeft, swipeRight, threeFingerClick, threeFingerTap, invertSidebars, continuousTabbing, tipTapSidebars: true or false
        - continuousTabbing: true lets one rotation switch several tabs (and holding after a big turn keeps going); false switches one tab per rotation
        - pinchFingers: 2 or 3
        - rotationDegreesPerTab: whole number from 20 to 45
        - threeFingerTap only works while threeFingerClick is true; both send a middle click
        - tipTapSidebars: false (default) means a 4-finger swipe toggles sidebars; true means sidebars toggle with a 4-finger tip-tap (rest 3 fingers, tap a 4th to their left or right) and 4-finger swipes are left to macOS. invertSidebars only applies to swipes
        - swipeLeft and swipeRight are one "4-finger swipe" toggle in the app: always set them to the same value

        ## Factory defaults for "gestures"
        "Set everything back to defaults" means these gesture values and "apps": {} (every preset app back to its built-in behavior, apps I added removed).
        \(defaultLines)

        ## Apps in my list
        Preset apps that aren't installed are left out. Use this for requests like "remove apps I don't use".
        \(appLines.isEmpty ? "(none)" : appLines)

        ## Built-in defaults for known apps
        Apps not listed here only get rotate to switch tabs, through the Window menu.
        \(presetLines)

        ## My current settings
        ```json
        \(current)
        ```
        """
    }
}

public extension GestureAction {
    /// The gesture and its default meaning, without depending on the invert setting.
    var configLabel: String {
        switch self {
        case .nextTab: return "Rotate right (next tab)"
        case .previousTab: return "Rotate left (previous tab)"
        case .closeTab: return "Pinch in (close tab)"
        case .newTab: return "Spread out (new tab)"
        case .reopenClosedTab: return "Spread out after closing (reopen closed tab)"
        case .toggleLeftSidebar: return "Swipe left (left sidebar)"
        case .toggleRightSidebar: return "Swipe right (right sidebar)"
        }
    }
}

public extension KeyShortcut {
    /// "cmd+shift+k" → "⌘⇧K".
    static func display(_ keys: String) -> String {
        let names = ["left": "←", "right": "→", "up": "↑", "down": "↓", "tab": "Tab", "return": "Return", "escape": "Esc", "space": "Space", "delete": "Delete"]
        let parts = keys.lowercased().split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        guard let key = parts.last else { return keys }
        let symbols = ["cmd": "⌘", "command": "⌘", "ctrl": "⌃", "control": "⌃", "alt": "⌥", "option": "⌥", "shift": "⇧"]
        let order = ["⌃", "⌥", "⇧", "⌘"]
        let mods = Set(parts.dropLast().compactMap { symbols[$0] })
        return order.filter(mods.contains).joined() + (names[key] ?? key.uppercased())
    }
}
