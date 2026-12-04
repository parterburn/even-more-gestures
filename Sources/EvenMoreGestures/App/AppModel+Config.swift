import AppKit
import UniformTypeIdentifiers
import GestureCore

struct ImportReview: Identifiable {
    let id = UUID()
    let config: GestureConfigImport?
    let changes: [GestureConfigChange]
    let warnings: [String]
    let errors: [String]
}
struct ConfigSnapshot {
    let overrides: [String: AppOverride]
    let settings: GestureSettings
}

/// Export, import and "Copy Prompt for AI". No network: text moves only through the
/// clipboard or files the person picks, and imports apply only after they confirm a preview.
extension AppModel {
    var gestureSettings: GestureSettings {
        [.rotate: .bool(rotateEnabled), .pinch: .bool(pinchEnabled), .spreadToReopen: .bool(undoEnabled),
         .swipeLeft: .bool(leftEnabled), .swipeRight: .bool(rightEnabled),
         .threeFingerClick: .bool(threeFingerClick), .threeFingerTap: .bool(threeFingerTap),
         .pinchFingers: .int(pinchFingerCount), .rotationDegreesPerTab: .int(Int(rotationStep.rounded())),
         .invertSidebars: .bool(invert),
         .continuousTabbing: .bool(continuousTabbing), .commandForSidebars: .bool(commandForSidebars)]
    }
    private func applySettings(_ settings: GestureSettings) {
        for key in settings.keys.sorted() {
            switch (key, settings[key]!) {
            case (.rotate, .bool(let v)): if rotateEnabled != v { rotateEnabled = v }
            case (.pinch, .bool(let v)): if pinchEnabled != v { pinchEnabled = v }
            case (.spreadToReopen, .bool(let v)): if undoEnabled != v { undoEnabled = v }
            case (.swipeLeft, .bool(let v)): if leftEnabled != v { leftEnabled = v }
            case (.swipeRight, .bool(let v)): if rightEnabled != v { rightEnabled = v }
            case (.threeFingerClick, .bool(let v)): if threeFingerClick != v { threeFingerClick = v }
            case (.threeFingerTap, .bool(let v)): if threeFingerTap != v { threeFingerTap = v }
            case (.invertSidebars, .bool(let v)): if invert != v { invert = v }
            case (.continuousTabbing, .bool(let v)): if continuousTabbing != v { continuousTabbing = v }
            case (.commandForSidebars, .bool(let v)): if commandForSidebars != v { commandForSidebars = v }
            case (.pinchFingers, .int(let v)) where [2, 3].contains(v): if pinchFingerCount != v { pinchFingerCount = v }
            case (.rotationDegreesPerTab, .int(let v)) where (20...45).contains(v): if Int(rotationStep.rounded()) != v { rotationStep = Double(v) }
            default: break
            }
        }
        // One toggle covers both swipe directions; an import that splits them turns both on.
        if leftEnabled != rightEnabled { swipeEnabled = true }
    }

    func copyAIPrompt() {
        let prompt = GestureConfig.aiPrompt(settings: gestureSettings, overrides: store.overrides, presets: store.presets, apps: promptAppStatus())
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(prompt, forType: .string)
        configNotice = "Prompt copied. Paste it into an AI assistant, then copy the reply and choose Import from Clipboard."
    }
    /// Apps in the list, with whether each is installed and when it was last opened (from Spotlight).
    private func promptAppStatus() -> [String: AppPromptStatus] {
        var result: [String: AppPromptStatus] = [:]
        let presetNames = Dictionary(store.presets.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        for bundle in Set(apps.map(\.id)).union(store.overrides.keys) {
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)
            let name = presetNames[bundle] ?? store.overrides[bundle]?.name ?? url?.deletingPathExtension().lastPathComponent ?? bundle
            let lastUsed = url.flatMap { NSMetadataItem(url: $0)?.value(forAttribute: "kMDItemLastUsedDate") as? Date }
            result[bundle] = AppPromptStatus(name: name, installed: url != nil, lastUsed: lastUsed)
        }
        return result
    }
    func exportSettings() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Even More Gestures Settings.json"
        panel.prompt = "Export"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try GestureConfig.export(settings: gestureSettings, overrides: store.overrides, presets: store.presets).write(to: url, options: .atomic)
            configNotice = "Exported to \(url.lastPathComponent)."
        } catch { issue = "Could not export settings: \(error.localizedDescription)" }
    }
    func importFromClipboard() {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else {
            importReview = ImportReview(config: nil, changes: [], warnings: [], errors: ["The clipboard has no text. Copy the AI assistant’s reply first."])
            return
        }
        review(text)
    }
    func importFromFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, .plainText]
        panel.canChooseDirectories = false; panel.allowsMultipleSelection = false; panel.prompt = "Review"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= 1_000_000, let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else {
            importReview = ImportReview(config: nil, changes: [], warnings: [], errors: ["Could not read \(url.lastPathComponent) as a UTF-8 text file under 1 MB."])
            return
        }
        review(text)
    }
    func review(_ text: String) {
        do {
            let config = try GestureConfig.parse(text)
            let changes = GestureConfig.changes(config, settings: gestureSettings, overrides: store.overrides, presets: store.presets)
            var warnings = config.warnings
            let changedApps = Set(changes.compactMap(\.bundleIdentifier))
            for bundle in changedApps.sorted() where NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) == nil {
                warnings.append("\(bundle) isn’t installed on this Mac. Check that the bundle identifier is right; these settings apply if you install it later.")
            }
            importReview = ImportReview(config: config, changes: changes, warnings: warnings, errors: [])
        } catch let error as GestureConfigError {
            importReview = ImportReview(config: nil, changes: [], warnings: [], errors: error.problems)
        } catch {
            importReview = ImportReview(config: nil, changes: [], warnings: [], errors: [error.localizedDescription])
        }
    }
    func applyImport(_ review: ImportReview) {
        importReview = nil
        guard let config = review.config, !review.changes.isEmpty else { return }
        // Re-diff against current state, in case settings changed while the preview was open.
        guard GestureConfig.changes(config, settings: gestureSettings, overrides: store.overrides, presets: store.presets) == review.changes else {
            issue = "Your settings changed while the preview was open. Import again to see an up-to-date preview."
            return
        }
        importUndo = ConfigSnapshot(overrides: store.overrides, settings: gestureSettings)
        store.replaceOverrides(GestureConfig.apply(config, to: store.overrides))
        applySettings(config.settings)
        reloadApps()
        configNotice = "Applied \(review.changes.count) \(review.changes.count == 1 ? "change" : "changes")."
    }
    func undoImport() {
        guard let snapshot = importUndo else { return }
        importUndo = nil
        store.replaceOverrides(snapshot.overrides)
        applySettings(snapshot.settings)
        reloadApps()
        configNotice = "Import undone."
    }
    func copyImportErrors(_ review: ImportReview) {
        let text = "Even More Gestures couldn’t import that JSON:\n" + review.errors.map { "- \($0)" }.joined(separator: "\n") + "\nPlease fix it and reply with the corrected JSON in one code block."
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
