import Foundation

let keyNames: [UInt16: String] = [
    0:"A", 1:"S", 2:"D", 3:"F", 4:"H", 5:"G", 6:"Z", 7:"X", 8:"C", 9:"V",
    11:"B", 12:"Q", 13:"W", 14:"E", 15:"R", 16:"Y", 17:"T", 18:"1", 19:"2",
    20:"3", 21:"4", 22:"6", 23:"5", 24:"=", 25:"9", 26:"7", 27:"-", 28:"8", 29:"0",
    30:"]", 31:"O", 32:"U", 33:"[", 34:"I", 35:"P", 36:"Enter", 37:"L", 38:"J",
    39:"'", 40:"K", 41:";", 42:"\\", 43:",", 44:"/", 45:"N", 46:"M", 47:".",
    48:"Tab", 49:"Space", 50:"`", 51:"Delete", 53:"Esc", 55:"⌘", 56:"⇧", 58:"⌥", 59:"⌃",
    115:"Home", 119:"End", 116:"PgUp", 121:"PgDn", 117:"Del", 114:"Help",
    65:"Num .", 67:"Num *", 69:"Num +", 71:"Clear", 75:"Num /", 76:"Num Enter",
    78:"Num -", 81:"Num =", 82:"Num 0", 83:"Num 1", 84:"Num 2", 85:"Num 3",
    86:"Num 4", 87:"Num 5", 88:"Num 6", 89:"Num 7", 91:"Num 8", 92:"Num 9",
    123:"←", 124:"→", 125:"↓", 126:"↑", 122:"F1", 120:"F2", 99:"F3", 118:"F4",
    96:"F5", 97:"F6", 98:"F7", 100:"F8", 101:"F9", 109:"F10", 103:"F11", 111:"F12"
]

let modifierCodes: [UInt16] = [56, 59, 58, 55]

func keyTitle(_ keys: [UInt16]) -> String {
    keys.map { keyNames[$0] ?? "?" }.joined(separator: "+")
}

// 滚轮沿用旧方案的方向值。M4、M5 对应从零开始计数的系统鼠标键号。
enum MouseAction: Int32, Codable {
    case up = 1, down = -1, side4 = 3, side5 = 4, left = 5, right = 6

    var isClick: Bool { self == .left || self == .right }
    var isScroll: Bool { self == .up || self == .down }

    var title: String {
        switch self {
        case .up: return "滚上"
        case .down: return "滚下"
        case .side4: return "侧下"
        case .side5: return "侧上"
        case .left: return "左键"
        case .right: return "右键"
        }
    }
}

// 普通按键使用原桌面范围，鼠标左右键的画布额外覆盖底部程序坞。
struct PadArea {
    let screen: CGRect
    let desktop: CGRect
    let canvas: CGRect

    var width: CGFloat { desktop.width }
    var height: CGFloat { desktop.height }
}

struct Pad: Codable, Identifiable {
    var id = UUID()
    var keys: [UInt16]
    var mouse: MouseAction?
    var repeats = false
    var repeatIntervalMS = 300
    static let repeatRange = 100...2000
    var label = ""
    var size = 84.0
    var opacity = 0.40
    var x = 0.5
    var y = 0.5

    var mapping: String {
        mouse?.title ?? keyTitle(keys)
    }

    // 绘制、拖动边界和点击共用箭尾十字中心。
    var clickOffset: CGPoint {
        let distance = size * 13 / 80
        return CGPoint(x: mouse == .left ? distance : -distance, y: distance)
    }

    private func extraTravel(in area: PadArea) -> CGFloat {
        guard mouse?.isClick == true else { return 0 }
        return area.canvas.height - area.height + size / 2 - clickOffset.y - 1
    }

    // 保留旧布局的 0...1 坐标。负值只表示左右键越过原下界的比例，-1 对应屏幕底边。
    func center(in area: PadArea) -> CGPoint {
        let distance = y < 0 ? y * extraTravel(in: area) : y * (area.height - size)
        return CGPoint(x: size / 2 + x * (area.width - size), y: area.height - size / 2 - distance)
    }

    mutating func move(to point: CGPoint, in area: PadArea) {
        x = min(1, max(0, (point.x - size / 2) / max(1, area.width - size)))
        let distance = area.height - size / 2 - point.y
        let extra = extraTravel(in: area)
        if distance < 0 && extra > 0 {
            y = max(-1, distance / extra)
        } else {
            y = min(1, max(0, distance / max(1, area.height - size)))
        }
    }

    mutating func resize(_ diameter: Double, in area: PadArea) {
        let point = center(in: area)
        size = min(200, max(32, diameter))
        move(to: point, in: area)
    }
}

