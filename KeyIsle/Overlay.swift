import SwiftUI

let modifierFlags: [NSEvent.ModifierFlags] = [.shift, .control, .option, .command]

func eventFlags(_ keys: [UInt16]) -> CGEventFlags {
    var flags = CGEventFlags()
    let masks: [CGEventFlags] = [.maskShift, .maskControl, .maskAlternate, .maskCommand]
    for i in modifierCodes.indices where keys.contains(modifierCodes[i]) { flags.insert(masks[i]) }
    return flags
}

// 单击用两个叠放的实心箭头，连发用三个分开的实心箭头。
private struct WheelGlyph: Shape {
    let repeats: Bool

    func path(in rect: CGRect) -> Path {
        var path = Capsule().path(in: rect)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.midX + x * rect.width, y: rect.midY + y * rect.width)
        }
        if repeats {
            for offset: CGFloat in [-0.5, 0, 0.5] {
                path.move(to: point(0, offset - 0.2))
                path.addLine(to: point(0.27, offset + 0.17))
                path.addLine(to: point(-0.27, offset + 0.17))
                path.closeSubpath()
            }
        } else {
            // 只画后方箭头露出的部分，沿前方箭头的斜边留出细缝。
            path.addLines([point(0, -0.39), point(0.33, 0.11), point(0.198, 0.11),
                           point(0, -0.19), point(-0.198, 0.11), point(-0.33, 0.11)])
            path.closeSubpath()
            path.addLines([point(0, -0.11), point(0.33, 0.39), point(-0.33, 0.39)])
            path.closeSubpath()
        }
        return path
    }
}

// 反引号画成长顿号，左上细、右下圆，随按钮等比缩放。
private struct BacktickGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 80
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.midX + x * scale, y: rect.midY + y * scale)
        }

        var path = Path()
        path.move(to: point(-8.3, -7.2))
        path.addCurve(to: point(-7.2, -8.9), control1: point(-9.7, -8.6), control2: point(-8.6, -9.7))
        path.addCurve(to: point(6.6, 3.9), control1: point(-2.6, -5.9), control2: point(3, -0.9))
        path.addCurve(to: point(3.2, 5.9), control1: point(9.2, 7.3), control2: point(5.7, 9.3))
        path.addCurve(to: point(-8.3, -7.2), control1: point(0.2, 1.9), control2: point(-4, -3))
        path.closeSubpath()
        return path
    }
}

// 以 80 pt 设计稿为基准，绘制和发送点击共用同一个箭尾坐标。
private struct ClickGlyph: View {
    let pad: Pad

    var body: some View {
        let scale = pad.size / 80
        let center = pad.size / 2
        let offset = pad.clickOffset
        let tail = CGPoint(x: center + offset.x, y: center + offset.y)
        let tip = CGPoint(x: center - offset.x, y: center - offset.y)
        let arm = 10 * scale
        let cross = Path { path in
            path.move(to: CGPoint(x: tail.x - arm, y: tail.y))
            path.addLine(to: CGPoint(x: tail.x + arm, y: tail.y))
            path.move(to: CGPoint(x: tail.x, y: tail.y - arm))
            path.addLine(to: CGPoint(x: tail.x, y: tail.y + arm))
        }
        let arrow = Path { path in
            path.move(to: tail)
            path.addLine(to: tip)
            path.move(to: CGPoint(x: tip.x, y: center + 5 * scale))
            path.addLine(to: tip)
            path.addLine(to: CGPoint(x: center + (offset.x > 0 ? 5 : -5) * scale, y: tip.y))
        }
        ZStack {
            outlined(cross, width: 2.2, color: Color(red: 0.63, green: 0.71, blue: 0.82))
                .compositingGroup().opacity(0.83)
            outlined(arrow, width: 5.6, color: Color(red: 0.96, green: 0.97, blue: 1))
        }
    }

    private func outlined(_ path: Path, width: CGFloat, color: Color) -> some View {
        let style = StrokeStyle(lineWidth: width * pad.size / 80, lineCap: .round, lineJoin: .round)
        var border = style
        border.lineWidth += 2.6 * pad.size / 80
        return path.stroke(Color(red: 0.09, green: 0.13, blue: 0.21), style: border)
            .overlay(path.stroke(color, style: style))
    }
}

// 常驻开关使用独立的不透明度，调试开关仅影响映射按钮。
struct KeyGlyph: View {
    static var debug = false

