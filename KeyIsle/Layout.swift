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
    case up = 1, down = -1, side4 = 3, side5 = 4

    var isScroll: Bool { self == .up || self == .down }

    var title: String {
        switch self {
        case .up: return "滚上"
        case .down: return "滚下"
        case .side4: return "侧下"
        case .side5: return "侧上"
        }
    }
}

struct Pad: Codable, Identifiable {
    var id = UUID()
    var keys: [UInt16]
    var mouse: MouseAction?
    var repeats = false
    var repeatIntervalMS = 300
    static let repeatRange = 100...2000
    var label = ""
    var size = 80.0
    var opacity = 0.35
    var x = 0.5
    var y = 0.5

    var mapping: String {
        mouse?.title ?? keyTitle(keys)
    }

    // 原点沿用旧布局的左下角，编辑画布以左上角为原点。
    func center(in area: CGSize) -> CGPoint {
        CGPoint(x: size / 2 + x * (area.width - size), y: size / 2 + (1 - y) * (area.height - size))
    }

    mutating func move(to point: CGPoint, in area: CGSize) {
        x = min(1, max(0, (point.x - size / 2) / max(1, area.width - size)))
        y = 1 - min(1, max(0, (point.y - size / 2) / max(1, area.height - size)))
    }

    mutating func resize(_ diameter: Double, in area: CGSize) {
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

struct Layout: Codable {
    var profiles = [Profile(name: "默认方案", pads: [])]
    var current = 0

    static func load() -> Layout {
        guard let data = UserDefaults.standard.data(forKey: "layout"),
              let layout = try? JSONDecoder().decode(Layout.self, from: data),
              layout.profiles.indices.contains(layout.current) else { return Layout() }
        return layout
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: "layout") }
    }
}