// 兼容旧版单主键和修饰键掩码，下一次保存时统一写为有序键码。
extension Pad {
    private enum Legacy: CodingKey { case key, modifiers, wheel }

    init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: CodingKeys.self)
        let old = try decoder.container(keyedBy: Legacy.self)
        mouse = try data.decodeIfPresent(MouseAction.self, forKey: .mouse)
            ?? old.decodeIfPresent(MouseAction.self, forKey: .wheel)
        repeats = try data.decodeIfPresent(Bool.self, forKey: .repeats) ?? false
        if mouse?.isClick == true { repeats = false }
        if let interval = try data.decodeIfPresent(Int.self, forKey: .repeatIntervalMS),
           Self.repeatRange.contains(interval) {
            repeatIntervalMS = interval
        }
        if mouse != nil {
            // 旧方案中的滚轮不再附带修饰键。
            keys = []
        } else if let list = try data.decodeIfPresent([UInt16].self, forKey: .keys) {
            keys = list
        } else {
            let mask = try old.decode(UInt32.self, forKey: .modifiers)
            let main = try old.decode(UInt16.self, forKey: .key)
            keys = modifierCodes.indices.filter { mask & (1 << $0) != 0 }.map { modifierCodes[$0] }
            if !keys.contains(main) { keys.append(main) }
        }
        id = try data.decode(UUID.self, forKey: .id)
        label = try data.decode(String.self, forKey: .label)
        size = try data.decode(Double.self, forKey: .size)
        opacity = try data.decode(Double.self, forKey: .opacity)
        x = try data.decode(Double.self, forKey: .x)
        y = try data.decode(Double.self, forKey: .y)
    }
}

struct Profile: Codable, Identifiable {
    var id = UUID()
    var name: String
    var pads: [Pad]
}

struct Layout {
    // 预置方案只重排按键，固定 ID 用于跨启动恢复选择。
    private var presets = [
        Profile(id: UUID(uuidString: "5C0EF3E7-C988-4613-A0A1-20B7C3EECE8A")!, name: "日常办公", pads: []),
        Profile(id: UUID(uuidString: "2126A74F-D8A3-45A3-98D4-8D9B6A19CD3F")!, name: "手机wow", pads: []),
        Profile(id: UUID(uuidString: "FBB04652-A0CA-497B-A42D-4EAEC37953CD")!, name: "7寸Pad wow", pads: [])
    ]

    private var presetClickPositions: [MouseAction: CGPoint] = [:]

    // 预置方案按可用屏幕排版，再转换成普通方案的相对坐标，复制后仍可直接编辑。
    mutating func arrangePresets(in area: PadArea) {
        let diameter = 96.0
        let inset = diameter / 2 + 14
        let left = max(inset, area.width * 0.026)
        let right = area.width - inset
        let step = min(max(diameter + 16, (area.width * 0.06).rounded()), floor((right - left) / 8))

        func pad(_ keys: [UInt16], mouse: MouseAction? = nil, size: Double = diameter,
                 x: CGFloat, y: CGFloat) -> Pad {
            var pad = Pad(keys: keys, mouse: mouse, size: size)
            if let mouse, let position = presetClickPositions[mouse] {
                pad.x = position.x
                pad.y = position.y
            } else {
                pad.move(to: CGPoint(x: x.rounded(), y: y.rounded()), in: area)
            }
            return pad
        }

        let mouseX = area.width * 0.78 - step / 2
        let mouseY = area.height * 0.36 - step / 2
        presets[0].pads = [
            pad([], mouse: .side4, x: mouseX, y: mouseY),
            pad([], mouse: .side5, x: mouseX + step, y: mouseY),
            pad([], mouse: .up, x: mouseX, y: mouseY + step),
            pad([], mouse: .down, x: mouseX + step, y: mouseY + step),
            pad([], mouse: .left, x: mouseX, y: mouseY + 2 * step),
            pad([], mouse: .right, x: mouseX + step, y: mouseY + 2 * step),
            pad([53], x: area.width * 0.06, y: max(110, area.height * 0.10))
        ]

        presets[1].pads = Self.phonePads(in: area)
        presets[2].pads = Self.tabletPads(in: area)
    }