    let pad: Pad
    var isPreset = false
    var pressed = false
    var selected = false
    var keysVisible: Bool?

    var body: some View {
        Group {
            if pad.mouse?.isClick == true {
                ClickGlyph(pad: pad)
                    .shadow(color: selected ? .blue : .clear, radius: 4)
            } else {
                standardGlyph
            }
        }
        .frame(width: pad.size, height: pad.size)
        .overlay {
            if selected && pad.mouse?.isClick != true {
                Circle().strokeBorder(.white, lineWidth: 2)
                    .shadow(color: .blue, radius: 5)
            }
        }
        .compositingGroup()
        .opacity(keysVisible != nil ? 0.65 : (Self.debug ? 0.06 : 1))
        .contentShape(Circle())
        .accessibilityLabel(keysVisible.map { $0 ? "隐藏按键" : "显示按键" } ?? pad.mapping)
    }

    private var standardGlyph: some View {
        let title = pad.label.isEmpty ? pad.mapping : pad.label
        let mouse = pad.label.isEmpty ? pad.mouse : nil
        return Circle()
            .fill(Color.black.opacity(pressed ? min(1, pad.opacity + 0.25) : pad.opacity))
            .overlay(Circle().strokeBorder(.white.opacity(pressed ? 0.60 : 0.20), lineWidth: 1))
            .overlay {
                if let keysVisible {
                    Image(systemName: keysVisible ? "eye.slash" : "eye")
                        .font(.system(size: pad.size * 0.42, weight: .medium))
                        .foregroundStyle(.white.opacity(0.92))
                } else if pad.label.isEmpty && pad.mouse == nil && pad.keys == [50] {
                    BacktickGlyph().fill(.white.opacity(0.60))
                } else if mouse?.isScroll == true {
                    WheelGlyph(repeats: pad.repeats)
                        .fill(style: FillStyle(eoFill: true))
                        .frame(width: pad.size * 0.32, height: pad.size * 0.64)
                        .rotationEffect(.degrees(mouse == .up ? 0 : 180))
                        .foregroundStyle(.white.opacity(0.97))
                } else if let mouse,
                          let icon = NSImage(named: mouse == .side5 ? "MouseSideUp" : "MouseSideDown") {
                    // AppKit 同时支持资源目录和直接打包的 PNG，缺图时回退到按键文字。
                    Image(nsImage: icon)
                        .renderingMode(.original)
                        .resizable()
                        .scaledToFit()
                        .frame(height: pad.size * 0.65)
                        .accessibilityHidden(true)
                } else {
                    Text(verbatim: title)
                        .font(.system(size: pad.size * 0.32, weight: .regular))
                        .foregroundStyle(.white.opacity(isPreset ? 0.65 : 0.97))
                        .lineLimit(1).minimumScaleFactor(0.2)
                        .padding(.horizontal, pad.size * 0.09)
                }
            }

    }
}

// 两种模式共用屏幕坐标计算位移，保留按下点与按钮中心的偏移。
struct PadGesture {
    let original: Pad
    let start: CGPoint
    let timestamp: TimeInterval
    private(set) var dragging = false
    private var moved = false

    init(original: Pad, start: CGPoint, timestamp: TimeInterval) {
        self.original = original
        self.start = start
        self.timestamp = timestamp
    }

    enum Result {
        case pending, tap, move(Pad)
    }

    mutating func update(at point: CGPoint, time: TimeInterval, ended: Bool, area: PadArea) -> Result {
        let dx = point.x - start.x
        let dy = point.y - start.y
        let displaced = hypot(dx, dy) >= 4
        if displaced { moved = true }
        guard time - timestamp >= 0.35 else {
            return ended && !moved ? .tap : .pending
        }
        guard dragging || displaced else { return .pending }
        dragging = true
        var pad = original
        let center = pad.center(in: area)
        pad.move(to: CGPoint(x: center.x + dx, y: center.y - dy), in: area)
        return .move(pad)
    }
}

