import SwiftUI

let modifierFlags: [NSEvent.ModifierFlags] = [.shift, .control, .option, .command]

func eventFlags(_ keys: [UInt16]) -> CGEventFlags {
    var flags = CGEventFlags()
    let masks: [CGEventFlags] = [.maskShift, .maskControl, .maskAlternate, .maskCommand]
    for i in modifierCodes.indices where keys.contains(modifierCodes[i]) { flags.insert(masks[i]) }
    return flags
}

// 镂空的三个箭头沿滚轮排列，透出按钮底色。
private struct WheelGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Capsule().path(in: rect)
        let unit = rect.width
        for offset: CGFloat in [-0.5, 0, 0.5] {
            let y = rect.midY + offset * unit
            path.move(to: CGPoint(x: rect.midX, y: y - 0.2 * unit))
            path.addLine(to: CGPoint(x: rect.midX + 0.27 * unit, y: y + 0.17 * unit))
            path.addLine(to: CGPoint(x: rect.midX - 0.27 * unit, y: y + 0.17 * unit))
            path.closeSubpath()
        }
        return path
    }
}

// 编辑和使用时共用按钮外观，透明度只作用于背景。
struct KeyGlyph: View {
    let pad: Pad
    var pressed = false
    var selected = false

    var body: some View {
        let title = pad.label.isEmpty ? pad.mapping : pad.label
        Circle()
            .fill(Color.black.opacity(pressed ? min(1, pad.opacity + 0.25) : pad.opacity))
            .overlay(Circle().strokeBorder(.white.opacity(pressed ? 0.55 : 0.15), lineWidth: 1))
            .overlay {
                if let wheel = pad.wheel, pad.label.isEmpty {
                    HStack(spacing: pad.size * 0.05) {
                        if !pad.keys.isEmpty {
                            Text(verbatim: keyTitle(pad.keys))
                                .font(.system(size: pad.size * 0.23))
                                .lineLimit(1).minimumScaleFactor(0.2)
                        }
                        WheelGlyph()
                            .fill(style: FillStyle(eoFill: true))
                            .frame(width: pad.size * 0.32, height: pad.size * 0.64)
                            .rotationEffect(.degrees(wheel == .up ? 0 : 180))
                    }
                    .frame(maxWidth: pad.size * 0.75)
                    .foregroundStyle(.white.opacity(0.92))
                } else {
                    Text(verbatim: title)
                        .font(.system(size: pad.size * 0.32, weight: .regular))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1).minimumScaleFactor(0.2)
                        .padding(.horizontal, pad.size * 0.09)
                }
            }
            .frame(width: pad.size, height: pad.size)
            .overlay {
                if selected {
                    Circle().strokeBorder(.white, lineWidth: 2)
                        .shadow(color: .blue, radius: 5)
                }
            }
            .contentShape(Circle())
            .accessibilityLabel(pad.mapping)
    }
}

// 使用模式下只有每个按钮占用的窗口接收点击，保留前台应用的键盘焦点。
final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(pad: Pad, slot: Int, screen: NSRect) {
        let point = pad.center(in: screen.size)
        let frame = NSRect(x: screen.minX + point.x - pad.size / 2,
                           y: screen.maxY - point.y - pad.size / 2,
                           width: pad.size, height: pad.size)
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let button = KeyFace(frame: NSRect(origin: .zero, size: frame.size))
        button.slot = Int32(slot)
        button.contentView = NSHostingView(rootView: KeyGlyph(pad: pad))
        contentView = button
    }

    func cancelPress() {
        (contentView as? KeyFace)?.endPress()
    }
}

// 按下时确定滚动目标，按住期间只向同一进程的同一窗口发送滚轮事件。
private struct ScrollTarget {
    let pid: pid_t
    let windowNumber: Int
    let location: CGPoint

    private var isVisible: Bool {
        guard let screen = NSScreen.screens.first else { return false }
        // Quartz 以主屏左上角为原点，AppKit 以左下角为原点。
        let point = NSPoint(x: location.x, y: screen.frame.maxY - location.y)
        return NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) == windowNumber
    }

    static func find(for pid: pid_t) -> ScrollTarget? {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                      kCGNullWindowID) as? [[String: Any]] else { return nil }
        for window in windows {
            guard window[kCGWindowOwnerPID as String] as? pid_t == pid,
                  window[kCGWindowLayer as String] as? Int == 0,
                  window[kCGWindowAlpha as String] as? Double != 0,
                  let number = window[kCGWindowNumber as String] as? Int,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  frame.width > 1, frame.height > 1 else { continue }
            for y: CGFloat in [0.5, 0.35, 0.65] {
                for x: CGFloat in [0.5, 0.65, 0.35] {
                    let point = CGPoint(x: frame.minX + frame.width * x, y: frame.minY + frame.height * y)
                    let target = ScrollTarget(pid: pid, windowNumber: number, location: point)
                    if target.isVisible { return target }
                }
            }
            // 当前窗口被遮挡时，不滚动同一应用的其他窗口。
            return nil
        }
        return nil
    }

    var canRepeat: Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == pid && isVisible
    }

    func scroll(_ direction: Wheel, flags: CGEventFlags) {
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1,
                                  wheel1: direction.rawValue, wheel2: 0, wheel3: 0) else { return }
        // 直接投递时显式标出接收窗口。落点仅用于应用内命中，不向全局 HID 写入坐标。
        event.flags = flags
        event.location = location
        event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(windowNumber))
        event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(windowNumber))
        event.postToPid(pid)
    }
}

// 跟踪一次按压，在松开、切换应用或目标窗口被遮挡时停止滚动。
private final class KeyFace: NSView {
    var slot: Int32 = 0
    var contentView: NSHostingView<KeyGlyph>! {
        didSet {
            contentView.frame = bounds
            addSubview(contentView)
        }
    }
    private var pressed = false
    private var repeatTimer: Timer?
    private var pad: Pad { contentView.rootView.pad }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        NSBezierPath(ovalIn: frame).contains(point) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        guard !pressed, let target = NSWorkspace.shared.frontmostApplication,
              target.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        let pid = target.processIdentifier
        let scrollTarget = pad.wheel == nil ? nil : ScrollTarget.find(for: pid)
        if pad.wheel != nil && scrollTarget == nil {
            NSLog("No visible scroll target for pid %d", pid)
            return
        }
        pressed = true
        contentView.rootView = KeyGlyph(pad: pad, pressed: true)
        if !pad.keys.isEmpty {
            pad.keys.withUnsafeBufferPointer { pressButton(slot, $0.baseAddress, Int32($0.count)) }
        }
        guard let direction = pad.wheel, let scrollTarget else { return }
        let flags = eventFlags(pad.keys)
        scrollTarget.scroll(direction, flags: flags)
        let timer = Timer(fire: Date(timeIntervalSinceNow: 0.35), interval: 0.1, repeats: true) { [weak self] _ in
            guard let self, self.pressed else { return }
            guard NSEvent.pressedMouseButtons & 1 != 0, scrollTarget.canRepeat else {
                self.endPress()
                return
            }
            scrollTarget.scroll(direction, flags: flags)
        }
        repeatTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    override func mouseUp(with event: NSEvent) { endPress() }

    func endPress() {
        guard pressed else { return }
        pressed = false
        repeatTimer?.invalidate()
        repeatTimer = nil
        releaseSlot(slot)
        contentView.rootView = KeyGlyph(pad: pad)
    }
}
