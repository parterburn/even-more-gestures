import SwiftUI

/// A gesture on the Gestures tab. Its switch sits on the row; everything else opens in Options….
enum GestureOptions: String, Identifiable, CaseIterable {
    case rotate, pinch, click, swipe
    var id: String { rawValue }

    @MainActor func title(_ model: AppModel) -> String {
        switch self {
        case .rotate: return "2-finger rotate"
        case .pinch: return "\(model.pinchFingerCount)-finger pinch and spread"
        case .swipe: return model.tapSidebars ? "4-finger tap" : "4-finger swipe"
        case .click: return "3-finger click"
        }
    }
    var summary: String {
        switch self {
        case .rotate: return "Switch tabs"
        case .pinch: return "Pinch to close a tab, spread to open one"
        case .swipe: return "Show or hide sidebars"
        case .click: return "Middle-click opens links in new tabs"
        }
    }
    var icon: String {
        switch self {
        case .rotate: return "arrow.trianglehead.2.clockwise.rotate.90"
        case .pinch: return "arrow.down.right.and.arrow.up.left"
        case .swipe: return "sidebar.left"
        case .click: return "cursorarrow.click.2"
        }
    }
    /// The animation the sheet opens on.
    var preview: PreviewGesture {
        switch self {
        case .rotate: return .rotate
        case .pinch: return .pinch
        case .swipe: return .left
        case .click: return .click
        }
    }

    static let defaultRotationStep = 35.0
    static let defaultPinchFingers = 2
    /// Rotation per tab as a sensitivity choice. Less turning per tab is more sensitive.
    static let rotationSensitivities: [(label: String, degrees: Int)] = [
        ("Very sensitive", 20), ("Sensitive", 28), ("Standard", 35), ("Relaxed", 40), ("Very relaxed", 45)
    ]
    /// What the chosen sensitivity feels like, shown under the menu.
    static func sensitivityCaption(degrees: Int) -> String {
        switch degrees {
        case 20: return "A small twist (about 20°) switches tabs. Fast, but easier to trigger by accident."
        case 28: return "A light twist (about 28°) switches tabs."
        case 40: return "Takes a firmer twist (about 40°). Fewer accidental switches."
        case 45: return "Takes a deliberate twist (about 45°). Hardest to trigger by accident."
        default: return "A moderate twist (about 35°) switches tabs. Works for most people."
        }
    }
    /// The closest choice, so a value from an older version or an imported file still shows one.
    static func sensitivity(for degrees: Double) -> (label: String, degrees: Int) {
        rotationSensitivities.min { abs(Double($0.degrees) - degrees) < abs(Double($1.degrees) - degrees) }!
    }

    /// Settings changed from their defaults, shown on the row after the summary.
    /// Pinch fingers is left out because the row's title already says it.
    @MainActor func changes(_ model: AppModel) -> [String] {
        var result: [String] = []
        switch self {
        case .rotate:
            let sensitivity = Self.sensitivity(for: model.rotationStep)
            if sensitivity.degrees != Int(Self.defaultRotationStep) { result.append(sensitivity.label) }
            if !model.continuousTabbing { result.append("One tab per turn") }
        case .pinch:
            if !model.undoEnabled { result.append("Spread always opens a new tab") }
            else if !model.showHUD { result.append("No reopen hint") }
        case .swipe:
            if model.tapSidebars { result.append("Tap for sidebars, swipe for Spaces") }
            else if model.invert { result.append("Swipe left to toggle right sidebar") }
        case .click:
            if !model.threeFingerTap { result.append("Click only") }
        }
        return result
    }
    @MainActor func isDefault(_ model: AppModel) -> Bool {
        changes(model).isEmpty && (self != .pinch || model.pinchFingerCount == Self.defaultPinchFingers)
    }
    @MainActor func resetToDefaults(_ model: AppModel) {
        switch self {
        case .rotate: model.rotationStep = Self.defaultRotationStep; model.continuousTabbing = true
        case .pinch: model.pinchFingerCount = Self.defaultPinchFingers; model.undoEnabled = true; model.showHUD = true
        case .swipe: model.invert = false; model.tapSidebars = false
        case .click: model.threeFingerTap = true
        }
    }
}

/// One gesture's settings, with its animation on top so the sheet shows what the settings change.
struct GestureOptionsSheet: View {
    @ObservedObject var model: AppModel
    let gesture: GestureOptions
    @State private var preview: PreviewGesture
    @Environment(\.dismiss) private var dismiss