// 键盘按钮直接接收点击。鼠标操作按钮只显示图形，让系统鼠标事件命中所在位置的内容。
final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    private(set) var pad: Pad
    private let face: NSHostingView<KeyGlyph>
    private let area: PadArea
    private let slot: Int32
    private let onVisibilityClick: ((_ isDoubleClick: Bool) -> Void)?
    private var pendingToggle: DispatchWorkItem?
    private static weak var active: KeyPanel?
    private var releaseTimer: Timer?
    private var pendingMouseUp: CGEvent?
    private var gesture: PadGesture?
    private static weak var repeating: KeyPanel?
    private var repeatTask: Task<Void, Never>?
    var onMove: ((Pad) -> Void)?
    var onMenu: ((KeyPanel, CGPoint) -> Void)?

    init(pad: Pad, slot: Int, area: PadArea, isPreset: Bool = false,
         onVisibilityClick: ((_ isDoubleClick: Bool) -> Void)? = nil) {
        self.onVisibilityClick = onVisibilityClick
        self.pad = pad
        self.slot = Int32(slot)
        self.area = area
        face = NSHostingView(rootView: KeyGlyph(pad: pad, isPreset: isPreset))
        let point = pad.center(in: area)
        let frame = NSRect(x: area.desktop.minX + point.x - pad.size / 2,
                           y: area.desktop.maxY - point.y - pad.size / 2,
                           width: pad.size, height: pad.size)
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        if onVisibilityClick != nil {
            level = NSWindow.Level(rawValue: Self.pointerLevel.rawValue + 1)
        } else {
            level = pad.mouse?.isClick == true ? Self.pointerLevel : .floating
        }
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        ignoresMouseEvents = pad.mouse != nil
        if pad.mouse != nil {
            contentView = face
        } else {
            let button = KeyFace(frame: NSRect(origin: .zero, size: frame.size))
            face.frame = button.bounds
            button.addSubview(face)
            contentView = button
        }
    }

    static let pointerLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        // 透明边距可以超出屏幕，实际点击点由 Pad.move 限制。
        if pad.mouse?.isClick == true { return frameRect }
        return super.constrainFrameRect(frameRect, to: screen)
    }

    func updateVisibilityIcon(keysVisible: Bool) {
        face.rootView.keysVisible = keysVisible
        contentView?.setAccessibilityElement(true)
        contentView?.setAccessibilityRole(.button)
        contentView?.setAccessibilityLabel(keysVisible ? "隐藏按键" : "显示按键")
    }

    private func showPress(_ pressed: Bool) {
        var glyph = face.rootView
        glyph.pressed = pressed
        glyph.selected = gesture != nil
        face.rootView = glyph
    }

    fileprivate func beginLeftClick() {
        Self.repeating?.endLeftClick()
        guard gesture == nil else { return }
        if let onVisibilityClick {
            // 只延迟眼睛的单击，避免双击切换方案时先隐藏按键。
            if let pendingToggle {
                pendingToggle.cancel()
                self.pendingToggle = nil
                onVisibilityClick(true)
            } else {
                let work = DispatchWorkItem { [weak self] in
                    guard let self, self.isVisible else { return }
                    self.pendingToggle = nil
                    self.onVisibilityClick?(false)
                }
                pendingToggle = work
                DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: work)
            }
            return
        }
        guard let target = NSWorkspace.shared.frontmostApplication,
              target.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        let start = ContinuousClock.now
        trigger()
        guard pad.repeats else { return }

        Self.repeating = self
        let interval = Duration.milliseconds(pad.repeatIntervalMS)
        let deadline = start + .seconds(10)
        let pid = target.processIdentifier
        repeatTask = Task { @MainActor [weak self] in
            var next = start + interval
            while !Task.isCancelled {
                do {
                    try await Task.sleep(until: min(next, deadline), clock: .continuous)
                } catch { return }
                guard !Task.isCancelled, let self else { return }
                // 远控可能丢失松开事件。移动不能延长本次按压的截止时间。
                guard ContinuousClock.now < deadline, self.isVisible, self.isOnActiveSpace,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                      NSBezierPath(ovalIn: self.frame).contains(NSEvent.mouseLocation) else {
                    self.endLeftClick()
                    return
                }
                self.trigger()
                // 主线程繁忙时跳过错过的触发，不补发。
                next = ContinuousClock.now + interval
            }
        }
    }

    private func trigger() {
        // 快速连点时先松开上一组，避免把修饰键或侧键带到下一次。
        Self.active?.endPress()
        if let mouse = pad.mouse {
            if mouse.isScroll {
                guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1,
                                          wheel1: mouse.rawValue, wheel2: 0, wheel3: 0) else { return }
                showPress(true)
                event.flags = []
                event.post(tap: .cghidEventTap)
                return
            }
            guard let location = CGEvent(source: nil)?.location,
                  let down = sideEvent(mouse, type: .otherMouseDown, at: location),
                  let up = sideEvent(mouse, type: .otherMouseUp, at: location) else { return }
            pendingMouseUp = up
            down.post(tap: .cghidEventTap)
        } else {
            pad.keys.withUnsafeBufferPointer { pressButton(slot, $0.baseAddress, Int32($0.count)) }
        }
        Self.active = self
        let duration = Double.random(in: 0.018...0.024)
        let timer = Timer(fire: Date(timeIntervalSinceNow: duration), interval: 0, repeats: false) { [weak self] _ in
            self?.endPress()
        }
        releaseTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        showPress(true)
    }

    private func sideEvent(_ action: MouseAction, type: CGEventType, at location: CGPoint) -> CGEvent? {
        // CGMouseButton 只有左、右、中三个命名值，侧键通过事件的按钮编号指定。
        guard let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: location,
                                  mouseButton: .center) else { return nil }
        event.setIntegerValueField(.mouseEventButtonNumber, value: Int64(action.rawValue))
        event.setIntegerValueField(.mouseEventClickState, value: 1)
        event.flags = []
        return event
    }

    private func endPress() {
        guard let timer = releaseTimer else { return }
        timer.invalidate()
        releaseTimer = nil
        Self.active = nil
        if let up = pendingMouseUp {
            pendingMouseUp = nil
            if let current = CGEvent(source: nil) {
                up.location = current.location
                up.timestamp = current.timestamp
            }
            up.post(tap: .cghidEventTap)
        } else {
            releaseSlot(slot)
        }
        showPress(false)
    }

    fileprivate func dragLeftClick(to point: CGPoint) {
        if !NSBezierPath(ovalIn: frame).contains(point) { endLeftClick() }
    }

    // 停止后续触发，已经发出的键盘或侧键事件仍按原定时长自动松键。
    fileprivate func endLeftClick() {
        repeatTask?.cancel()
        repeatTask = nil
        if Self.repeating === self { Self.repeating = nil }
        if pad.mouse?.isScroll == true && face.rootView.pressed { showPress(false) }
    }

    func cancelPress() {
        pendingToggle?.cancel()
        pendingToggle = nil
        endLeftClick()
        endPress()
        if let gesture, gesture.dragging { move(to: gesture.original) }
        gesture = nil
        if face.rootView.pressed || face.rootView.selected { showPress(false) }
    }

    // 普通按键由窗口接收右键。鼠标操作窗口需要穿透，右键由 MouseInput 转交。
    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .rightMouseDown, .rightMouseDragged, .rightMouseUp:
            let point = convertPoint(toScreen: event.locationInWindow)
            if event.type == .rightMouseDown {
                guard NSBezierPath(ovalIn: frame).contains(point) else { return }
                beginPositioning(at: point, time: event.timestamp)
            } else {
                updatePositioning(at: point, time: event.timestamp, ended: event.type == .rightMouseUp)
            }
        default:
            super.sendEvent(event)
        }
    }

    fileprivate func beginPositioning(at point: CGPoint, time: TimeInterval) {
        Self.repeating?.endLeftClick()
        cancelPress()
        gesture = PadGesture(original: pad, start: point, timestamp: time)
        showPress(false)
    }

    fileprivate func updatePositioning(at point: CGPoint, time: TimeInterval, ended: Bool, clickProxy: CGEventTapProxy? = nil) {
        guard let result = gesture?.update(at: point, time: time, ended: ended, area: area) else { return }
        if ended {
            gesture = nil
            showPress(false)
        }
        switch result {
        case .tap:
            if let clickProxy {
                postClick(proxy: clickProxy)
                return
            }
            // 先退出事件回调，再进入菜单的事件循环。
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isVisible else { return }
                self.onMenu?(self, point)
            }
        case .move(let value):
            guard let onMove else { return }
            move(to: value)
            if ended { onMove(pad) }
        case .pending: break
        }
    }

    private func postClick(proxy: CGEventTapProxy) {
        Self.active?.endPress()
        let offset = pad.clickOffset
        let point = CGPoint(x: frame.midX + offset.x,
                            y: CGDisplayBounds(CGMainDisplayID()).height - frame.midY + offset.y)
        let left = pad.mouse == .left
        let button: CGMouseButton = left ? .left : .right
        guard let down = CGEvent(mouseEventSource: nil, mouseType: left ? .leftMouseDown : .rightMouseDown,
                                 mouseCursorPosition: point, mouseButton: button),
              let up = CGEvent(mouseEventSource: nil, mouseType: left ? .leftMouseUp : .rightMouseUp,
                               mouseCursorPosition: point, mouseButton: button) else { return }
        // 从当前监听器之后投递，避免合成点击再次命中悬浮按钮。
        for event in [down, up] {
            event.flags = []
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            event.tapPostEvent(proxy)
        }
    }

    private func move(to value: Pad) {
        pad = value
        let point = pad.center(in: area)
        setFrameOrigin(CGPoint(x: area.desktop.minX + point.x - pad.size / 2,
                               y: area.desktop.maxY - point.y - pad.size / 2))
    }
}