    private static func phonePads(in area: PadArea) -> [Pad] {
        // 圆心在屏幕两侧，距屏幕底边 15% 屏高。换算为以可用桌面左上角为原点的坐标。
        let screenY = area.screen.minY + area.screen.height * 0.15
        let topToCenter = area.desktop.maxY - screenY
        let spacing: CGFloat = 160
        let outerRadius = 6 * spacing
        let topInset: CGFloat = 110
        let scale = min(1, area.width / 2560, area.height / 1314,
                        topToCenter / (topInset + spacing + outerRadius))
        let width = area.width / scale
        let height = area.height / scale
        let centerY = topToCenter / scale
        // 额外半径用屏幕点数表示，不随扇形缩放。
        let extraRadius: CGFloat = 2
        var pads: [Pad] = []

        func place(_ value: Pad, x: CGFloat, y: CGFloat) {
            var pad = value
            pad.size = pad.size * scale + 2 * extraRadius
            pad.move(to: CGPoint(x: (x * scale).rounded(), y: (y * scale).rounded()), in: area)
            pads.append(pad)
        }

        let diameter = 138.0
        func key(_ keys: UInt16...) -> Pad { Pad(keys: keys, size: diameter) }

        // 顶部按键与最外圈至少相隔一个键距，Space 保持在右下角。
        let topRow = [key(56, 8), key(56, 11), key(46)]
        for (index, pad) in topRow.enumerated() {
            place(pad, x: 250 + CGFloat(index) * spacing, y: topInset)
        }
        place(Pad(keys: [49], size: 171), x: width - 216, y: height - 114)

        // 用相同的弦长计算各圈角间距。程序坞占用边缘时，整排转动以保留圆弧。
        func arc(fromRight: Bool, radius: CGFloat, centerDegrees: CGFloat, keys: [Pad]) {
            let sideInset = (fromRight ? area.screen.maxX - area.desktop.maxX
                                       : area.desktop.minX - area.screen.minX) / scale
            let step = 2 * asin(spacing / (2 * radius))
            let halfSpan = CGFloat(keys.count - 1) * step / 2
            let margin = diameter / 2 + extraRadius / scale + 16
            let minAngle = asin(min(1, max(0, centerY + margin - height) / radius))
            let maxAngle = acos(min(1, (sideInset + margin) / radius))
            // 偶数个键时让中间偏下的键对齐基准角，向上加键时原有按键保持原位。
            let target = centerDegrees * .pi / 180 + (keys.count.isMultiple(of: 2) ? step / 2 : 0)
            let middle = min(maxAngle - halfSpan, max(minAngle + halfSpan, target))
            for (index, pad) in keys.enumerated() {
                let offset = CGFloat(index) * step - halfSpan
                let angle = fromRight ? middle + offset : middle - offset
                let x = radius * cos(angle) - sideInset
                place(pad, x: fromRight ? width - x : x, y: centerY - radius * sin(angle))
            }
        }

        arc(fromRight: false, radius: 5 * spacing, centerDegrees: 40, keys: [
            key(6), key(7), key(8), key(9), key(56, 14), key(56, 15), key(56, 3)
        ])
        arc(fromRight: false, radius: outerRadius, centerDegrees: 56, keys: [
            key(56, 18), key(56, 19), key(56, 20)
        ])
        arc(fromRight: true, radius: 4 * spacing, centerDegrees: 40, keys: [
            key(18), key(19), key(20), key(21), key(23)
        ])
        arc(fromRight: true, radius: 5 * spacing, centerDegrees: 40, keys: [
            key(12), key(14), key(15), key(17), key(3), key(50)
        ])
        arc(fromRight: true, radius: outerRadius, centerDegrees: 56, keys: [
            key(11),
            Pad(keys: [], mouse: .up, size: diameter), Pad(keys: [], mouse: .down, size: diameter),
            Pad(keys: [], mouse: .side5, size: diameter), Pad(keys: [], mouse: .side4, size: diameter)
        ])
        return pads
    }

