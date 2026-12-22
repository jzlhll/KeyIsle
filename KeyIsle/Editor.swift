import SwiftUI

enum Recording: Equatable {
    case single, chord

    var prompt: String { self == .single ? "请按键盘按键、侧上或侧下" : "等待键盘输入…" }

    var title: String {
        switch self {
        case .single: return "按下一个键"
        case .chord: return "同时按下 2～3 个键"
        }
    }
}

// 所有修改先写入草稿，窗口关闭时由调用方决定是否保存。
final class Draft: ObservableObject {
    @Published var layout: Layout
    @Published var selection: UUID?
    @Published var recording: Recording?
    @Published var captured: [UInt16] = []
    @Published var message = ""
    @Published var area: PadArea
    private var adding = false
    private var pressedSide: MouseAction?

    init(_ layout: Layout, area: PadArea) {
        self.layout = layout
        self.area = area
    }

    var profile: Profile {
        get { layout.activeProfile }
        set { layout.activeProfile = newValue }
    }

    var selected: Pad? { profile.pads.first { $0.id == selection } }

    func update(_ pad: Pad) {
        guard let index = profile.pads.firstIndex(where: { $0.id == pad.id }) else { return }
        var value = pad
        if value.mouse?.isClick != true && value.y < 0 { value.y = 0 }
        profile.pads[index] = value
    }

    func deselect() {
        NSApp.keyWindow?.makeFirstResponder(nil)
        selection = nil
    }

    func selectProfile(_ index: Int) {
        deselect()
        layout.current = index
    }

    func newProfile(copy: Bool) {
        let next = copy ? Profile(name: profile.name + " 副本", pads: profile.pads)
                        : Profile(name: "方案 \(layout.profiles.count + 1)", pads: [])
        layout.profiles.append(next)
        selectProfile(layout.profiles.count - 1)
    }

    func deleteProfile() {
        guard layout.isCustom else { return }
        deselect()
        var next = layout
        next.profiles.remove(at: next.current)
        next.current = min(next.current, next.profiles.count - 1)
        layout = next
    }

    func insert(_ value: Pad) {
        deselect()
        var pad = value
        let origin = pad.center(in: area)
        // 在目标位置附近查找空位，避免连续添加时按钮完全重叠。
        let step = pad.size + 10
        let columns = max(1, Int(area.width / step))
        let rows = max(1, Int(area.height / step))
        var points = [origin]
        for row in 0..<rows {
            for column in 0..<columns {
                points.append(CGPoint(x: area.width / 2 + Double(column - columns / 2) * step,
                                      y: area.height / 2 + Double(row - rows / 2) * step))
            }
        }
        func distance(_ p: CGPoint, _ q: CGPoint) -> Double { hypot(p.x - q.x, p.y - q.y) }
        for point in points.sorted(by: { distance($0, origin) < distance($1, origin) }) {
            pad.move(to: point, in: area)
            if profile.pads.allSatisfy({ distance($0.center(in: area), pad.center(in: area)) >= ($0.size + pad.size) / 2 }) {
                break
            }
        }
        profile.pads.append(pad)
        selection = pad.id
    }

    func deleteSelected() {
        guard let id = selection else { return }
        deselect()
        profile.pads.removeAll { $0.id == id }
    }

    func record(_ mode: Recording, new: Bool = false) {
        NSApp.keyWindow?.makeFirstResponder(nil)
        adding = new
        pressedSide = nil
        message = ""
        captured = []
        recording = mode
    }