// 键盘映射直接通过按键窗口接收左键手势。
private final class KeyFace: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        NSBezierPath(ovalIn: frame).contains(point) ? self : nil
    }

    override func accessibilityPerformPress() -> Bool {
        guard let panel = window as? KeyPanel, accessibilityRole() == .button else { return false }
        panel.beginLeftClick()
        return true
    }

    override func mouseDown(with event: NSEvent) {
        (window as? KeyPanel)?.beginLeftClick()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let panel = window as? KeyPanel else { return }
        panel.dragLeftClick(to: panel.convertPoint(toScreen: event.locationInWindow))
    }

    override func mouseUp(with event: NSEvent) {
        (window as? KeyPanel)?.endLeftClick()
    }
}

// 仅截获从鼠标操作按钮内开始的点击。匹配的拖动和松开也需要拦截，避免传给下方应用。
final class MouseInput {
    private let panels: [KeyPanel]
    private weak var visibilityButton: KeyPanel?
    private var tap: CFMachPort?
    private var left: KeyPanel?
    private var right: KeyPanel?
    var menuOpen = false

    init?(panels: [KeyPanel], visibilityButton: KeyPanel?) {
        self.visibilityButton = visibilityButton
        self.panels = panels
        let types: [CGEventType] = [.leftMouseDown, .leftMouseDragged, .leftMouseUp,
                                    .rightMouseDown, .rightMouseDragged, .rightMouseUp]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
            options: .defaultTap, eventsOfInterest: mask, callback: { proxy, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let input = Unmanaged<MouseInput>.fromOpaque(context).takeUnretainedValue()
                return input.handle(type, event, proxy: proxy) ? nil : Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
            let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else { return nil }
        self.tap = tap
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    deinit {
        if let tap { CFMachPortInvalidate(tap) }
    }

    private func handle(_ type: CGEventType, _ event: CGEvent, proxy: CGEventTapProxy) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            cancel()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        let point = event.unflippedLocation
        let time = TimeInterval(event.timestamp) / 1_000_000_000
        switch type {
        case .leftMouseDown, .rightMouseDown:
            guard !menuOpen else { return false }
            // 常驻开关层级更高，重叠时将整个手势留给开关。
            if let button = visibilityButton, button.isVisible, button.isOnActiveSpace,
               NSBezierPath(ovalIn: button.frame).contains(point) { return false }
            let panel = panels.last {
                $0.frame.contains(point) && $0.isVisible && $0.isOnActiveSpace &&
                    $0.occlusionState.contains(.visible) && NSBezierPath(ovalIn: $0.frame).contains(point)
            }
            if type == .leftMouseDown {
                left?.cancelPress()
                left = panel
                if let panel, panel.pad.mouse?.isClick == true {
                    if right === panel { right = nil }
                    panel.beginPositioning(at: point, time: time)
                } else {
                    panel?.beginLeftClick()
                }
            } else {
                right?.cancelPress()
                if left === panel { left = nil }
                right = panel
                panel?.beginPositioning(at: point, time: time)
            }
            return panel != nil
        case .leftMouseDragged, .leftMouseUp:
            guard let left else { return false }
            let ended = type == .leftMouseUp
            if ended { self.left = nil }
            if left.pad.mouse?.isClick == true {
                left.updatePositioning(at: point, time: time, ended: ended, clickProxy: proxy)
            } else if ended {
                left.endLeftClick()
            } else {
                left.dragLeftClick(to: point)
            }
        case .rightMouseDragged, .rightMouseUp:
            guard let right else { return false }
            let ended = type == .rightMouseUp
            if ended { self.right = nil }
            right.updatePositioning(at: point, time: time, ended: ended)
        default: return false
        }
        return true
    }

    func cancel() {
        left?.cancelPress()
        right?.cancelPress()
        left = nil
        right = nil
    }
}
