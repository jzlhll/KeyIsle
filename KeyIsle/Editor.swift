import SwiftUI

enum Recording: Equatable {
    case single, chord, shortcut(Int)

    var title: String {
        switch self {
        case .single: return "按下一个键"
        case .chord: return "同时按下组合键"
        case .shortcut: return "按下修饰键和一个普通键"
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
    @Published var showShortcuts = false
    var area: CGSize
    private var adding = false

    init(_ layout: Layout, area: CGSize) {
        self.layout = layout
        self.area = area
    }

    var profile: Profile {
        get { layout.profiles[layout.current] }
        set { layout.profiles[layout.current] = newValue }
    }

    var selected: Pad? { profile.pads.first { $0.id == selection } }

    func update(_ pad: Pad) {
        guard let index = profile.pads.firstIndex(where: { $0.id == pad.id }) else { return }
        profile.pads[index] = pad
    }

    func deselect() {
        NSApp.keyWindow?.makeFirstResponder(nil)
        selection = nil
        showShortcuts = false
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
        guard layout.profiles.count > 1 else { return }
        deselect()
        var next = layout
        next.profiles.remove(at: next.current)
        next.current = min(next.current, next.profiles.count - 1)
        layout = next
    }

    func insert(_ value: Pad) {
        deselect()
        var pad = value
        pad.id = UUID()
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
        let flags = modifierFlags.indices.filter { event.modifierFlags.contains(modifierFlags[$0]) }
            .map { modifierCodes[$0] }
        if event.type == .keyDown {
            guard !event.isARepeat else { return true }
            guard keyNames[event.keyCode] != nil else {
                message = "暂不支持此键，请重新按键"
                captured = []
                return true
            }
            for code in flags + [event.keyCode] where !captured.contains(code) { captured.append(code) }
        } else if event.type == .flagsChanged {
            if flags.isEmpty && !captured.isEmpty {
                finish(mode)
            } else {
                for code in flags where !captured.contains(code) { captured.append(code) }
            }
        } else if event.type == .keyUp && captured.contains(event.keyCode) {
            finish(mode)
        }
        return true
    }

    private func finish(_ mode: Recording) {
        let modifiers = modifierCodes.filter { captured.contains($0) }
        let ordinary = captured.filter { !modifierCodes.contains($0) }
        let keys = modifiers + ordinary
        defer { captured = [] }
        switch mode {
        case .shortcut(let index):
            guard !modifiers.isEmpty, ordinary.count == 1 else {
                message = "需要至少一个修饰键和一个普通键"
                return
            }
            var bindings = layout.bindings
            guard bindings[1 - index] != keys else {
                message = "两个快捷键不能相同"
                return
            }
            bindings[index] = keys
            layout.shortcuts = bindings
        case .single, .chord:
            guard (mode == .single ? keys.count == 1 : keys.count >= 2) else {
                message = mode == .single ? "请只按一个键" : "请同时按下两个或更多键"
                return
            }
            if adding {
                insert(Pad(keys: keys))
            } else if var pad = selected {
                pad.keys = keys
                pad.wheel = nil
                update(pad)
            }
        }
        recording = nil
    }
}

@ViewBuilder
private func wheelOptions(_ select: @escaping (Wheel) -> Void) -> some View {
    Button { select(.up) } label: { Label(Wheel.up.title, systemImage: "chevron.up.2") }
    Button { select(.down) } label: { Label(Wheel.down.title, systemImage: "chevron.down.2") }
}

// 画布和运行时窗口使用相同的可见屏幕区域。
struct Editor: View {
    @ObservedObject var draft: Draft
    let close: (Bool) -> Void
    @State private var collapsed = false
    @State private var moving: Pad?
    @State private var confirmingDelete = false
    @State private var renaming = false
    @State private var name = ""

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                Color.black.opacity(0.14).onTapGesture { draft.deselect() }
                ForEach(draft.profile.pads) { pad in
                    KeyGlyph(pad: pad, selected: draft.selection == pad.id)
                        .gesture(drag(pad))
                        .position(pad.center(in: proxy.size))
                }
                if let pad = draft.selected, moving == nil {
                    Inspector(draft: draft, pad: pad)
                        .id(pad.id)
                        .position(inspectorPoint(pad, proxy.size))
                }
                VStack(spacing: 0) {
                    if !collapsed { toolbar }
                    Button { collapsed.toggle() } label: {
                        Image(systemName: collapsed ? "chevron.down" : "chevron.up")
                            .font(.headline).frame(width: 50, height: 24)
                            .background(.black.opacity(0.68), in: Capsule())
                    }.buttonStyle(.plain).padding(.top, 5)
                }
                if draft.showShortcuts && draft.recording == nil {
                    modal { shortcuts }
                }
                if let mode = draft.recording {
                    modal {
                        Text(mode.title).font(.title2)
                        Text(draft.captured.isEmpty ? "等待键盘输入…" : keyTitle(draft.captured))
                            .font(.title3.monospaced()).foregroundStyle(.secondary)
                        Text(draft.message.isEmpty ? "松开按键后自动确认" : draft.message)
                        Button("取消录入") { draft.recording = nil }
                    }
                }
            }
            .coordinateSpace(name: "desktop")
            .onChange(of: proxy.size) { draft.area = $0 }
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
        .alert("删除当前方案？", isPresented: $confirmingDelete) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { draft.deleteProfile() }
        }
    }

    private func drag(_ pad: Pad) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("desktop"))
            .onChanged { value in
                if moving == nil {
                    draft.deselect()
                    draft.selection = pad.id
                    moving = pad
                }
                guard var original = moving else { return }
                let start = original.center(in: draft.area)
                original.move(to: CGPoint(x: start.x + value.translation.width,
                                          y: start.y + value.translation.height), in: draft.area)
                draft.update(original)
            }
            .onEnded { _ in moving = nil }
    }

    private func inspectorPoint(_ pad: Pad, _ size: CGSize) -> CGPoint {
        let p = pad.center(in: size)
        let offset = pad.size / 2 + 165
        let x = p.x > size.width / 2 ? p.x - offset : p.x + offset
        return CGPoint(x: min(size.width - 155, max(155, x)),
                       y: min(size.height - 174, max(collapsed ? 174 : 242, p.y)))
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(Array(draft.layout.profiles.enumerated()), id: \.element.id) { index, profile in
                    Button((index == draft.layout.current ? "✓  " : "") + profile.name) { draft.selectProfile(index) }
                }
                Divider()
                Button("新建方案") { draft.newProfile(copy: false) }
                Button("复制当前方案") { draft.newProfile(copy: true) }
                Button("重命名") { rename() }
                Button("删除方案") { confirmingDelete = true }.disabled(draft.layout.profiles.count < 2)
            } label: { Text(draft.profile.name).lineLimit(1) }
            .frame(minWidth: 100, maxWidth: 195)
            Button { rename() } label: { Image(systemName: "pencil") }.help("重命名")
            Spacer(minLength: 0)
            Button("＋ 单个按键") { draft.record(.single, new: true) }
            Button("＋ 组合键") { draft.record(.chord, new: true) }
            Menu("＋ 滚轮") {
                wheelOptions { draft.insert(Pad(keys: [], wheel: $0)) }
            }.fixedSize()
            Button { draft.deselect(); draft.showShortcuts = true } label: {
                Image(systemName: "keyboard")
            }.help("全局快捷键")
            Divider().frame(height: 24)
            Button("清空") { draft.deselect(); draft.profile.pads = [] }
            Button("取消") { close(false) }
            Button("保存") { close(true) }.buttonStyle(.borderedProminent).tint(.blue)
        }
        .controlSize(.large).padding(.horizontal, 18).padding(.vertical, 12)
        .background(Color.black.opacity(0.62))
    }

    private func rename() {
        name = draft.profile.name
        renaming = true
    }

    private func modal<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ZStack {
            Color.black.opacity(0.44).onTapGesture {}
            VStack(spacing: 18, content: content).padding(26).frame(minWidth: 344)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                .shadow(radius: 16)
        }
    }

    private var shortcuts: some View {
        VStack(spacing: 16) {
            Text("全局快捷键").font(.title2)
            ForEach(0..<2) { i in
                HStack {
                    Text(i == 0 ? "显示或隐藏按键" : "编辑按键布局")
                    Spacer()
                    Button(keyTitle(draft.layout.bindings[i])) { draft.record(.shortcut(i)) }
                }
            }
            HStack {
                Button("恢复默认") { draft.layout.shortcuts = nil }
                Spacer()
                Button("完成") { draft.showShortcuts = false }.buttonStyle(.borderedProminent)
            }
        }.frame(width: 300)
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
                    wheelOptions(setWheel)
                }.fixedSize()
            }
            TextField(pad.wheel == nil ? "按钮文字，留空显示映射" : "按钮文字，留空显示滚轮图标", text: binding(\.label))
                .textFieldStyle(.roundedBorder)
            if pad.wheel != nil {
                HStack {
                    Text("修饰键")
                    ForEach(modifierCodes, id: \.self) { key in
                        Toggle(keyNames[key] ?? "", isOn: Binding(
                            get: { pad.keys.contains(key) },
                            set: { enabled in
                                var value = pad
                                value.keys = modifierCodes.filter { $0 == key ? enabled : pad.keys.contains($0) }
                                draft.update(value)
                            }
                        )).toggleStyle(.button)
                    }
                }
                Text("单击一格，按住连续滚动").foregroundStyle(.secondary)
            } else {
                Text("按住发送，松开释放").foregroundStyle(.secondary)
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
            HStack {
                Text("底色")
                Slider(value: binding(\.opacity), in: 0...1, step: 0.01)
                Text("\(Int((pad.opacity * 100).rounded()))%").monospacedDigit().frame(width: 52, alignment: .trailing)
            }
            Divider()
            HStack {
                Button("复制") { draft.insert(pad) }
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

    private func setWheel(_ wheel: Wheel) {
        var value = pad
        value.wheel = wheel
        value.keys = modifierCodes.filter { pad.keys.contains($0) }
        draft.update(value)
    }
}