    func handle(_ event: NSEvent) -> Bool {
        if event.type == .scrollWheel {
            guard recording == nil, var pad = selected else { return false }
            let delta = event.scrollingDeltaY
            if delta != 0 {
                let amount = event.hasPreciseScrollingDeltas ? delta * 0.4 : (delta > 0 ? 4.0 : -4.0)
                pad.resize(pad.size + amount, in: area)
                update(pad)
            }
            return true
        }
        guard let mode = recording else {
            guard event.type == .keyDown, !(event.window?.firstResponder is NSTextView) else { return false }
            if (event.keyCode == 51 || event.keyCode == 117) && !event.isARepeat {
                deleteSelected()
                return true
            }
            if event.keyCode == 53 { deselect(); return true }
            return false
        }
        if event.type == .otherMouseDown || event.type == .otherMouseUp {
            guard mode == .single, let mouse = MouseAction(rawValue: Int32(event.buttonNumber)),
                  mouse == .side4 || mouse == .side5 else { return false }
            if event.type == .otherMouseDown {
                pressedSide = mouse
            } else if pressedSide == mouse {
                pressedSide = nil
                applyMapping(keys: [], mouse: mouse)
            }
            return true
        }
        let flags = modifierFlags.indices.filter { event.modifierFlags.contains(modifierFlags[$0]) }
            .map { modifierCodes[$0] }
        if event.type == .keyDown {
            guard !event.isARepeat else { return true }
            if mode == .chord && captured.count == 3 { return true }
            guard keyNames[event.keyCode] != nil else {
                message = "暂不支持此键，请重新按键"
                captured = []
                return true
            }
            capture(flags + [event.keyCode], mode: mode)
        } else if event.type == .flagsChanged {
            if flags.isEmpty && !captured.isEmpty {
                finish(mode)
            } else {
                capture(flags, mode: mode)
            }
        } else if event.type == .keyUp && captured.contains(event.keyCode) {
            finish(mode)
        }
        return true
    }

    private func capture(_ codes: [UInt16], mode: Recording) {
        var keys = captured
        for code in codes where !keys.contains(code) {
            if mode == .chord && keys.count == 3 { break }
            keys.append(code)
        }
        if !keys.isEmpty { message = "" }
        captured = keys
    }

    private func finish(_ mode: Recording) {
        let modifiers = modifierCodes.filter { captured.contains($0) }
        let ordinary = captured.filter { !modifierCodes.contains($0) }
        let keys = modifiers + ordinary
        defer { captured = [] }
        guard (mode == .single ? keys.count == 1 : (2...3).contains(keys.count)) else {
            message = mode == .single ? "请只按一个键" : "请同时按下 2～3 个键"
            return
        }
        applyMapping(keys: keys, mouse: nil)
    }

    private func applyMapping(keys: [UInt16], mouse: MouseAction?) {
        if adding {
            insert(Pad(keys: keys, mouse: mouse))
        } else if var pad = selected {
            pad.keys = keys
            pad.mouse = mouse
            update(pad)
        }
        recording = nil
    }
}

@ViewBuilder
private func mouseOptions(_ select: @escaping (MouseAction) -> Void) -> some View {
    Button { select(.up) } label: { Label(MouseAction.up.title, systemImage: "chevron.up.2") }
    Button { select(.down) } label: { Label(MouseAction.down.title, systemImage: "chevron.down.2") }
    Divider()
    Button(MouseAction.side5.title) { select(.side5) }
    Button(MouseAction.side4.title) { select(.side4) }
    Divider()
    Button { select(.left) } label: { Label(MouseAction.left.title, systemImage: "arrow.up.left") }
    Button { select(.right) } label: { Label(MouseAction.right.title, systemImage: "arrow.up.right") }
}

// 编辑画布上左右键共用同一个手势，松开时才决定是否显示属性菜单。
private struct EditorInput: NSViewRepresentable {
    let draft: Draft
    let pad: Pad

    func makeNSView(context: Context) -> MouseView { MouseView() }

    func updateNSView(_ view: MouseView, context: Context) {
        view.input = self
    }

    final class MouseView: NSView {
        var input: EditorInput!
        private var gesture: PadGesture?
        private var button = 0

        override func hitTest(_ point: NSPoint) -> NSView? {
            NSBezierPath(ovalIn: frame).contains(point) ? self : nil
        }

        override func mouseDown(with event: NSEvent) { begin(event) }
        override func rightMouseDown(with event: NSEvent) { begin(event) }
        override func mouseDragged(with event: NSEvent) { update(event, ended: false) }
        override func rightMouseDragged(with event: NSEvent) { update(event, ended: false) }
        override func mouseUp(with event: NSEvent) { update(event, ended: true) }
        override func rightMouseUp(with event: NSEvent) { update(event, ended: true) }

        private func begin(_ event: NSEvent) {
            button = event.buttonNumber
            input.draft.deselect()
            gesture = PadGesture(original: input.pad, start: event.locationInWindow, timestamp: event.timestamp)
        }

        private func update(_ event: NSEvent, ended: Bool) {
            guard event.buttonNumber == button,
                  let result = gesture?.update(at: event.locationInWindow, time: event.timestamp,
                                               ended: ended, area: input.draft.area) else { return }
            if ended { gesture = nil }
            switch result {
            case .tap: input.draft.selection = input.pad.id
            case .move(let pad): input.draft.update(pad)
            case .pending: break
            }
        }
    }
}

