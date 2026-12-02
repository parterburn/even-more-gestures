import AppKit
import Combine

public enum GestureAction: String, Codable, CaseIterable, Identifiable {
    case nextTab, previousTab, closeTab, newTab, reopenClosedTab, toggleLeftSidebar, toggleRightSidebar
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .nextTab: return "Next tab"
        case .previousTab: return "Previous tab"
        case .closeTab: return "Close tab"
        case .newTab: return "New tab / Quick Open"
        case .reopenClosedTab: return "Reopen closed tab"
        case .toggleLeftSidebar: return "Left sidebar"
        case .toggleRightSidebar: return "Right sidebar"
        }
    }
}
public struct PresetAction: Codable, Equatable {
    public var menuPaths: [[String]]
    public var shortcut: String?
    public init(_ paths: [[String]] = [], keys: String? = nil) { menuPaths = paths; shortcut = keys }
}
public struct AppPreset: Codable, Identifiable {
    public var bundleIdentifier: String
    public var name: String
    public var actions: [String: PresetAction]
    public var rotateEnabled: Bool
    public var closeEnabled: Bool
    public var id: String { bundleIdentifier }
}
public enum ActionOverride: Codable, Equatable {
    case useDefault, off, custom(String)
}
public struct AppOverride: Codable, Equatable {
    public var name: String?
    public var enabled = true
    public var removed = false
    public var actions: [String: ActionOverride] = [:]
    /// Optional one-line names for custom shortcuts, keyed like `actions`.
    public var labels: [String: String] = [:]
    public init(name: String? = nil) { self.name = name }
    private enum CodingKeys: String, CodingKey { case name, enabled, removed, actions, labels }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        name = try values.decodeIfPresent(String.self, forKey: .name)
        enabled = try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        removed = try values.decodeIfPresent(Bool.self, forKey: .removed) ?? false
        actions = try values.decodeIfPresent([String: ActionOverride].self, forKey: .actions) ?? [:]
        labels = try values.decodeIfPresent([String: String].self, forKey: .labels) ?? [:]
    }
    /// The label for an action, only while it has a custom shortcut.
    public func label(for action: GestureAction) -> String? {
        guard case .custom = actions[action.rawValue] else { return nil }
        return labels[action.rawValue]
    }
    /// Keeps labels only on custom shortcuts, so a label never outlives its shortcut.
    mutating func pruneLabels() {
        labels = labels.filter { key, _ in if case .custom = actions[key] { return true } else { return false } }
    }
}
public typealias ActionPlan = PresetAction

public enum ShortcutLabel {
    public static let maximumLength = 40
    /// Trims, collapses to one line and caps the length. Nil for an empty label.
    public static func clean(_ text: String?) -> String? {
        guard let text else { return nil }
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
        let line = String(scalars).trimmingCharacters(in: .whitespaces)
        return line.isEmpty ? nil : String(line.prefix(maximumLength))
    }
    /// Whether imported text is already a valid label, without changing it.
    public static func isValid(_ text: String) -> Bool {
        !text.trimmingCharacters(in: .whitespaces).isEmpty && text.count <= maximumLength
            && text.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
    }
}