    init(model: AppModel, gesture: GestureOptions) {
        self.model = model
        self.gesture = gesture
        _preview = State(initialValue: gesture.preview)
    }

    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            HStack(spacing:12) {
                Image(systemName:gesture.icon).font(.system(size:22)).foregroundStyle(.blue).frame(width:28)
                VStack(alignment:.leading,spacing:2) {
                    Text(gesture.title(model)).font(.title3.weight(.semibold))
                    Text(gesture.summary).font(.system(size:13)).foregroundStyle(.primary.opacity(0.68))
                }
            }
            GesturePreview(gesture:preview, pinchFingerCount:model.pinchFingerCount, isActive:true, inverted:model.invert && !model.tapSidebars, sidebarTap:model.tapSidebars)
            VStack(alignment:.leading,spacing:14) { settings }
                .font(.system(size:13))
                .padding(16).frame(maxWidth:.infinity,alignment:.leading).card()
            HStack {
                Button("Reset to Defaults") { gesture.resetToDefaults(model) }.disabled(gesture.isDefault(model))
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width:540)
    }

    private var sidebarCaption: String {
        model.tapSidebars
            ? "Tap with 4 fingers on the left half for the left sidebar, the right half for the right. 4-finger swipes switch Spaces as usual."
            : "In apps with a sidebar gesture, this swipe no longer switches Spaces. Hold ⌘ while swiping to switch Spaces instead."
    }

    @ViewBuilder private var settings: some View {
        switch gesture {
        case .rotate:
            menuRow("Sensitivity", GestureOptions.sensitivityCaption(degrees:rotationSensitivity.wrappedValue), selection:rotationSensitivity) {
                ForEach(GestureOptions.rotationSensitivities, id:\.degrees) { option in
                    Text(option.degrees == Int(GestureOptions.defaultRotationStep) ? "\(option.label) (default)" : option.label).tag(option.degrees)
                }
            }
            Divider()
            menuRow("When you keep turning", nil, selection:$model.continuousTabbing) {
                Text("Keep switching tabs (default)").tag(true)
                Text("Stop after one tab").tag(false)
            }
        case .pinch:
            menuRow("Fingers", model.pinchFingerCount == 2 ? "Apps with pinch gestures won't zoom with 2 fingers. Hold ⌘ to zoom there." : nil, selection:$model.pinchFingerCount) {
                Text("2 fingers (default)").tag(2)
                Text("3 fingers").tag(3)
            }.onHover { if $0 { preview = .pinch } }
            Divider()
            menuRow("Spread right after a pinch", spreadCaption, selection:reopenMode) {
                Text("Reopens the tab, with a hint (default)").tag(ReopenMode.reopenWithHint)
                Text("Reopens the tab").tag(ReopenMode.reopen)
                Text("Opens a new tab").tag(ReopenMode.newTab)
            }.onHover { if $0 { preview = .spread } }
        case .swipe:
            menuRow("Toggle sidebars with", sidebarCaption, selection:$model.tapSidebars) {
                Text("4-finger swipe (default)").tag(false)
                Text("4-finger tap").tag(true)
            }
            if !model.tapSidebars {
                Divider()
                menuRow("Direction", nil, selection:$model.invert) {
                    Text("Swipe left to toggle left sidebar (default)").tag(false)
                    Text("Swipe left to toggle right sidebar").tag(true)
                }
            }
        case .click:
            menuRow("Works with", nil, selection:$model.threeFingerTap) {
                Text("Click + tap (default)").tag(true)
                Text("Click only").tag(false)
            }.onHover { if $0 { preview = model.threeFingerTap ? .tap : .click } }
            if model.threeFingerTap {
                Label("If a 3-finger tap also looks up words, turn off “Look up & data detectors” in System Settings › Trackpad.", systemImage:"exclamationmark.triangle")
                    .font(.system(size:12)).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
            }
        }
    }

    private enum ReopenMode: Hashable { case reopenWithHint, reopen, newTab }
    /// Spread to reopen and its hint, as one choice: the hint only matters while reopen is on.
    private var reopenMode: Binding<ReopenMode> {
        Binding(get: { !model.undoEnabled ? .newTab : model.showHUD ? .reopenWithHint : .reopen },
                set: { mode in
                    model.undoEnabled = mode != .newTab
                    if mode != .newTab { model.showHUD = mode == .reopenWithHint }
                })
    }
    private var spreadCaption: String? {
        model.undoEnabled && model.showHUD ? "A note appears after you close a tab." : nil
    }
    private var rotationSensitivity: Binding<Int> {
        Binding(get: { GestureOptions.sensitivity(for: model.rotationStep).degrees },
                set: { model.rotationStep = Double($0) })
    }

    private func label(_ title: String, _ caption: String?) -> some View {
        VStack(alignment:.leading,spacing:3) {
            Text(title)
            if let caption { Text(caption).font(.system(size:12)).foregroundStyle(.primary.opacity(0.68)).fixedSize(horizontal:false,vertical:true) }
        }
    }
    private func menuRow<Value: Hashable, Options: View>(_ title: String, _ caption: String?, selection: Binding<Value>, @ViewBuilder options: () -> Options) -> some View {
        HStack(alignment:.firstTextBaseline) {
            label(title, caption)
            Spacer(minLength:16)
            Picker(title, selection:selection, content:options).labelsHidden().pickerStyle(.menu)
                .buttonStyle(.borderless) // System Settings look: plain value text and a gray ⌃⌄, no bordered box
                .fixedSize()
                .popUpHover()
        }.contentShape(Rectangle())
    }
}

/// System Settings tints a borderless pop-up with a rounded gray fill while the pointer is over it.
private struct PopUpHover: ViewModifier {
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled
    func body(content: Content) -> some View {
        content
            .padding(.horizontal,8).padding(.vertical,3)
            .background(RoundedRectangle(cornerRadius:7,style:.continuous).fill(Color.primary.opacity(hovering && isEnabled ? 0.08 : 0)))
            .padding(.horizontal,-8).padding(.vertical,-3)
            .onHover { hovering = $0 }
            .animation(.easeOut(duration:0.12), value:hovering)
    }
}
extension View {
    func popUpHover() -> some View { modifier(PopUpHover()) }
}