// 编辑画布和悬浮窗口共用同一套按键坐标。
struct Editor: View {
    @ObservedObject var draft: Draft
    let close: (Bool) -> Void
    @State private var collapsed = false
    @State private var confirmingDelete = false
    @State private var confirmingClear = false
    @State private var renaming = false
    @State private var name = ""

    var body: some View {
        GeometryReader { _ in
            ZStack(alignment: .top) {
                Color.black.opacity(0.14).onTapGesture { draft.deselect() }
                ForEach(draft.profile.pads) { pad in
                    KeyGlyph(pad: pad, isPreset: draft.layout.isPreset, selected: draft.selection == pad.id)
                        .overlay {
                            if !draft.layout.isPreset { EditorInput(draft: draft, pad: pad) }
                        }
                        .position(pad.center(in: draft.area))
                }
                if let pad = draft.selected {
                    Inspector(draft: draft, pad: pad)
                        .id(pad.id)
                        .position(inspectorPoint(pad, draft.area))
                }
                VStack(spacing: 0) {
                    if !collapsed { toolbar }
                    Button { collapsed.toggle() } label: {
                        Image(systemName: collapsed ? "chevron.down" : "chevron.up")
                            .font(.headline).frame(width: 50, height: 24)
                            .background(.black.opacity(0.68), in: Capsule())
                    }.buttonStyle(.plain).padding(.top, 5)
                }
                if let mode = draft.recording {
                    modal {
                        VStack(spacing: 18) {
                            Text(mode.title).font(.title2)
                            Text(draft.captured.isEmpty ? mode.prompt : keyTitle(draft.captured))
                                .font(.title3.monospaced()).foregroundStyle(.secondary)
                            Text(draft.message.isEmpty ? "松开按键后自动确认" : draft.message)
                            Button { draft.recording = nil } label: {
                                Text("取消录入")
                                    .font(.headline)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                        .padding(.top, 26)
                        .padding([.horizontal, .bottom], 12)
                        .frame(width: 344)
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .alert("重命名方案", isPresented: $renaming) {
            TextField("方案名称", text: $name)
            Button("取消", role: .cancel) {}
            Button("确定") {
                let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { draft.profile.name = clean }
            }
        }
        .alert("清空当前方案的全部按键？", isPresented: $confirmingClear) {
            Button("取消", role: .cancel) {}.keyboardShortcut(.defaultAction)
            Button("确认清空", role: .destructive) {
                draft.deselect()
                draft.profile.pads.removeAll()
            }
        } message: {
            Text("将移除「\(draft.profile.name)」中的 \(draft.profile.pads.count) 个按键。其他方案不受影响。")
        }
        .alert("删除当前方案？", isPresented: $confirmingDelete) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { draft.deleteProfile() }
        }
    }

    private func inspectorPoint(_ pad: Pad, _ size: PadArea) -> CGPoint {
        let p = pad.center(in: size)
        let offset = pad.size / 2 + 165
        let x = p.x > size.width / 2 ? p.x - offset : p.x + offset
        let margin: CGFloat = pad.repeats ? 192 : 174
        return CGPoint(x: min(size.width - 155, max(155, x)),
                       y: min(size.height - margin, max(margin + (collapsed ? 0 : 68), p.y)))
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(Array(draft.layout.allProfiles.enumerated()), id: \.element.id) { index, profile in
                    Button((index == draft.layout.current ? "✓  " : "") + profile.name) { draft.selectProfile(index) }
                }
                Divider()
                Button("新建方案") { draft.newProfile(copy: false) }
                Button("复制当前方案") { draft.newProfile(copy: true) }
                Button("重命名") { rename() }.disabled(!draft.layout.isCustom)
                Button("删除方案") { confirmingDelete = true }.disabled(!draft.layout.isCustom)
            } label: { Text(draft.profile.name).lineLimit(1) }
            .frame(minWidth: 100, maxWidth: 195)
            if draft.layout.isCustom {
                Button { rename() } label: { Image(systemName: "pencil") }.help("重命名")
            }
            Spacer(minLength: 0)
            if draft.layout.isPreset {
                Text("预置方案只读")
                Button("复制后编辑") { draft.newProfile(copy: true) }
            } else {
                Button("＋ 单个按键") { draft.record(.single, new: true) }
                Button("＋ 组合键") { draft.record(.chord, new: true) }
                Menu("＋ 鼠标操作") {
                    mouseOptions { draft.insert(Pad(keys: [], mouse: $0)) }
                }.fixedSize()
                Divider().frame(height: 24)
                Button("清空") { confirmingClear = true }
                    .disabled(draft.profile.pads.isEmpty)
            }
            Button("取消") { close(false) }
            Button("保存") { close(true) }.buttonStyle(.borderedProminent).tint(.blue)
        }
        .controlSize(.large).padding(.horizontal, 18).padding(.vertical, 12)
        // 为右上角的常驻开关留出空间，避免遮挡保存按钮。
        .padding(.trailing, 80)
        .background(Color.black.opacity(0.62))
    }

    private func rename() {
        name = draft.profile.name
        renaming = true
    }

    private func modal<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ZStack {
            Color.black.opacity(0.44).onTapGesture {}
            content()
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                .shadow(radius: 16)
        }
    }
}

// 属性面板跟随选中的按键，外观修改实时反映到画布。
private struct Inspector: View {
    @ObservedObject var draft: Draft
    let pad: Pad

    private func binding<T>(_ path: WritableKeyPath<Pad, T>) -> Binding<T> {
        Binding(get: { pad[keyPath: path] }, set: { value in
            guard var current = draft.selected, current.id == pad.id else { return }
            current[keyPath: path] = value
            draft.update(current)
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text(pad.mapping).font(.title3.bold()).lineLimit(1)
                Spacer()
                Menu("更改映射") {
                    Button("单个按键") { draft.record(.single) }
                    Button("组合键") { draft.record(.chord) }
                    Divider()
                    Menu("鼠标操作") { mouseOptions(setMouse) }
                }.fixedSize()
            }
            if pad.mouse?.isClick == true {
                Text("轻点在箭尾十字中心单击，长按可拖动定位")
                    .foregroundStyle(.secondary)
            } else {
                TextField(pad.mouse == nil ? "按钮文字，留空显示映射" : "按钮文字，留空显示图标", text: binding(\.label))
                    .textFieldStyle(.roundedBorder)
                Picker("触发方式", selection: binding(\.repeats)) {
                    Text("单击").tag(false)
                    Text("长按连发").tag(true)
                }.pickerStyle(.segmented)
                if pad.repeats {
                    HStack {
                        Text("间隔")
                        let interval = binding(\.repeatIntervalMS)
                        Slider(value: Binding(get: { Double(interval.wrappedValue) },
                                              set: { interval.wrappedValue = Int($0.rounded()) }),
                               in: Double(Pad.repeatRange.lowerBound)...Double(Pad.repeatRange.upperBound), step: 50)
                        Text("\(pad.repeatIntervalMS) ms").monospacedDigit().frame(width: 64, alignment: .trailing)
                    }
                    Text("按下立即触发，移出即停，最长 10 秒")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    Text(pad.mouse?.isScroll == true ? "左键按下滚动一格，按住不连滚" : "左键按下触发一次，自动松键")
                        .foregroundStyle(.secondary)
                }
            }
            HStack {
                Text("直径")
                Slider(value: Binding(get: { pad.size }, set: { value in
                    var next = pad
                    next.resize(value, in: draft.area)
                    draft.update(next)
                }), in: 32...200, step: 1)
                Text("\(Int(pad.size)) pt").monospacedDigit().frame(width: 52, alignment: .trailing)
            }
            if pad.mouse?.isClick != true {
                HStack {
                    Text("底色")
                    Slider(value: binding(\.opacity), in: 0...1, step: 0.01)
                    Text("\(Int((pad.opacity * 100).rounded()))%").monospacedDigit().frame(width: 52, alignment: .trailing)
                }
            }
            Divider()
            HStack {
                Button("删除", role: .destructive) { draft.deleteSelected() }
                Spacer()
                Button("完成") { draft.deselect() }.buttonStyle(.borderedProminent)
            }
        }
        .padding(18).frame(width: 290)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.15)))
        .shadow(color: .black.opacity(0.3), radius: 14, y: 4)
    }

    private func setMouse(_ mouse: MouseAction) {
        var value = pad
        value.mouse = mouse
        if mouse.isClick { value.repeats = false }
        value.keys = []
        draft.update(value)
    }
}
