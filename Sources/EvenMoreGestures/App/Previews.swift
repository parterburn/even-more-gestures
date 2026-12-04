import SwiftUI
import GestureCore

enum PreviewGesture: String, CaseIterable {
    case rotate, pinch, spread, left, right, click, tap
    var title: String {
        switch self {
        case .rotate: return "Next tab"
        case .pinch: return "Close tab"
        case .spread: return "New tab"
        case .left: return "Left sidebar"
        case .right: return "Right sidebar"
        case .click: return "Middle-click"
        case .tap: return "Middle-click"
        }
    }
    var instruction: String {
        switch self {
        case .rotate: return "Rotate with 2 fingers"
        case .pinch: return "Pinch with 3 fingers"
        case .spread: return "Spread with 3 fingers"
        case .left: return "Swipe left with 4 fingers"
        case .right: return "Swipe right with 4 fingers"
        case .click: return "Click with 3 fingers"
        case .tap: return "Tap with 3 fingers"
        }
    }
}

extension GestureAction {
    var gestureName: String {
        gestureName(inverted: false)
    }
    func gestureName(inverted: Bool, sidebarTap: Bool = false) -> String {
        switch self {
        case .toggleLeftSidebar where sidebarTap: return "Tap left half"
        case .toggleRightSidebar where sidebarTap: return "Tap right half"
        case .nextTab: return "Rotate right"
        case .previousTab: return "Rotate left"
        case .closeTab: return "Pinch in"
        case .newTab: return "Spread out"
        // Spread right after a pinch closes a tab; named apart so the two Spread rows differ.
        case .reopenClosedTab: return "Spread out after closing a tab"
        case .toggleLeftSidebar: return inverted ? "Swipe right" : "Swipe left"
        case .toggleRightSidebar: return inverted ? "Swipe left" : "Swipe right"
        }
    }
    func gestureInstruction(pinchFingerCount: Int = 3, inverted: Bool = false, sidebarTap: Bool = false) -> String {
        switch self {
        case .toggleLeftSidebar where sidebarTap: return "Tap with 4 fingers on the left half"
        case .toggleRightSidebar where sidebarTap: return "Tap with 4 fingers on the right half"
        case .nextTab, .previousTab: return "\(gestureName(inverted: inverted)) · 2 fingers"
        case .closeTab, .newTab, .reopenClosedTab: return "\(gestureName(inverted: inverted)) · \(pinchFingerCount) fingers"
        case .toggleLeftSidebar, .toggleRightSidebar: return "\(gestureName(inverted: inverted)) · 4 fingers"
        }
    }
}

