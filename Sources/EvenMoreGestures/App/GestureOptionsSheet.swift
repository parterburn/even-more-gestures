import SwiftUI

/// A gesture on the Gestures tab. Its switch sits on the row; everything else opens in Options….
enum GestureOptions: String, Identifiable, CaseIterable {
    case rotate, pinch, swipe, click
    var id: String { rawValue }

    @MainActor func title(_ model: AppModel) -> String {
        switch self {
        case .rotate: return "2-finger rotate"
        case .pinch: return "\(model.pinchFingerCount)-finger pinch and spread"
        case .swipe: return "4-finger swipe"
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

    /// Settings changed from their defaults, shown on the row after the summary.
    /// Pinch fingers is left out because the row's title already says it.
    @MainActor func changes(_ model: AppModel) -> [String] {
        var result: [String] = []
        switch self {
        case .rotate:
            if Int(model.rotationStep) != Int(Self.defaultRotationStep) { result.append("\(Int(model.rotationStep))° per tab") }
            if !model.continuousTabbing { result.append("One tab per turn") }
        case .pinch:
            if !model.undoEnabled { result.append("Spread to reopen off") }
            else if !model.showHUD { result.append("Reopen hint off") }
        case .swipe:
            if model.invert { result.append("Inverted") }
        case .click:
            if !model.threeFingerTap { result.append("Tap off") }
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
        case .swipe: model.invert = false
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
                    Text(gesture.summary).font(.system(size:12)).foregroundStyle(.secondary)
                }
            }
            GesturePreview(gesture:preview, pinchFingerCount:model.pinchFingerCount, isActive:true, compact:true)
            VStack(alignment:.leading,spacing:14) { settings }
                .font(.system(size:12)).toggleStyle(.switch).controlSize(.small)
                .padding(16).frame(maxWidth:.infinity,alignment:.leading).card()
            HStack {
                Button("Reset to Defaults") { gesture.resetToDefaults(model) }.disabled(gesture.isDefault(model))
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width:540)
    }

    @ViewBuilder private var settings: some View {
        switch gesture {
        case .rotate:
            HStack {
                label("Rotation per tab", "Lower switches tabs with a smaller turn.")
                Spacer()
                Slider(value:$model.rotationStep, in:20...45, step:1).frame(width:170).accessibilityLabel("Degrees per tab")
                Text("\(Int(model.rotationStep))°").monospacedDigit().foregroundStyle(.secondary).frame(width:32)
            }
            Divider()
            toggle("Continuous tabbing", "Keep turning to move through several tabs.", value:$model.continuousTabbing)
        case .pinch:
            HStack {
                label("Fingers", model.pinchFingerCount == 2 ? "May also zoom in some apps." : nil)
                Spacer()
                Picker("Fingers", selection:$model.pinchFingerCount) {
                    Text("2 fingers").tag(2)
                    Text("3 fingers").tag(3)
                }.labelsHidden().pickerStyle(.segmented).frame(width:190)
            }.onHover { if $0 { preview = .pinch } }
            Divider()
            toggle("Spread to reopen", "Right after a pinch, spread to bring the tab back.", value:$model.undoEnabled)
                .onHover { if $0 { preview = .spread } }
            if model.undoEnabled {
                Divider()
                toggle("Show reopen hint", "A note after closing a tab that you can spread to reopen it.", value:$model.showHUD)
                    .onHover { if $0 { preview = .spread } }
            }
        case .swipe:
            toggle("Invert direction", "Swipe left for the right sidebar.", value:$model.invert)
                .onHover { if $0 { preview = model.invert ? .left : .right } }
        case .click:
            toggle("3-finger tap", tapCaption, value:$model.threeFingerTap)
                .onHover { if $0 { preview = .tap } }
        }
    }

    private var tapCaption: String {
        model.threeFingerTap
            ? "Middle-click without pressing. Turn off Look up & data detectors if it conflicts."
            : "Middle-click without pressing."
    }
    private func label(_ title: String, _ caption: String?) -> some View {
        VStack(alignment:.leading,spacing:3) {
            Text(title)
            if let caption { Text(caption).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true) }
        }
    }
    private func toggle(_ title: String, _ caption: String?, value: Binding<Bool>) -> some View {
        HStack(alignment:.top) {
            label(title, caption)
            Spacer(minLength:16)
            Toggle(title,isOn:value).labelsHidden()
        }.contentShape(Rectangle())
    }
}