@MainActor public final class PresetStore: ObservableObject {
    @Published public private(set) var presets: [AppPreset] = []
    @Published public private(set) var overrides: [String: AppOverride] = [:]
    @Published public private(set) var error: String?
    /// Revision of the signed defaults in use, or 0 for the defaults built into this version.
    @Published public private(set) var defaultsRevision = 0
    /// When this Mac first applied `defaultsRevision`. Nil for built-in defaults and older caches.
    @Published public private(set) var defaultsUpdatedAt: Date?
    private let file: URL
    private let cacheFile: URL
    private var currentRevision = 0
    private let appBuild: Int
    private let publicKey: Data?
    private let defaults: UserDefaults
    private let remoteFeeds = [
        (URL(string: "https://paularterburn.com/even-more-gestures/defaults/stable.json")!, URL(string: "https://paularterburn.com/even-more-gestures/defaults/stable.sig")!),
        (URL(string: "https://raw.githubusercontent.com/parterburn/even-more-gestures/main/docs/defaults/stable.json")!, URL(string: "https://raw.githubusercontent.com/parterburn/even-more-gestures/main/docs/defaults/stable.sig")!)
    ]
    public convenience init(file: URL? = nil) {
        let build = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0
        let key = (Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String).flatMap { Data(base64Encoded: $0) }
        self.init(file: file, appBuild: build, publicKey: key, defaults: .standard)
    }
    init(file: URL?, appBuild: Int, publicKey: Data?, defaults: UserDefaults) {
        self.file = file ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Even More Gestures/overrides.json")
        cacheFile = self.file.deletingLastPathComponent().appendingPathComponent("presets-cache.json")
        self.appBuild = appBuild
        self.publicKey = publicKey
        self.defaults = defaults
        do {
            let url = Bundle.module.url(forResource: "presets", withExtension: "json")!
            presets = try JSONDecoder().decode([AppPreset].self, from: Data(contentsOf: url))
            if FileManager.default.fileExists(atPath: self.file.path) {
                overrides = try JSONDecoder().decode([String: AppOverride].self, from: Data(contentsOf: self.file))
            }
        } catch { self.error = "Could not load settings: \(error.localizedDescription)" }
        if let cache = try? JSONDecoder().decode(CachedPresetFeed.self, from: Data(contentsOf: cacheFile)),
           cache.build == appBuild,
           let feed = try? verify(cache.payload, signature: cache.signature) {
            presets = feed.presets
            currentRevision = feed.revision
            defaultsRevision = feed.revision
            defaultsUpdatedAt = cache.appliedAt
        }
        // Cache provenance belongs to the cached file, not the most recent app launch.
    }
    private func verify(_ payload: Data, signature: Data) throws -> PresetFeed {
        guard let publicKey else {
            throw PresetFeedError.invalidSignature
        }
        return try PresetFeedVerifier.verify(payload: payload, signature: signature, publicKey: publicKey, currentBuild: appBuild)
    }
    public func refreshDefaultsIfNeeded(force: Bool = false) async {
        let now = Date()
        let lastAttempt = defaults.object(forKey: "presetsLastAttempt") as? Date ?? .distantPast
        let lastSuccess = defaults.object(forKey: "presetsLastSuccess") as? Date ?? .distantPast
        guard force || now.timeIntervalSince(lastAttempt) >= 3600 && now.timeIntervalSince(lastSuccess) >= 86400 else { return }
        defaults.set(now, forKey: "presetsLastAttempt")
        for (feedURL, signatureURL) in remoteFeeds {
            do {
                async let payload = download(feedURL, maximumBytes: 512_000)
                async let signature = download(signatureURL, maximumBytes: 1024)
                let receivedPayload = try await payload
                let receivedSignature = try await signature
                let feed = try verify(receivedPayload, signature: receivedSignature)
                if feed.revision > currentRevision {
                    let cache = CachedPresetFeed(payload: receivedPayload, signature: receivedSignature, build: appBuild, appliedAt: now)
                    try FileManager.default.createDirectory(at: cacheFile.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try JSONEncoder().encode(cache).write(to: cacheFile, options: .atomic)
                    presets = feed.presets
                    currentRevision = feed.revision
                    defaultsRevision = feed.revision
                    defaultsUpdatedAt = now
                }
                defaults.set(Date(), forKey: "presetsLastSuccess")
                return
            } catch {
                continue
            }
        }
        // Retain the last verified cache, or the bundle's offline defaults.
    }
    private func download(_ url: URL, maximumBytes: Int) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.httpMethod = "GET"
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= maximumBytes else {
            throw PresetFeedError.unsupportedFeed
        }
        return data
    }
    public func isEnabled(bundleIdentifier: String) -> Bool {
        guard let override = overrides[bundleIdentifier] else { return true }
        return override.enabled && !override.removed
    }
    public func isRemoved(bundleIdentifier: String) -> Bool { overrides[bundleIdentifier]?.removed ?? false }
    public func setEnabled(_ enabled: Bool, bundleIdentifier: String) {
        var item = overrides[bundleIdentifier] ?? .init(); item.enabled = enabled
        if enabled { item.removed = false }
        overrides[bundleIdentifier] = item; save()
    }
    public func addApp(bundleIdentifier: String, name: String) {
        var item = overrides[bundleIdentifier] ?? .init(name: name)
        item.name = item.name ?? name
        item.enabled = true
        item.removed = false
        overrides[bundleIdentifier] = item; save()
    }
    /// Clears this app's gesture changes and turns it back on. An app the person added stays in the list.
    public func resetApp(bundleIdentifier: String) {
        guard var item = overrides[bundleIdentifier] else { return }
        if preset(for: bundleIdentifier) != nil { overrides.removeValue(forKey: bundleIdentifier) }
        else { item.actions = [:]; item.labels = [:]; item.enabled = true; item.removed = false; overrides[bundleIdentifier] = item }
        save()
    }
    public func removeApp(bundleIdentifier: String) {
        var item = overrides[bundleIdentifier] ?? .init()
        item.enabled = false
        item.removed = true
        overrides[bundleIdentifier] = item; save()
    }
    public func overrideMode(action: GestureAction, bundleIdentifier: String) -> ActionOverride {
        overrides[bundleIdentifier]?.actions[action.rawValue] ?? .useDefault
    }
    public func setOverride(_ value: ActionOverride, action: GestureAction, bundleIdentifier: String) {
        var item = overrides[bundleIdentifier] ?? .init()
        item.actions[action.rawValue] = value; item.pruneLabels(); overrides[bundleIdentifier] = item; save()
    }
    /// Sets a custom shortcut and its optional label together.
    public func setCustom(_ keys: String, label: String?, action: GestureAction, bundleIdentifier: String) {
        var item = overrides[bundleIdentifier] ?? .init()
        item.actions[action.rawValue] = .custom(keys)
        if let label = ShortcutLabel.clean(label) { item.labels[action.rawValue] = label } else { item.labels.removeValue(forKey: action.rawValue) }
        item.pruneLabels(); overrides[bundleIdentifier] = item; save()
    }
    public func label(action: GestureAction, bundleIdentifier: String) -> String? {
        overrides[bundleIdentifier]?.label(for: action)
    }
    /// Replaces every per-app setting at once, for a confirmed import or its undo.
    public func replaceOverrides(_ new: [String: AppOverride]) {
        overrides = new; save()
    }
    public func preset(for bundle: String) -> AppPreset? { presets.first { $0.id == bundle } }
    public func plan(action: GestureAction, bundleIdentifier: String) -> ActionPlan? {
        guard isEnabled(bundleIdentifier: bundleIdentifier) else { return nil }
        switch overrideMode(action: action, bundleIdentifier: bundleIdentifier) {
        case .off: return nil
        case .custom(let keys): return KeyShortcut.parse(keys) == nil ? nil : PresetAction(keys: keys)
        case .useDefault: break
        }
        if let preset = preset(for: bundleIdentifier) {
            if [.nextTab, .previousTab].contains(action), !preset.rotateEnabled { return nil }
            if action == .closeTab, !preset.closeEnabled { return nil }
            return preset.actions[action.rawValue]
        }
        // Only menu-backed, native tab navigation is safe for unknown apps.
        switch action {
        case .nextTab: return PresetAction([["Window", "Show Next Tab"]])
        case .previousTab: return PresetAction([["Window", "Show Previous Tab"]])
        default: return nil
        }
    }
    public var resolvedPlans: [String: [GestureAction: ActionPlan]] {
        var result: [String: [GestureAction: ActionPlan]] = [:]
        for bundle in Set(presets.map(\.id) + Array(overrides.keys)) {
            result[bundle] = Dictionary(uniqueKeysWithValues: GestureAction.allCases.compactMap { action in
                plan(action: action, bundleIdentifier: bundle).map { (action, $0) }
            })
        }
        return result
    }
    private func save() {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(overrides).write(to: file, options: .atomic); error = nil
        } catch { self.error = "Could not save settings: \(error.localizedDescription)" }
    }
}
