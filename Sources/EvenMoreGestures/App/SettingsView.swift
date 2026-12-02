import SwiftUI
import GestureCore
import GestureKit

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State private var tab = "Gestures"
    @State private var search = ""
    /// The Apps search field takes focus when the grid appears and on ⌘F.
    @FocusState private var searchFocused: Bool
    /// nil shows all apps; otherwise "Customized" or a category name.
    @State private var appFilter: String?
    /// The app whose gestures are open; nil shows the grid.
    @State private var selectedApp: String?
    @State private var showingAIEdit = false
    @State private var scrollTarget: String?
    @State private var editing: ShortcutSelection?
    @State private var isVisible = false
    /// Watches system page swipes (3-finger "Swipe between pages") while Settings is open.
    @State private var swipeMonitor: Any?
    @State private var showingAccessibilityHelp = false
    private let tabs = ["Gestures", "Apps", "Try It", "General"]
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:13) {
                Image(nsImage:NSApp.applicationIconImage).resizable().interpolation(.high).frame(width:52,height:52)
                VStack(alignment:.leading,spacing:4) {
                    Text("Even More Gestures").font(.system(size:20,weight:.semibold))
                }
                Spacer()
                // The Accessibility banner below already says this.
                if model.permission || model.showOnboarding { statusButton }
            }.padding(.horizontal,28).padding(.top,25).padding(.bottom,20)
            // Setup runs on its own, without the tabs or the permission banner.
            if !model.showOnboarding {
                if !model.permission { permissionBanner.padding(.horizontal,28).padding(.bottom,20) }
                Picker("Settings",selection:$tab) { ForEach(tabs,id:\.self) { Text($0) } }.pickerStyle(.segmented).labelsHidden().frame(width:400)
                    // A segmented control ignores clicks on the selected segment, so catch clicks here:
                    // clicking Apps again goes back to the full grid.
                    .overlay(HStack(spacing:0) { ForEach(tabs,id:\.self) { name in Color.clear.contentShape(Rectangle()).onTapGesture { selectTab(name) } } })
                    .padding(.bottom,20)
            }
            Divider()
            if model.showOnboarding { OnboardingView(model:model) }
            else {
                ScrollViewReader { proxy in ScrollView {
                    VStack(spacing:18) {
                        if let error = model.store.error { banner(error, icon:"exclamationmark.triangle", color:.orange) }
                        switch tab {
                        case "Apps": appsView
                        case "Try It": tryItView
                        case "General": generalView
                        default: gesturesView
                        }
                    }.padding(26)
                }
                // After Add App, show the new app open in the list.
                .onChange(of:scrollTarget) { _, target in
                    guard let target else { return }
                    DispatchQueue.main.async {
                        withAnimation(.easeInOut(duration:0.25)) { proxy.scrollTo(target, anchor:.top) }
                        scrollTarget = nil
                    }
                }
                }
                if tab == "Gestures" {
                    Divider()
                    GesturePreview(gesture:model.preview, pinchFingerCount:model.pinchFingerCount, isActive:model.settingsVisible, compact:true)
                        .padding(.horizontal,26).padding(.vertical,14)
                }
            }
        }.frame(minWidth:720,minHeight:690).background(Color(nsColor:.windowBackgroundColor))
        .onChange(of:tab) { _, newTab in model.practice = newTab == "Try It" }
        .onAppear {
            isVisible = true; model.refresh()
            // A page swipe goes back from an app's gestures to the grid, like Back in a browser.
            if swipeMonitor == nil {
                swipeMonitor = NSEvent.addLocalMonitorForEvents(matching:.swipe) { event in
                    guard event.deltaX != 0, tab == "Apps", selectedApp != nil else { return event }
                    goBackToGrid(); return nil
                }
            }
        }
        .onDisappear {
            isVisible = false; model.practice = false; model.importUndo = nil; model.configNotice = nil
            if let swipeMonitor { NSEvent.removeMonitor(swipeMonitor) }; swipeMonitor = nil
        }
        .onChange(of:model.settingsBackRequest) { _, _ in if tab == "Apps", selectedApp != nil { goBackToGrid() } }
        .task(id:model.settingsVisible) {
            guard model.settingsVisible else { return }
            while !Task.isCancelled && !model.permission {
                try? await Task.sleep(for:.seconds(1))
                guard !Task.isCancelled else { break }
                model.refreshPermission()
            }
        }
        .sheet(item:$editing) { selection in ShortcutEditor(model:model,selection:selection) }
        .sheet(isPresented:$showingAccessibilityHelp) { accessibilityHelp }
        .sheet(item:$model.importReview) { review in ImportReviewView(model:model,review:review) }
        .alert("Even More Gestures",isPresented:Binding(get:{model.issue != nil},set:{if !$0 {model.issue = nil}})) { Button("OK") { model.issue = nil } } message: { Text(model.issue ?? "") }
    }
    private func selectTab(_ name: String) {
        if name == "Apps" && tab == "Apps" {
            withAnimation(.easeInOut(duration:0.15)) { selectedApp = nil; search = ""; appFilter = nil }
        }
        tab = name
    }
    /// Top right of the window, on every tab.
    private var statusButton: some View {
        Button(action: performFooterStatusAction) {
            HStack(spacing:6) {
                Image(systemName: footerStatus.symbol).font(.system(size:11,weight:.semibold))
                Text(footerStatus.title).font(.system(size:11,weight:.medium)).monospacedDigit()
            }.foregroundStyle(footerStatus.color)
        }.buttonStyle(.plain).help(footerStatus.help)
    }
    /// Practice tabs that react to real gestures while this tab is open, so nothing in other apps changes.
    private var tryItView: some View {
        VStack(alignment:.leading,spacing:14) {
            VStack(alignment:.leading,spacing:4) {
                Text("Try the gestures").font(.system(size:15,weight:.medium))
                Text("Rotate, pinch, spread, or swipe with 4 fingers. Click or tap the link with 3 fingers. Only this demo changes.").font(.system(size:12)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            PracticeView(model:model)
        }
    }
    private var permissionBanner: some View {
        HStack(alignment:.top,spacing:14) {
            Image(systemName:"hand.raised.fill").font(.system(size:24,weight:.medium)).foregroundStyle(.blue).frame(width:36)
            VStack(alignment:.leading,spacing:5) {
                Text("Accessibility permission needed").font(.system(size:15,weight:.semibold))
                Text("Required to switch tabs and open sidebars in your apps.").font(.system(size:12)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                Button("Show setup steps") { showingAccessibilityHelp = true }.buttonStyle(.link).font(.system(size:12))
            }
            Spacer()
            Button("Open Accessibility") { model.requestPermission() }.buttonStyle(.borderedProminent).controlSize(.regular)
        }.padding(18).background(.blue.opacity(0.09),in:RoundedRectangle(cornerRadius:12)).overlay(RoundedRectangle(cornerRadius:12).stroke(.blue.opacity(0.18),lineWidth:1))
    }
    private var accessibilityHelp: some View {
        VStack(alignment:.leading,spacing:20) {
            HStack(spacing:12) {
                Image(systemName:"hand.raised.fill").font(.system(size:28)).foregroundStyle(.blue)
                VStack(alignment:.leading,spacing:3) {
                    Text("Turn on Accessibility").font(.title2.weight(.semibold))
                    Text("One-time setup.").foregroundStyle(.secondary)
                }
            }
            VStack(alignment:.leading,spacing:13) {
                setupStep("1", "Open Accessibility", "Use the button below.")
                setupStep("2", "Turn on Even More Gestures", "If it isn’t listed, click + and choose it from Applications.")
                setupStep("3", "Come back here", "Gestures turn on automatically.")
            }
            Text("macOS doesn’t let apps grant this to themselves.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack { Spacer(); Button("Not now") { showingAccessibilityHelp = false }; Button("Open Accessibility") { model.requestPermission(); showingAccessibilityHelp = false }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction) }
        }.padding(28).frame(width:510)
    }
    private func setupStep(_ number: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment:.top,spacing:12) {
            Text(number).font(.system(size:12,weight:.bold)).foregroundStyle(.white).frame(width:24,height:24).background(Color.accentColor,in:Circle())
            VStack(alignment:.leading,spacing:3) { Text(title).font(.system(size:13,weight:.semibold)); Text(detail).font(.system(size:12)).foregroundStyle(.secondary) }
        }
    }
    private var pauseStatus: String {
        guard let remaining = model.pauseRemaining else { return "Paused" }
        let seconds = max(0, Int(remaining.rounded(.up)))
        return String(format: "Paused · %d:%02d", seconds / 60, seconds % 60)
    }
    private enum FooterStatusAction { case accessibility, general, reconnect }
    private struct FooterStatus {
        let title: String
        let symbol: String
        let color: Color
        let help: String
        let action: FooterStatusAction
    }
    private var footerStatus: FooterStatus {
        if !model.permission {
            return .init(title:"Accessibility needed", symbol:"hand.raised.fill", color:.blue, help:"Open Accessibility settings", action:.accessibility)
        }
        if model.paused {
            return .init(title:pauseStatus, symbol:"pause.fill", color:.orange, help:"Open General settings to resume gestures", action:.general)
        }
        if let error = model.store.error {
            return .init(title:"Settings need attention", symbol:"exclamationmark.triangle.fill", color:.orange, help:error, action:.general)
        }
        if !model.input.isRunning {
            return .init(title:"Trackpad needs reconnecting", symbol:"trackpad", color:.orange, help:model.input.status, action:.reconnect)
        }
        return .init(title:"Gestures active", symbol:"checkmark.circle.fill", color:.green, help:"Open General settings", action:.general)
    }
    private func performFooterStatusAction() {
        switch footerStatus.action {
        case .accessibility:
            model.requestPermission()
        case .general:
            tab = "General"
        case .reconnect:
            tab = "General"
            model.input.start()
        }
    }
    // Each gesture group is its own property, which keeps every view body small.
    private var gesturesView: some View {
        VStack(spacing:18) {
            gestureList
            hapticsCard
        }
    }
    private var gestureList: some View {
        VStack(spacing:0) {
            rotateGroup
            groupDivider
            pinchGroup
            groupDivider
            swipeGroup
            groupDivider
            middleClickGroup
        }.card().clipShape(RoundedRectangle(cornerRadius:10))
    }
    private var hapticsCard: some View {
        settingToggle("Haptic feedback", value:$model.haptics)
            .font(.system(size:12)).toggleStyle(.switch).controlSize(.small)
            .padding(.horizontal,16).padding(.vertical,12).card()
    }
    private var rotateGroup: some View {
        gestureGroup([.rotate]) {
            gestureRow("2-finger rotate", subtitle:"Switch tabs.", icon:"arrow.trianglehead.2.clockwise.rotate.90", binding:$model.rotateEnabled, preview:.rotate)
            if model.rotateEnabled { rotateSettings }
        }
    }
    private var rotateSettings: some View {
        let degrees: String = "\(Int(model.rotationStep))°"
        return subSettings(preview:.rotate) {
            HStack {
                subLabel("Rotation per tab", nil)
                Spacer()
                Slider(value:$model.rotationStep, in:20...45, step:1).frame(width:170).accessibilityLabel("Degrees per tab")
                Text(degrees).monospacedDigit().foregroundStyle(.secondary).frame(width:32)
            }
            subToggle("Continuous tabbing", "Keep turning to move through several tabs.", value:$model.continuousTabbing)
        }
    }
    private var pinchGroup: some View {
        let title: String = "\(model.pinchFingerCount)-finger pinch and spread"
        return gestureGroup([.pinch, .spread]) {
            gestureRow(title, subtitle:"Pinch to close a tab. Spread to open one.", icon:"arrow.down.right.and.arrow.up.left", binding:$model.pinchEnabled, preview:.pinch)
            if model.pinchEnabled { pinchSettings }
        }
    }
    private var pinchSettings: some View {
        let zoomNote: String? = model.pinchFingerCount == 2 ? "May also zoom in some apps." : nil
        return subSettings(preview:.pinch) {
            HStack {
                subLabel("Fingers", zoomNote)
                Spacer()
                fingerPicker
            }
            subToggle("Spread to reopen", "Right after a pinch, spread to bring the tab back.", value:$model.undoEnabled)
                .onHover { hovering in if hovering { model.preview = .spread } }
            if model.undoEnabled {
                subToggle("Show reopen hint", nil, value:$model.showHUD)
            }
        }
    }
    private var fingerPicker: some View {
        Picker("Fingers", selection:$model.pinchFingerCount) {
            Text("2 fingers").tag(2)
            Text("3 fingers").tag(3)
        }.labelsHidden().pickerStyle(.segmented).frame(width:190)
    }
    private var swipeGroup: some View {
        gestureGroup([.left, .right]) {
            gestureRow("4-finger swipe", subtitle:"Show or hide sidebars.", icon:"sidebar.left", binding:$model.swipeEnabled, preview:.left)
            if model.swipeEnabled {
                subSettings(preview:.right) {
                    subToggle("Invert direction", "Swipe left for the right sidebar.", value:$model.invert)
                }
            }
        }
    }
    private var middleClickGroup: some View {
        let tapCaption: String = model.threeFingerTap
            ? "Middle-click without pressing. Turn off Look up & data detectors if it conflicts."
            : "Middle-click without pressing."
        return gestureGroup([.click, .tap]) {
            gestureRow("3-finger click", subtitle:"Middle-click. Opens links in new tabs.", icon:"cursorarrow.click.2", binding:$model.threeFingerClick, preview:.click)
            if model.threeFingerClick {
                subSettings(preview:.tap) {
                    subToggle("3-finger tap", tapCaption, value:$model.threeFingerTap)
                }
            }
        }
    }
    /// One gesture and its settings. Tinted while the animation below shows it, like System Settings › Trackpad.
    private func gestureGroup<Content: View>(_ previews: Set<PreviewGesture>, @ViewBuilder _ content: () -> Content) -> some View {
        let isShowing: Bool = previews.contains(model.preview)
        return VStack(spacing:0) { content() }
            .background(Rectangle().fill(Color.primary.opacity(isShowing ? 0.05 : 0)))
            .animation(.easeOut(duration:0.12), value:isShowing)
    }
    // Inset on both sides like System Settings, so the square hover tint meets clean edges.
    private var groupDivider: some View { Divider() }
    /// A gesture's own settings, indented under its toggle. Only shown while the gesture is on.
    private func subSettings<Content: View>(preview: PreviewGesture, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment:.leading,spacing:12) { content() }
            .font(.system(size:12)).toggleStyle(.switch).controlSize(.small)
            .padding(.leading,55).padding(.trailing,16).padding(.bottom,14)
            .contentShape(Rectangle()).onHover { if $0 { model.preview = preview } }
    }
    private func subLabel(_ title: String, _ caption: String?) -> some View {
        VStack(alignment:.leading,spacing:3) {
            Text(title)
            if let caption { Text(caption).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true) }
        }
    }
    private func subToggle(_ title: String, _ caption: String?, value: Binding<Bool>) -> some View {
        HStack(alignment:.top) {
            subLabel(title, caption)
            Spacer(minLength:16)
            Toggle(title,isOn:value).labelsHidden()
        }
    }
    private func gestureRow(_ title: String, subtitle: String, icon: String, binding: Binding<Bool>, preview: PreviewGesture) -> some View {
        HStack(spacing:13) {
            Image(systemName:icon).font(.system(size:20)).foregroundStyle(.blue).frame(width:26)
            VStack(alignment:.leading,spacing:4) { Text(title).font(.system(size:15,weight:.semibold)); Text(subtitle).font(.system(size:12)).foregroundStyle(.secondary) }
            Spacer()
            Toggle(title,isOn:binding).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }.padding(.horizontal,16).padding(.vertical,13).contentShape(Rectangle()).onHover { if $0 { model.preview = preview } }
    }
    private var appsView: some View {
        VStack(alignment:.leading,spacing:16) {
            if let id = selectedApp, let app = model.apps.first(where: { $0.id == id }) { appDetail(app) }
            else { appsGrid }
        }
    }
    private func goBackToGrid() { withAnimation(.easeInOut(duration:0.15)) { selectedApp = nil } }
    private static let customizedFilter = "Customized"
    private var appCategories: [String] { Array(Set(model.apps.map(\.category))).sorted { a, b in
        // "Other" goes last.
        a == "Other" ? false : b == "Other" ? true : a.localizedCaseInsensitiveCompare(b) == .orderedAscending
    } }
    private var appsGrid: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack(spacing:10) {
                TextField("Search your apps",text:$search).textFieldStyle(.roundedBorder)
                    .focused($searchFocused)
                    // Focus after the grid is on screen, so it lands when switching tabs or coming back from an app.
                    .onAppear { DispatchQueue.main.async { searchFocused = true } }
                    .background {
                        Button("") { searchFocused = true }
                            .keyboardShortcut("f", modifiers:.command).frame(width:0,height:0).opacity(0).accessibilityHidden(true)
                    }
                Button {
                    guard let id = model.addApp() else { return }
                    search = ""; appFilter = nil; openApp(id)
                } label:{ Label("Add App",systemImage:"plus") }
                Button { withAnimation(.easeInOut(duration:0.15)) { showingAIEdit.toggle() } } label: {
                    Label("Edit with AI",systemImage:"sparkles")
                }.help("Change app gestures by describing what you want to an AI assistant")
            }
            if showingAIEdit {
                AIEditPanel(model:model).font(.system(size:12)).padding(16).frame(maxWidth:.infinity,alignment:.leading).card()
                    .transition(.opacity.combined(with:.move(edge:.top)))
            }
            ScrollView(.horizontal, showsIndicators:false) {
                HStack(spacing:6) {
                    filterChip("All", value:nil)
                    filterChip(Self.customizedFilter, value:Self.customizedFilter)
                    ForEach(appCategories, id:\.self) { filterChip($0, value:$0) }
                }
            }
            if model.apps.isEmpty { ContentUnavailableView("No apps yet",systemImage:"app.badge",description:Text("Add an app to set its gestures.")) }
            else if filteredApps.isEmpty {
                ContentUnavailableView("No apps found",systemImage:"magnifyingglass",description:Text("Try a different search or filter."))
                    .frame(maxWidth:.infinity,minHeight:240)
            } else {
                LazyVGrid(columns:[GridItem(.adaptive(minimum:88,maximum:110),spacing:8)],spacing:14) {
                    ForEach(filteredApps) { app in appTile(app) }
                }
            }
            Text("Right-click an app to turn it off, reset it or remove it. Some gestures are off by default where they’d conflict, like pinch in Terminal.").font(.caption).foregroundStyle(.secondary)
        }
    }
    private func filterChip(_ title: String, value: String?) -> some View {
        let selected = appFilter == value
        return Button { appFilter = value } label: {
            Text(title).font(.system(size:12,weight:selected ? .semibold : .regular))
                .padding(.horizontal,11).padding(.vertical,5)
                .background(selected ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.08),in:Capsule())
                .foregroundStyle(selected ? Color.accentColor : Color.primary)
        }.buttonStyle(.plain)
    }
    private func appTile(_ app: InstalledApp) -> some View {
        let enabled = model.store.isEnabled(bundleIdentifier: app.id)
        let customized = hasCustomActions(app)
        return Button { openApp(app.id) } label: {
            VStack(spacing:6) {
                Image(nsImage:app.icon).resizable().frame(width:52,height:52)
                    .saturation(enabled ? 1 : 0).opacity(enabled ? 1 : 0.55)
                    .overlay(alignment:.topTrailing) {
                        if customized {
                            Image(systemName:"slider.horizontal.3").font(.system(size:8,weight:.bold)).foregroundStyle(.white)
                                .frame(width:17,height:17).background(Color.accentColor,in:Circle())
                                .overlay(Circle().stroke(Color(nsColor:.windowBackgroundColor),lineWidth:1.5))
                                .offset(x:4,y:-3).help("Custom gesture settings")
                        }
                    }
                Text(app.name).font(.system(size:11)).lineLimit(2).multilineTextAlignment(.center)
                    .foregroundStyle(enabled ? .primary : .secondary)
                if !enabled { Text("Off").font(.system(size:9,weight:.medium)).foregroundStyle(.secondary) }
            }.frame(maxWidth:.infinity).padding(.vertical,6).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(enabled ? "Turn Off for \(app.name)" : "Turn On for \(app.name)") { model.store.setEnabled(!enabled,bundleIdentifier:app.id) }
            Button("Reset to Defaults") { model.store.resetApp(bundleIdentifier:app.id) }.disabled(!hasOverride(app))
            Divider()
            Button("Remove from List") { model.removeApp(app) }
        }
        .accessibilityLabel("\(app.name)\(enabled ? "" : ", off")\(customized ? ", customized" : "")")
    }
    private func openApp(_ id: String) {
        withAnimation(.easeInOut(duration:0.15)) { selectedApp = id }
        scrollTarget = appsTopID
    }
    private let appsTopID = "apps-top"
    private func appDetail(_ app: InstalledApp) -> some View {
        // The app's name stays pinned at the top while its gestures scroll.
        LazyVStack(alignment:.leading,spacing:0,pinnedViews:[.sectionHeaders]) {
            Section {
                appGestures(app).background(cardPiece(top:false,bottom:true))
            } header: {
                VStack(spacing:0) {
                    appHeader(app).id(appsTopID)
                    Divider()
                }.background(cardPiece(top:true,bottom:false))
            }
        }
    }
    private func appHeader(_ app: InstalledApp) -> some View {
        HStack(spacing:12) {
            Button { withAnimation(.easeInOut(duration:0.15)) { selectedApp = nil } } label: {
                Image(systemName:"chevron.left").font(.system(size:13,weight:.semibold)).frame(width:22,height:22).contentShape(Rectangle())
            }.buttonStyle(.borderless).help("All apps").keyboardShortcut("[", modifiers:.command)
            // Esc also goes back to the grid.
            Button("") { withAnimation(.easeInOut(duration:0.15)) { selectedApp = nil } }
                .keyboardShortcut(.escape, modifiers:[]).frame(width:0,height:0).opacity(0).accessibilityHidden(true)
            // ⌘F goes back to the grid, where the search field takes focus.
            Button("") { withAnimation(.easeInOut(duration:0.15)) { selectedApp = nil } }
                .keyboardShortcut("f", modifiers:.command).frame(width:0,height:0).opacity(0).accessibilityHidden(true)
            Image(nsImage:app.icon).resizable().frame(width:32,height:32)
            Text(app.name).font(.system(size:14,weight:.semibold))
            Text(app.isCustom ? "Added" : "Preset").font(.system(size:9,weight:.medium)).foregroundStyle(.secondary).padding(.horizontal,7).padding(.vertical,3).background(.quaternary,in:Capsule())
            Spacer()
            Menu {
                Button("Reset to Defaults") { model.store.resetApp(bundleIdentifier:app.id) }.disabled(!hasOverride(app))
                Button("Remove from List") { withAnimation(.easeInOut(duration:0.15)) { selectedApp = nil; model.removeApp(app) } }
            } label: { Image(systemName:"ellipsis.circle") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            Toggle("Enable \(app.name)",isOn:Binding(get:{model.store.isEnabled(bundleIdentifier:app.id)},set:{model.store.setEnabled($0,bundleIdentifier:app.id)})).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }.padding(13)
    }
    /// Reopen only does something in apps that can reopen a closed tab, so its row is hidden
    /// elsewhere (Books, Notion Calendar), unless the person already customized it there.
    private func visibleActions(_ app: InstalledApp) -> [GestureAction] {
        GestureAction.allCases.filter { action in
            guard action == .reopenClosedTab else { return true }
            return model.store.plan(action: .reopenClosedTab, bundleIdentifier: app.id) != nil
                || model.store.overrideMode(action: .reopenClosedTab, bundleIdentifier: app.id) != .useDefault
        }
    }
    private func appGestures(_ app: InstalledApp) -> some View {
        VStack(spacing:12) {
            ForEach(visibleActions(app)) { action in
                let globallyEnabled = model.isGestureEnabled(action)
                let appEnabled = model.store.isEnabled(bundleIdentifier: app.id)
                let actionEnabled = appEnabled && globallyEnabled
                let isLive = actionEnabled && model.store.plan(action:action,bundleIdentifier:app.id) != nil
                HStack(spacing:12) {
                    ActionGestureCue(action:action,pinchFingerCount:model.pinchFingerCount,isActive:model.settingsVisible,inverted:model.invert,isOff:!isLive)
                    VStack(alignment:.leading,spacing:3) {
                        Text(action.gestureName(inverted:model.invert)).font(.system(size:12,weight:.medium))
                        if !appEnabled {
                            Text("Off for this app").font(.system(size:12)).foregroundStyle(.secondary)
                        } else if globallyEnabled {
                            actionDescriptionView(action, app: app)
                        } else {
                            Text("Off in Gestures tab").font(.system(size:12)).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    let mode = model.store.overrideMode(action:action,bundleIdentifier:app.id)
                    Menu {
                        Button("Default") { model.store.setOverride(.useDefault,action:action,bundleIdentifier:app.id) }
                        Button("Off") { model.store.setOverride(.off,action:action,bundleIdentifier:app.id) }
                        Button("Custom shortcut…") { editing = ShortcutSelection(app:app,action:action) }
                    } label: { Text(modeLabel(mode)).frame(width:80,alignment:.trailing) }.menuStyle(.borderlessButton).fixedSize()
                }.opacity(actionEnabled ? 1 : 0.45).disabled(!actionEnabled)
            }
        }.padding(16)
    }
    /// A card split in two, so its header can pin while the rest scrolls.
    private func cardPiece(top: Bool, bottom: Bool) -> some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius:top ? 10 : 0, bottomLeadingRadius:bottom ? 10 : 0, bottomTrailingRadius:bottom ? 10 : 0, topTrailingRadius:top ? 10 : 0)
        return shape.fill(Color(nsColor:.controlBackgroundColor)).overlay(shape.stroke(.secondary.opacity(0.12),lineWidth:0.5))
    }
    private var filteredApps: [InstalledApp] {
        model.apps.filter { app in
            let matchesSearch = search.isEmpty || app.name.localizedCaseInsensitiveContains(search)
            guard matchesSearch else { return false }
            switch appFilter {
            case nil: return true
            case Self.customizedFilter?: return hasOverride(app)
            case let category?: return app.category == category
            }
        }
    }
    /// Any gesture set to Off or a custom shortcut, shown as a badge on the app's icon.
    private func hasCustomActions(_ app: InstalledApp) -> Bool {
        model.store.overrides[app.id]?.actions.values.contains { if case .useDefault = $0 { return false } else { return true } } ?? false
    }
    private func hasOverride(_ app: InstalledApp) -> Bool {
        guard let override = model.store.overrides[app.id] else { return false }
        return !override.enabled || override.actions.values.contains { action in
            if case .useDefault = action { return false }
            return true
        }
    }
    @ViewBuilder
    private func actionDescriptionView(_ action: GestureAction, app: InstalledApp) -> some View {
        switch model.store.overrideMode(action: action, bundleIdentifier: app.id) {
        case .useDefault:
            if let plan = model.store.plan(action: action, bundleIdentifier: app.id) {
                if let shortcut = plan.shortcut {
                    defaultActionDescription(formattedShortcut(shortcut), action: action)
                } else if let menuPath = plan.menuPaths.first?.joined(separator: " › ") {
                    defaultActionDescription(menuPath, action: action)
                } else {
                    Text("No action").font(.system(size:12)).foregroundStyle(.secondary)
                }
            } else {
                Text("Off by default").font(.system(size:12)).foregroundStyle(.secondary)
            }
        case .off:
            Text("Off").font(.system(size:12)).foregroundStyle(.secondary)
        case .custom(let shortcut):
            HStack(spacing:4) {
                Text(formattedShortcut(shortcut)).foregroundStyle(.primary.opacity(0.72))
                if let label = model.store.label(action:action,bundleIdentifier:app.id) { Text("(\(label))").foregroundStyle(.secondary) }
            }.font(.system(size:12)).lineLimit(1)
        }
    }
    private func defaultActionDescription(_ shortcutOrMenu: String, action: GestureAction) -> some View {
        HStack(spacing:4) {
            Text(shortcutOrMenu).foregroundStyle(.primary.opacity(0.72))
            Text("(\(action.title.lowercased()))").foregroundStyle(.secondary)
        }
        .font(.system(size:12))
        .lineLimit(1)
    }
    private func formattedShortcut(_ shortcut: String) -> String {
        shortcut.replacingOccurrences(of:"cmd+",with:"⌘").replacingOccurrences(of:"ctrl+",with:"⌃").replacingOccurrences(of:"alt+",with:"⌥").replacingOccurrences(of:"shift+",with:"⇧").uppercased()
    }
    private func modeLabel(_ mode: ActionOverride) -> String { switch mode {case .useDefault:return "Default";case .off:return "Off";case .custom:return "Custom"} }
    private var generalView: some View {
        VStack(alignment:.leading,spacing:18) {
            VStack(spacing:16) {
                settingToggle("Launch at login",value:Binding(get:{model.launchAtLogin},set:{model.setLogin($0)}))
                Divider()
                HStack(alignment:.firstTextBaseline) {
                    VStack(alignment:.leading,spacing:3) {
                        Text("Show menu bar icon")
                        Text("When hidden, open the app from Finder or Spotlight to get back here.").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("Show menu bar icon",isOn:$model.showMenuIcon).labelsHidden()
                }
                Divider()
                HStack { Text("Gestures"); Spacer(); Button(model.paused ? "Resume" : "Pause") { model.togglePause() }; Button("Pause for 1 Hour") { model.pauseForHour() } }
                Divider()
                HStack(alignment:.firstTextBaseline) {
                    VStack(alignment:.leading,spacing:3) {
                        Text("Quit Even More Gestures")
                        Text("Gestures stop until you reopen the app.").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Quit") { NSApp.terminate(nil) }
                }
            }.font(.system(size:12)).toggleStyle(.switch).controlSize(.small).padding(16).card()
            sectionLabel("PERMISSIONS & INPUT")
            VStack(alignment:.leading,spacing:14) {
                HStack { Label("Accessibility",systemImage: model.permission ? "checkmark.circle.fill" : "exclamationmark.circle").foregroundStyle(model.permission ? .green : .orange); Spacer(); Button(model.permission ? "System Settings…" : "Allow…") { model.requestPermission() } }
                Divider()
                HStack { Text(model.input.status).foregroundStyle(.secondary); Spacer(); Button("Reconnect") { model.input.start() } }
                Text("If gestures stop responding, check Input Monitoring, then click Reconnect.").font(.caption).foregroundStyle(.secondary)
                Button("Input Monitoring settings…") { model.openInputMonitoring() }.buttonStyle(.link)
            }.font(.system(size:12)).padding(16).card()
            sectionLabel("COMPATIBILITY")
            Text("Some gestures may not work in full-screen apps or while switching Spaces.").font(.caption).foregroundStyle(.secondary)
            if model.conflicts.isEmpty { banner("No other gesture utilities detected.",icon:"checkmark.shield",color:.green) }
            ForEach(model.conflicts,id:\.self) { banner($0,icon:"exclamationmark.triangle",color:.orange) }
            sectionLabel("BACKUP")
            BackupCard(model:model).font(.system(size:12)).padding(16).frame(maxWidth:.infinity,alignment:.leading).card()
            sectionLabel("UPDATES & ABOUT")
            VStack(alignment:.leading,spacing:9) {
                Text("Even More Gestures \(Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "")").fontWeight(.medium)
                Link("paularterburn.com/even-more-gestures", destination: URL(string: "https://paularterburn.com/even-more-gestures/")!)
                    .font(.system(size:12))
                HStack(alignment:.firstTextBaseline) {
                    VStack(alignment:.leading,spacing:3) {
                        Text("Install updates automatically")
                        Text(model.autoInstallUpdates
                             ? "App updates download in the background and install the next time the app quits. Gesture defaults for supported apps refresh daily."
                             : "You’re asked before each app update. Gesture defaults refresh only when you click Check for Updates.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    }
                    Spacer()
                    Toggle("Install updates automatically",isOn:Binding(get:{model.autoInstallUpdates},set:{model.autoInstallUpdates = $0})).labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
                DefaultsRevisionLine(store: model.store)
                HStack(spacing:10) {
                    Button("Show setup again") { model.showOnboarding = true }
                    Button("Check for Updates…") { model.checkForUpdates() }
                }
            }.font(.system(size:12)).padding(16).frame(maxWidth:.infinity,alignment:.leading).card()
        }
    }
    private func settingToggle(_ title: String, value: Binding<Bool>) -> some View {
        HStack { Text(title); Spacer(); Toggle(title,isOn:value).labelsHidden().toggleStyle(.switch).controlSize(.small) }
    }
    private func sectionLabel(_ text: String) -> some View { Text(text).font(.system(size:10,weight:.semibold)).tracking(1).foregroundStyle(.secondary) }
    private func banner(_ text: String,icon: String,color: Color) -> some View { HStack(spacing:10) { Image(systemName:icon).foregroundStyle(color); Text(text).font(.system(size:12)); Spacer(minLength:0) }.padding(14).frame(maxWidth:.infinity,alignment:.leading).background(color.opacity(0.07),in:RoundedRectangle(cornerRadius:10)) }
}
/// "Gesture defaults: revision 4, updated Nov 30" under Updates & About.
private struct DefaultsRevisionLine: View {
    @ObservedObject var store: PresetStore
    var body: some View {
        Text(text).font(.caption).foregroundStyle(.tertiary)
    }
    private var text: String {
        guard store.defaultsRevision > 0 else { return "Gesture defaults: included with this version" }
        guard let date = store.defaultsUpdatedAt else { return "Gesture defaults: revision \(store.defaultsRevision)" }
        let sameYear = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
        let day = date.formatted(sameYear ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year())
        return "Gesture defaults: revision \(store.defaultsRevision), updated \(day)"
    }
}
extension View {
    func card() -> some View { background(Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:10)).overlay(RoundedRectangle(cornerRadius:10).stroke(.secondary.opacity(0.12),lineWidth:0.5)) }
}
struct ShortcutSelection: Identifiable { let id = UUID(); let app: InstalledApp; let action: GestureAction }
struct ShortcutEditor: View {
    @ObservedObject var model: AppModel
    let selection: ShortcutSelection
    @Environment(\.dismiss) private var dismiss
    @State private var shortcut = ""
    @State private var recording = false
    @State private var label = ""
    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            Text("\(selection.action.title) in \(selection.app.name)").font(.headline)
            Text("Record the keys to press together.").font(.callout).foregroundStyle(.secondary)
            ShortcutPillField(shortcut:$shortcut,recording:$recording)
            if recording {
                Label("Listening. Press the keys, or Escape to stop.",systemImage:"record.circle")
                    .font(.caption).foregroundStyle(.blue)
            } else {
                Text("Click a key to remove it.").font(.caption).foregroundStyle(.secondary)
            }
            if let keys = KeyShortcut.parse(shortcut), keys.modifiers.intersection([.maskCommand,.maskControl,.maskAlternate]).isEmpty {
                Label("Without ⌘, ⌃ or ⌥, this key also types into text fields in \(selection.app.name).",systemImage:"exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            }
            ShortcutRecorder(shortcut:$shortcut,recording:$recording).frame(width:1,height:1).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:6) {
                Text("Label (optional)").font(.system(size:12,weight:.medium))
                TextField("e.g. Pop out compose",text:$label).textFieldStyle(.roundedBorder)
                    .onChange(of:label) { _, new in if new.count > ShortcutLabel.maximumLength { label = String(new.prefix(ShortcutLabel.maximumLength)) } }
            }
            HStack {
                Button(recording ? "Listening…" : "Record shortcut") { recording = true }
                    .disabled(recording)
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save") { model.store.setCustom(shortcut,label:label,action:selection.action,bundleIdentifier:selection.app.id); dismiss() }
                    .buttonStyle(.borderedProminent)
                    .disabled(KeyShortcut.parse(shortcut) == nil)
            }
        }.padding(24).frame(width:470).onAppear {
            if case .custom(let keys) = model.store.overrideMode(action:selection.action,bundleIdentifier:selection.app.id) { shortcut = keys }
            label = model.store.label(action:selection.action,bundleIdentifier:selection.app.id) ?? ""
        }
    }
}

private struct ShortcutPillField: View {
    @Binding var shortcut: String
    @Binding var recording: Bool
    private var parts: [String] { shortcut.split(separator:"+").map(String.init) }
    var body: some View {
        HStack(spacing:7) {
            if parts.isEmpty {
                Text(recording ? "Listening for keys…" : "No shortcut selected")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(parts.enumerated()),id:\.offset) { index, part in
                    Button { removePart(at:index) } label: {
                        HStack(spacing:5) {
                            Text(displayName(for:part)).font(.system(size:12,weight:.medium))
                            Image(systemName:"xmark").font(.system(size:8,weight:.bold))
                        }.padding(.horizontal,9).padding(.vertical,6)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.primary)
                    .background(.quaternary,in:Capsule())
                    .help("Remove \(displayName(for:part))")
                }
            }
            Spacer(minLength:0)
        }
        .padding(9)
        .frame(minHeight:48)
        .background(Color(nsColor:.textBackgroundColor),in:RoundedRectangle(cornerRadius:8))
        .overlay(RoundedRectangle(cornerRadius:8).stroke(recording ? Color.accentColor : Color.secondary.opacity(0.35),lineWidth:recording ? 2 : 1))
        .contentShape(Rectangle())
        .onTapGesture { recording = true }
        .accessibilityElement(children:.contain)
        .accessibilityLabel("Shortcut")
    }
    private func removePart(at index: Int) {
        var newParts = parts
        newParts.remove(at:index)
        shortcut = newParts.joined(separator:"+")
    }
    private func displayName(for part: String) -> String {
        switch part {
        case "cmd": return "⌘ Command"
        case "ctrl": return "⌃ Control"
        case "alt": return "⌥ Option"
        case "shift": return "⇧ Shift"
        case "tab": return "Tab"
        case "return": return "Return"
        case "escape": return "Escape"
        case "space": return "Space"
        case "delete": return "Delete"
        case "left": return "←"
        case "right": return "→"
        case "up": return "↑"
        case "down": return "↓"
        default: return part.uppercased()
        }
    }
}

struct ShortcutRecorder: NSViewRepresentable {
    @Binding var shortcut: String
    @Binding var recording: Bool
    func makeNSView(context: Context) -> CaptureView { CaptureView() }
    func updateNSView(_ view: CaptureView,context: Context) {
        view.onCapture = { shortcut = $0; recording = false }
        view.onCancel = { recording = false }
        view.active = recording
        if recording { view.focus() }
    }
    class CaptureView: NSView {
        var active = false
        var onCapture: ((String)->Void)?
        var onCancel: (()->Void)?
        override var acceptsFirstResponder: Bool { true }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); focus() }
        func focus() {
            guard active else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.active else { return }
                self.window?.makeFirstResponder(self)
            }
        }
        override func performKeyEquivalent(with event: NSEvent) -> Bool { guard active else { return false }; capture(event); return true }
        override func keyDown(with event: NSEvent) { if active { capture(event) } else { super.keyDown(with:event) } }
        private func capture(_ event: NSEvent) {
            var parts: [String] = []; let flags = event.modifierFlags
            let shortcutModifiers = flags.intersection([.command,.control,.option,.shift])
            if event.keyCode == 53 && shortcutModifiers.isEmpty {
                onCancel?()
                return
            }
            if flags.contains(.command) { parts.append("cmd") }; if flags.contains(.control) { parts.append("ctrl") }; if flags.contains(.option) { parts.append("alt") }; if flags.contains(.shift) { parts.append("shift") }
            let special: [UInt16:String] = [48:"tab",123:"left",124:"right",125:"down",126:"up",36:"return",53:"escape",49:"space",51:"delete"]
            guard let key = special[event.keyCode] ?? event.charactersIgnoringModifiers?.lowercased(), !key.isEmpty else { return }
            parts.append(key); let result = parts.joined(separator:"+")
            if KeyShortcut.parse(result) != nil { onCapture?(result) }
        }
    }
}