struct ActionGestureCue: View {
    let action: GestureAction
    var pinchFingerCount = 3
    var isActive = true
    var inverted = false
    /// Sidebars toggle with a 4-finger tap on one half of the trackpad instead of a swipe.
    var sidebarTap = false
    /// An Off gesture: drawn still and in grayscale.
    var isOff = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if isOff {
                offGlyph
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || !isActive)) { context in
                    let phase = reduceMotion ? 0.6 : context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.6) / 2.6
                    cueCanvas(progress: 0.15 + 0.85 * sin(phase * .pi))
                }
            }
        }
        .frame(width: 46, height: 46)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(action.gestureInstruction(pinchFingerCount: pinchFingerCount, inverted: inverted, sidebarTap: sidebarTap))
    }

    /// An Off gesture: a plain, still symbol in gray, not a frozen frame of the animation.
    private var offGlyph: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 11).fill(Color.secondary.opacity(0.06))
            RoundedRectangle(cornerRadius: 11).stroke(Color.secondary.opacity(0.2), lineWidth: 1)
            Image(systemName: offSymbol).font(.system(size: 17, weight: .regular)).foregroundStyle(.secondary)
        }.padding(1)
    }
    private var offSymbol: String {
        switch action {
        case .nextTab: return "arrow.clockwise"
        case .previousTab: return "arrow.counterclockwise"
        case .closeTab: return "arrow.down.right.and.arrow.up.left"
        case .newTab, .reopenClosedTab: return "arrow.up.left.and.arrow.down.right"
        case .toggleLeftSidebar: return "sidebar.left"
        case .toggleRightSidebar: return "sidebar.right"
        }
    }

    private func cueCanvas(progress: Double) -> some View {
        Canvas { context, size in
                let pad = CGRect(x: 1, y: 1, width: size.width - 2, height: size.height - 2)
                context.fill(Path(roundedRect: pad, cornerRadius: 11), with: .color(.accentColor.opacity(0.09)))
                context.stroke(Path(roundedRect: pad, cornerRadius: 11), with: .color(.accentColor.opacity(0.22)), lineWidth: 1)
                let center = CGPoint(x: size.width / 2, y: size.height / 2)

                switch action {
                case .nextTab, .previousTab:
                    let clockwise = action == .nextTab
                    let start = clockwise ? -2.30 : 0.84
                    let end = clockwise ? 0.84 : -2.30
                    var guide = Path()
                    guide.addArc(center: center, radius: 13, startAngle: .radians(start), endAngle: .radians(end), clockwise: !clockwise)
                    context.stroke(guide, with: .color(.accentColor.opacity(0.16)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    var arc = Path()
                    arc.addArc(center: center, radius: 13, startAngle: .radians(start), endAngle: .radians(start + (end - start) * progress), clockwise: !clockwise)
                    context.stroke(arc, with: .color(.accentColor), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    let angle = start + (end - start) * progress
                    let arrowPoint = CGPoint(x: center.x + cos(angle) * 13, y: center.y + sin(angle) * 13)
                    context.fill(Path(ellipseIn: CGRect(x: arrowPoint.x - 3.5, y: arrowPoint.y - 3.5, width: 7, height: 7)), with: .color(.accentColor))
                    for direction in [-1.0, 1.0] {
                        let finger = CGPoint(x: center.x + direction * cos(angle) * 7, y: center.y + direction * sin(angle) * 7)
                        context.fill(Path(ellipseIn: CGRect(x: finger.x - 3.2, y: finger.y - 3.2, width: 6.4, height: 6.4)), with: .color(.primary.opacity(0.78)))
                    }
                case .closeTab, .newTab, .reopenClosedTab:
                    let spreading = action != .closeTab
                    let startDistance = spreading ? 5.0 : 14.0
                    let distance = spreading ? startDistance + progress * 9 : startDistance - progress * 9
                    for index in 0..<pinchFingerCount {
                        let angle = Double(index) * (2 * .pi / Double(pinchFingerCount)) - .pi / 2
                        let start = CGPoint(x: center.x + cos(angle) * startDistance, y: center.y + sin(angle) * startDistance)
                        let point = CGPoint(x: center.x + cos(angle) * distance, y: center.y + sin(angle) * distance)
                        var trail = Path(); trail.move(to: start); trail.addLine(to: point)
                        context.stroke(trail, with: .color(.accentColor.opacity(0.38)), style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
                        context.fill(Path(ellipseIn: CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)), with: .color(.accentColor))
                        context.stroke(Path(ellipseIn: CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)), with: .color(.white.opacity(0.65)), lineWidth: 0.7)
                    }
                case .toggleLeftSidebar where sidebarTap, .toggleRightSidebar where sidebarTap:
                    // The tapped half lights up as four fingers press on it.
                    let left = action == .toggleLeftSidebar
                    let half = CGRect(x: left ? pad.minX : center.x, y: pad.minY, width: pad.width / 2, height: pad.height)
                    context.fill(Path(roundedRect: half.insetBy(dx: 2, dy: 2), cornerRadius: 9), with: .color(.accentColor.opacity(0.10 + 0.14 * progress)))
                    var divider = Path(); divider.move(to: CGPoint(x: center.x, y: pad.minY + 6)); divider.addLine(to: CGPoint(x: center.x, y: pad.maxY - 6))
                    context.stroke(divider, with: .color(.accentColor.opacity(0.3)), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                    let tapX = center.x + (left ? -11 : 11)
                    let lift = (1 - progress) * 3
                    for index in 0..<4 {
                        let point = CGPoint(x: tapX + CGFloat(index) * 3.6 - 5.4, y: center.y - lift + CGFloat(abs(index - 1)) * 1.6)
                        context.fill(Path(ellipseIn: CGRect(x: point.x - 2.4, y: point.y - 2.4, width: 4.8, height: 4.8)), with: .color(.primary.opacity(0.8)))
                    }
                case .toggleLeftSidebar, .toggleRightSidebar:
                    let left = (action == .toggleLeftSidebar) != inverted
                    let offset = (progress - 0.5) * 17 * (left ? -1 : 1)
                    let arrow = left ? "‹" : "›"
                    context.draw(Text(arrow).font(.system(size: 27, weight: .medium)).foregroundStyle(Color.accentColor), at: CGPoint(x: center.x + (left ? -11 : 11), y: center.y - 1))
                    for index in 0..<4 {
                        let start = CGPoint(x: center.x + CGFloat(index - 1) * 5, y: center.y + CGFloat(abs(index - 1)) * 1.8)
                        let point = CGPoint(x: start.x + offset, y: start.y)
                        var trail = Path(); trail.move(to: start); trail.addLine(to: point)
                        context.stroke(trail, with: .color(.accentColor.opacity(0.38)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                        context.fill(Path(ellipseIn: CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6)), with: .color(.primary.opacity(0.8)))
                    }
                }
            }
    }
}

struct GesturePreview: View {
    let gesture: PreviewGesture
    var pinchFingerCount = 3
    var isActive = true
    /// The smaller version shown in a gesture's Options sheet.
    var compact = false
    /// Invert direction: a swipe left opens the right sidebar, and the other way round.
    var inverted = false
    /// Sidebars toggle with a 4-finger tap on the left or right half instead of a swipe.
    var sidebarTap = false
    // Sizes as typed properties, so the large TimelineView/Canvas body below stays easy to type-check.
    private var stageHeight: CGFloat { compact ? 104 : 133 }
    private var captionSize: CGFloat { compact ? 11 : 12 }
    private var columnSpacing: CGFloat { compact ? 8 : 13 }
    private var outerPadding: CGFloat { compact ? 12 : 20 }
    private var cornerRadius: CGFloat { compact ? 12 : 16 }
    private var instruction: String {
        switch gesture {
        case .pinch: return "Pinch with \(pinchFingerCount) fingers"
        case .spread: return "Spread with \(pinchFingerCount) fingers"
        case .left where sidebarTap: return "Tap with 4 fingers on the left half"
        case .right where sidebarTap: return "Tap with 4 fingers on the right half"
        default: return gesture.instruction
        }
    }
    private var windowCaption: String {
        guard inverted else { return gesture.title }
        switch gesture {
        case .left: return PreviewGesture.right.title
        case .right: return PreviewGesture.left.title
        default: return gesture.title
        }
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0/30, paused: reduceMotion || !isActive)) { context in
            let phase = reduceMotion ? 0.65 : context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3.5) / 3.5
            let progress = min(1, max(0, (phase - 0.12)/0.68))
            HStack(spacing: 16) {
                VStack(spacing: 13) {
                    Canvas { ctx, size in
                        let pad = CGRect(x: 16, y: 8, width: size.width-32, height: size.height-16)
                        ctx.fill(Path(roundedRect: pad, cornerRadius: 15), with: .linearGradient(Gradient(colors: [Color(nsColor: .controlBackgroundColor), Color(nsColor: .separatorColor).opacity(0.14)]), startPoint: .zero, endPoint: CGPoint(x: 0,y:size.height)))
                        ctx.stroke(Path(roundedRect: pad, cornerRadius: 15), with: .color(.secondary.opacity(0.4)), lineWidth: 1)
                        let cx = size.width/2, cy = size.height/2
                        let scale = min(size.width,size.height)
                        var points: [CGPoint] = []
                        switch gesture {
                        case .rotate:
                            let angle = -0.6 + progress*1.65
                            for sign in [-1.0,1.0] { points.append(CGPoint(x:cx+sign*cos(angle)*scale*0.20,y:cy+sign*sin(angle)*scale*0.20)) }
                            var guide = Path(); guide.addArc(center: CGPoint(x:cx,y:cy), radius: scale*0.2, startAngle:.radians(-0.6),endAngle:.radians(1.05),clockwise:false)
                            ctx.stroke(guide,with:.color(.accentColor.opacity(0.13)),style:StrokeStyle(lineWidth:3,lineCap:.round))
                            var arc = Path(); arc.addArc(center: CGPoint(x:cx,y:cy), radius: scale*0.2, startAngle:.radians(-0.6),endAngle:.radians(angle),clockwise:false)
                            ctx.stroke(arc,with:.color(.accentColor.opacity(0.5)),style:StrokeStyle(lineWidth:3,lineCap:.round))
                        case .pinch, .spread:
                            let startRadius = scale*(gesture == .pinch ? 0.28 : 0.12)
                            let radius = scale*(gesture == .pinch ? 0.28-progress*0.15 : 0.12+progress*0.17)
                            for i in 0..<pinchFingerCount {
                                let a = Double(i)*2*Double.pi/Double(pinchFingerCount)-Double.pi/2
                                let start = CGPoint(x:cx+cos(a)*startRadius,y:cy+sin(a)*startRadius)
                                let point = CGPoint(x:cx+cos(a)*radius,y:cy+sin(a)*radius)
                                var trail = Path(); trail.move(to:start); trail.addLine(to:point)
                                ctx.stroke(trail,with:.color(.accentColor.opacity(0.38)),style:StrokeStyle(lineWidth:3,lineCap:.round))
                                points.append(point)
                            }
                        case .left where sidebarTap, .right where sidebarTap:
                            // The trackpad's two halves, the tapped one lit, and four fingers pressing on it.
                            let left = gesture == .left
                            let half = CGRect(x: left ? pad.minX : cx, y: pad.minY, width: pad.width/2, height: pad.height)
                            let press = sin(progress * .pi)
                            ctx.fill(Path(roundedRect: half.insetBy(dx: 4, dy: 4), cornerRadius: 11), with: .color(.accentColor.opacity(0.06 + 0.12 * press)))
                            var divider = Path(); divider.move(to: CGPoint(x: cx, y: pad.minY + 10)); divider.addLine(to: CGPoint(x: cx, y: pad.maxY - 10))
                            ctx.stroke(divider, with: .color(.secondary.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            let restingY = cy - scale * 0.06
                            let touchY = restingY + press * scale * 0.08
                            for i in 0..<4 {
                                let start = CGPoint(x: half.midX + Double(i) * scale * 0.11 - scale * 0.165, y: restingY + Double(abs(i - 1)) * 3)
                                let point = CGPoint(x: start.x, y: touchY + Double(abs(i - 1)) * 3)
                                points.append(point)
                            }
                            let ripple = max(0, (progress - 0.45) / 0.55)
                            if ripple > 0 {
                                let radius = scale * (0.12 + ripple * 0.12)
                                ctx.stroke(Path(ellipseIn: CGRect(x: half.midX - radius, y: touchY - radius, width: radius*2, height: radius*2)), with: .color(.accentColor.opacity(0.45 * (1-ripple))), style: StrokeStyle(lineWidth: 2))
                            }
                        case .left, .right:
                            let offset = (progress-0.5)*scale*0.45*(gesture == .left ? -1 : 1)
                            for i in 0..<4 {
                                let start = CGPoint(x:cx+Double(i-2)*19+9,y:cy+Double(abs(i-1))*4)
                                let point = CGPoint(x:start.x+offset,y:start.y)
                                var trail = Path(); trail.move(to:start); trail.addLine(to:point)
                                ctx.stroke(trail,with:.color(.accentColor.opacity(0.38)),style:StrokeStyle(lineWidth:3,lineCap:.round))
                                points.append(point)
                            }
                        case .click, .tap:
                            let press = sin(progress * .pi)
                            let restingY = cy - scale * 0.08
                            let touchY = restingY + press * scale * (gesture == .click ? 0.15 : 0.10)
                            for i in 0..<3 {
                                let start = CGPoint(x:cx+Double(i-1)*scale*0.17,y:restingY)
                                let point = CGPoint(x:start.x,y:touchY)
                                var trail = Path(); trail.move(to:start); trail.addLine(to:point)
                                ctx.stroke(trail,with:.color(.accentColor.opacity(0.38)),style:StrokeStyle(lineWidth:3,lineCap:.round))
                                points.append(point)
                            }
                            let ripple = max(0, (progress - 0.45) / 0.55)
                            if ripple > 0 {
                                let radius = scale * (0.08 + ripple * 0.13)
                                ctx.stroke(Path(ellipseIn:CGRect(x:cx-radius,y:touchY-radius,width:radius*2,height:radius*2)),with:.color(.accentColor.opacity(0.45 * (1-ripple))),style:StrokeStyle(lineWidth:2))
                            }
                        }
                        for point in points {
                            ctx.fill(Path(ellipseIn:CGRect(x:point.x-13,y:point.y-13,width:26,height:26)),with:.color(.accentColor.opacity(0.12)))
                            ctx.fill(Path(ellipseIn:CGRect(x:point.x-8,y:point.y-8,width:16,height:16)),with:.color(.accentColor.opacity(0.85)))
                            ctx.stroke(Path(ellipseIn:CGRect(x:point.x-8,y:point.y-8,width:16,height:16)),with:.color(.white.opacity(0.65)),lineWidth:1)
                        }
                    }.frame(height: stageHeight)
                    Text(instruction).font(.system(size:captionSize)).foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity)
                VStack(spacing:columnSpacing) {
                    MiniWindow(gesture: gesture, progress: progress, compact: compact, inverted: inverted).frame(height:stageHeight)
                    Text(windowCaption).font(.system(size:captionSize)).foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity)
            }
        }.padding(outerPadding).background(.quaternary.opacity(0.35),in:RoundedRectangle(cornerRadius:cornerRadius))
        .accessibilityElement(children:.ignore).accessibilityLabel(instruction + ". " + windowCaption)
    }
}
private struct MiniWindow: View {
    let gesture: PreviewGesture
    let progress: Double
    var compact = false
    var inverted = false
    /// Which sidebar this swipe opens, after Invert direction.
    private var showsLeftSidebar: Bool { gesture == .left ? !inverted : gesture == .right && inverted }
    private var showsRightSidebar: Bool { gesture == .right ? !inverted : gesture == .left && inverted }
    private var titleBarHeight: CGFloat { compact ? 20 : 25 }
    private var tabPadding: CGFloat { compact ? 4 : 5 }
    private var tabBarHeight: CGFloat { compact ? 24 : 27 }
    private var lineSpacing: CGFloat { compact ? 5 : 7 }
    private var contentPadding: CGFloat { compact ? 10 : 15 }
    private var verticalInset: CGFloat { compact ? 6 : 8 }
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:4) {
                ForEach([Color.red.opacity(0.65),.yellow.opacity(0.75),.green.opacity(0.6)],id:\.self) { color in Circle().fill(color).frame(width:6,height:6) }
                Spacer()
                Image(systemName:"sidebar.left").font(.system(size:10)).foregroundStyle(.secondary)
            }.padding(.horizontal,10).frame(height:titleBarHeight).background(.quaternary.opacity(0.4))
            HStack(spacing:3) {
                ForEach(0..<3) { index in
                    RoundedRectangle(cornerRadius:4).fill(index == (progress > 0.5 ? 1 : 0) ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.07))
                        .overlay(Text(["Explore","Ideas","Notes"][index]).font(.system(size:9)).foregroundStyle(.secondary))
                        .opacity(gesture == .pinch && index == 1 ? 1-progress : 1)
                }
                if gesture == .spread { Image(systemName:"plus").font(.system(size:10)).opacity(progress) }
            }.padding(tabPadding).frame(height:tabBarHeight)
            HStack(spacing:0) {
                if showsLeftSidebar { sidebar.frame(width:progress*58) }
                VStack(alignment:.leading,spacing:lineSpacing) {
                    RoundedRectangle(cornerRadius:3).fill(Color.accentColor.opacity(0.2)).frame(width:70,height:8)
                    RoundedRectangle(cornerRadius:3).fill(.quaternary).frame(height:5)
                    RoundedRectangle(cornerRadius:3).fill(.quaternary).frame(width:95,height:5)
                    Spacer(minLength:0)
                }.padding(contentPadding).frame(maxWidth:.infinity,alignment:.leading)
                if showsRightSidebar { sidebar.frame(width:progress*58) }
            }.clipped()
        }.background(Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:9))
            .clipShape(RoundedRectangle(cornerRadius:9)).overlay(RoundedRectangle(cornerRadius:9).stroke(.secondary.opacity(0.23),lineWidth:1))
            .padding(.horizontal,9).padding(.vertical,verticalInset)
    }
    private var sidebar: some View {
        VStack(alignment:.leading,spacing:9) { ForEach(0..<3) { _ in Capsule().fill(Color.accentColor.opacity(0.18)).frame(height:4) }; Spacer(minLength:0) }.padding(10).background(Color.accentColor.opacity(0.04))
    }
}
