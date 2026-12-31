import AppKit

// 悬浮按钮与脚本共用单次输入，持续移动由独立的按键槽管理。
final class InputTap {
    private(set) static weak var active: InputTap?
    private let slot: Int32
    private var releaseTimer: Timer?
    private var pendingMouseUp: CGEvent?
    private var onRelease: (() -> Void)?

    init(slot: Int32) {
        self.slot = slot
    }

    // 键盘和侧键松开后回调，滚轮立即发送一格，无需松开。
    func send(keys: [UInt16], mouse: MouseAction?, onRelease: (() -> Void)? = nil) -> Bool {
        // 快速连点时先松开上一组，避免把修饰键或侧键带到下一次。
        Self.active?.end()
        if let mouse {
            guard !mouse.isClick else { return false }
            if mouse.isScroll {
                guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1,
                                          wheel1: mouse.rawValue, wheel2: 0, wheel3: 0) else { return false }
                event.flags = []
                event.post(tap: .cghidEventTap)
                return true
            }
            guard let location = CGEvent(source: nil)?.location,
                  let down = sideEvent(mouse, type: .otherMouseDown, at: location),
                  let up = sideEvent(mouse, type: .otherMouseUp, at: location) else { return false }
            pendingMouseUp = up
            down.post(tap: .cghidEventTap)
        } else {
            keys.withUnsafeBufferPointer { pressButton(slot, $0.baseAddress, Int32($0.count)) }
        }
        self.onRelease = onRelease
        Self.active = self
        let duration = Double.random(in: 0.018...0.024)
        let timer = Timer(fire: Date(timeIntervalSinceNow: duration), interval: 0, repeats: false) { [weak self] _ in
            self?.end()
        }
        releaseTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        return true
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

    func end() {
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
        let callback = onRelease
        onRelease = nil
        callback?()
    }
}