    // 平板布局按 7 寸 16:10 横屏等比投屏估算，设计画布每毫米约 17 pt。
    private static func tabletPads(in area: PadArea) -> [Pad] {
        let scale = min(1, area.width / 2560, area.height / 1314)
        let width = area.width / scale
        let height = area.height / scale
        var pads: [Pad] = []

        func place(_ value: Pad, x: CGFloat, y: CGFloat) {
            var pad = value
            pad.size *= scale
            pad.move(to: CGPoint(x: (x * scale).rounded(), y: (y * scale).rounded()), in: area)
            pads.append(pad)
        }

        let diameter = 144.0
        func key(_ keys: UInt16...) -> Pad { Pad(keys: keys, size: diameter) }

        // 顶部两组按键和右下角 Space 独立于扇形。
        let gap: CGFloat = 180
        // 平板左上角为远程操作时的悬浮开关留出空间。
        let startX: CGFloat = 200
        place(key(50), x: startX, y: 110)
        place(key(56, 8), x: startX + gap, y: 110)
        place(key(53), x: startX + 2 * gap, y: 110)
        let homeX = width - 507
        let homeY: CGFloat = 122
        place(key(115), x: homeX, y: homeY)
        place(key(119), x: homeX + gap, y: homeY)
        place(key(56, 11), x: homeX - gap, y: homeY + gap)
        place(key(46), x: homeX, y: homeY + gap)
        place(Pad(keys: [49], size: 187),
              x: width - 235, y: height - 139)

        // 平板左侧以桌面左下角为圆心，右侧圆心在右下角向外 51 pt。
        let spacing: CGFloat = 170
        let leftRadius: CGFloat = 748
        let rightRadius: CGFloat = 578
        func arc(fromRight: Bool, radius: CGFloat, degrees: ClosedRange<CGFloat>, keys: [Pad]) {
            let step = (degrees.upperBound - degrees.lowerBound) / CGFloat(max(1, keys.count - 1))
            for (index, pad) in keys.enumerated() {
                let offset = CGFloat(index) * step
                let angle = (fromRight ? degrees.lowerBound + offset : degrees.upperBound - offset) * .pi / 180
                let x = radius * cos(angle)
                let y = radius * sin(angle)
                place(pad, x: fromRight ? width + 51 - x : x, y: height - y)
            }
        }

        arc(fromRight: false, radius: leftRadius, degrees: 8...82, keys: [
            key(6), key(7), key(8), key(9), key(56, 14), key(56, 15), key(56, 3)
        ])
        arc(fromRight: false, radius: leftRadius + spacing, degrees: 18...72, keys: [
            key(56, 18), key(56, 19), key(56, 20), key(55, 18), key(55, 19), key(55, 20)
        ])
        arc(fromRight: true, radius: rightRadius, degrees: 10...74, keys: [
            key(18), key(19), key(20), key(21), key(23)
        ])
        arc(fromRight: true, radius: rightRadius + spacing, degrees: 18...70, keys: [
            key(12), key(14), key(15), key(17), key(3)
        ])
        arc(fromRight: true, radius: rightRadius + 2 * spacing, degrees: 39...80, keys: [
            key(11),
            Pad(keys: [], mouse: .up, size: diameter), Pad(keys: [], mouse: .down, size: diameter),
            Pad(keys: [], mouse: .side5, size: diameter), Pad(keys: [], mouse: .side4, size: diameter)
        ])
        return pads
    }

    // 预置方案只保存左右键的相对位置，兼容旧版按下标保存的方案。
    private struct SavedLayout: Codable {
        let profiles: [Profile]
        let selectedProfileID: UUID?
        let presetClickPositions: [MouseAction: CGPoint]?
        var current: Int?
    }

    var profiles = [Profile(name: "当前方案", pads: [])]
    var current = 0

    var allProfiles: [Profile] { profiles + presets }
    var isPreset: Bool { current >= profiles.count }
    var isCustom: Bool { current > 0 && !isPreset }

    var activeProfile: Profile {
        get { isPreset ? presets[current - profiles.count] : profiles[current] }
        set {
            guard !isPreset else { return }
            profiles[current] = newValue
        }
    }

    mutating func savePosition(of pad: Pad) {
        guard let index = activeProfile.pads.firstIndex(where: { $0.id == pad.id }) else { return }
        if isPreset {
            let preset = current - profiles.count
            guard let mouse = presets[preset].pads[index].mouse, mouse.isClick else { return }
            presets[preset].pads[index].x = pad.x
            presets[preset].pads[index].y = pad.y
            presetClickPositions[mouse] = CGPoint(x: pad.x, y: pad.y)
        } else {
            profiles[current].pads[index] = pad
        }
        save()
    }

    static func load() -> Layout {
        guard let data = UserDefaults.standard.data(forKey: "layout"),
              let saved = try? JSONDecoder().decode(SavedLayout.self, from: data),
              !saved.profiles.isEmpty else { return Layout() }
        var layout = Layout()
        layout.profiles = saved.profiles
        layout.presetClickPositions = saved.presetClickPositions ?? [:]
        layout.profiles[0].name = "当前方案"
        if let id = saved.selectedProfileID {
            layout.current = layout.allProfiles.firstIndex { $0.id == id } ?? 0
        } else if let index = saved.current, layout.profiles.indices.contains(index) {
            layout.current = index
        }
        return layout
    }

    func save() {
        let saved = SavedLayout(profiles: profiles, selectedProfileID: activeProfile.id,
                                presetClickPositions: presetClickPositions)
        if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: "layout") }
    }
}
