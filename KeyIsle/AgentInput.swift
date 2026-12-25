import AppKit

private let agentPortName = "io.github.jzlhll.TapDeckMac.agent" as CFString

private enum MovementDirection: String, Codable, CaseIterable {
    case w, wa, a, sa, s, sd, d, wd

    static let movementKeys = Set(allCases.flatMap(\.keys))

    var keys: [UInt16] {
        switch self {
        case .w: return [13]
        case .wa: return [13, 0]
        case .a: return [0]
        case .sa: return [1, 0]
        case .s: return [1]
        case .sd: return [1, 2]
        case .d: return [2]
        case .wd: return [13, 2]
        }
    }
}

// 只限制脚本组合键，不改变单键、移动方向或悬浮布局。
private enum ChordPreset: String, Codable {
    case wasd, qwse

    static let preferenceKey = "agentChordExclusions"

    var singleOnlyKeys: Set<UInt16> {
        let arrows: Set<UInt16> = [123, 124, 125, 126]
        switch self {
        case .wasd: return arrows.union(MovementDirection.movementKeys)
        case .qwse: return arrows.union([12, 13, 1, 14])
        }
    }
}

private enum AgentCommand: Codable {
    case move(direction: MovementDirection, durationMS: Int64)
    case keys([String])
    case mouse(MouseAction)
    case set(ChordPreset)
    case stop
    case status

    static let usage = """
    keyisle move <w|wa|a|sa|s|sd|d|wd> <毫秒数> [--target <Bundle ID>]
    keyisle key <单键> [--target <Bundle ID>]
    keyisle keys <键1> <键2> [键3] [--target <Bundle ID>]
    组合键用空格分隔，如 keys shift f、keys ctrl shift 1。
    space 为空格，minus 为减号键，plus 和 equal 为同一个物理键。
    标点按物理键位发送，如 semicolon、comma、period、slash。冒号用 keys shift semicolon。
    keyisle set <1|2>
    方案 1 默认禁止 WASD 参与组合，方案 2 禁止 QWSE 参与组合。两套都禁止方向键参与组合。
    keyisle scroll <up|down> [--target <Bundle ID>]
    keyisle mouse <m4|m5> [--target <Bundle ID>]
    keyisle stop
    keyisle status
    """

    // 计时器底层按纳秒等待，转换时需避免溢出。
    static let durationRange = Int64(1)...(Int64.max / 1_000_000)

    private static let codes: [String: UInt16] = {
        var names = Dictionary(uniqueKeysWithValues: keyNames.map { ($0.value.lowercased(), $0.key) })
        let aliases = ["shift": "⇧", "ctrl": "⌃", "control": "⌃", "alt": "⌥", "option": "⌥",
                       "cmd": "⌘", "command": "⌘", "up": "↑", "down": "↓", "left": "←", "right": "→",
                       "escape": "esc", "return": "enter",
                       "minus": "-", "plus": "=", "equal": "=", "+": "=",
                       "semicolon": ";", "colon": ";", ":": ";", "；": ";", "：": ";",
                       "comma": ",", "，": ",", "period": ".", "dot": ".", "。": ".",
                       "slash": "/", "／": "/", "backslash": "\\", "quote": "'",
                       "leftbracket": "[", "rightbracket": "]", "backtick": "`"]
        for (alias, name) in aliases { names[alias] = names[name] }
        return names
    }()

    static func keyCodes(_ names: [String]) -> [UInt16]? {
        let keys = names.compactMap { codes[$0.lowercased()] }
        guard Set(keys).count == names.count else { return nil }
        return keys
    }

    private static func keyTokens(_ arguments: ArraySlice<String>) -> [String] {
        arguments.flatMap { argument -> [String] in
            // 保留用引号传入的完整小键盘键名，如 "Num +"。
            if codes[argument.lowercased()] != nil { return [argument] }
            return argument.split(whereSeparator: \.isWhitespace).map(String.init)
        }
    }

    init?(_ arguments: [String]) {
        switch arguments {
        case ["stop"]: self = .stop
        case ["status"]: self = .status
        case ["scroll", "up"]: self = .mouse(.up)
        case ["scroll", "down"]: self = .mouse(.down)
        case ["mouse", "m4"], ["mouse", "side4"]: self = .mouse(.side4)
        case ["mouse", "m5"], ["mouse", "side5"]: self = .mouse(.side5)
        case ["set", "1"]: self = .set(.wasd)
        case ["set", "2"]: self = .set(.qwse)
        default:
            if arguments.first == "key" || arguments.first == "keys" {
                let names = Self.keyTokens(arguments.dropFirst())
                guard arguments[0] == "key" ? names.count == 1 : (2...3).contains(names.count),
                      Self.keyCodes(names) != nil else { return nil }
                self = .keys(names)
                return
            }
            guard arguments.count == 3, arguments[0] == "move",
                  let direction = MovementDirection(rawValue: arguments[1].lowercased()),
                  let durationMS = Int64(arguments[2]), Self.durationRange.contains(durationMS) else { return nil }
            self = .move(direction: direction, durationMS: durationMS)
        }
    }
}

private struct AgentRequest: Codable {
    let command: AgentCommand
    let target: String?
    let sentAt: TimeInterval

    init?(_ arguments: [String]) {
        var args = arguments
        if args.count >= 4, args[args.count - 2] == "--target" {
            guard let id = args.last, !id.isEmpty else { return nil }
            target = id
            args.removeLast(2)
        } else {
            target = nil
        }
        guard let command = AgentCommand(args) else { return nil }
        if case .set = command, target != nil { return nil }
        self.command = command
        sentAt = ProcessInfo.processInfo.systemUptime
    }
}

// 命令行进程只等常驻应用确认接收，计时和键盘事件都由常驻应用负责。
func runAgentCommand(_ arguments: [String]) -> Never {
    func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(1)
    }

    if arguments == ["--help"] {
        print(AgentCommand.usage)
        exit(0)
    }
    guard let request = AgentRequest(arguments) else { fail(AgentCommand.usage) }
    guard let port = CFMessagePortCreateRemote(nil, agentPortName) else {
        fail("无法连接键屿，请先启动应用。")
    }
    guard let data = try? JSONEncoder().encode(request) else { fail("无法编码指令。") }
    var reply: Unmanaged<CFData>?
    let result = CFMessagePortSendRequest(port, 0, data as CFData, 1, 1, CFRunLoopMode.defaultMode.rawValue, &reply)
    guard result == kCFMessagePortSuccess, let reply,
          let message = String(data: reply.takeRetainedValue() as Data, encoding: .utf8) else {
        fail("未收到键屿确认，指令执行结果未知。")
    }
    if message.hasPrefix("error ") { fail(String(message.dropFirst(6))) }
    print(message)
    exit(0)
}

// 在主线程接收脚本指令，单次输入和持续移动各自持有按键。
final class AgentInput {
    private var preset = UserDefaults.standard.string(forKey: ChordPreset.preferenceKey)
        .flatMap(ChordPreset.init(rawValue:)) ?? .wasd
    private let movementSlot: Int32 = -2
    private let tap = InputTap(slot: -3)
    private var port: CFMessagePort?
    private var releaseTask: Task<Void, Never>?
    private var direction: MovementDirection?
    private let isEditing: () -> Bool

    init(isEditing: @escaping () -> Bool) {
        self.isEditing = isEditing
    }

    func listen() {
        var context = CFMessagePortContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        guard let port = CFMessagePortCreateLocal(nil, agentPortName, { _, _, data, info in
            guard let data, let info else { return nil }
            let input = Unmanaged<AgentInput>.fromOpaque(info).takeUnretainedValue()
            let message = MainActor.assumeIsolated { input.receive(data as Data) }
            return Unmanaged.passRetained(Data(message.utf8) as CFData)
        }, &context, nil) else {
            NSLog("Failed to open agent command port")
            return
        }
        self.port = port
        CFMessagePortSetDispatchQueue(port, .main)
    }

    deinit {
        if let port { CFMessagePortInvalidate(port) }
    }

    @MainActor private func receive(_ data: Data) -> String {
        guard let request = try? JSONDecoder().decode(AgentRequest.self, from: data) else { return "error 无效指令。" }
        if case .status = request.command { return direction.map { "moving " + $0.rawValue } ?? "idle" }
        if case .stop = request.command {
            stopMovement()
            return "ok"
        }
        guard ProcessInfo.processInfo.systemUptime - request.sentAt < 1 else { return "error 输入指令已过期。" }
        if case let .set(value) = request.command {
            preset = value
            UserDefaults.standard.set(value.rawValue, forKey: ChordPreset.preferenceKey)
            return "ok"
        }
        guard !isEditing() else { return "error 编辑布局期间无法发送输入。" }
        guard AXIsProcessTrusted() else { return "error 键屿缺少辅助功能权限。" }
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              request.target == nil || front.bundleIdentifier == request.target else {
            return "error 前台应用不符合要求。"
        }
        switch request.command {
        case let .move(direction, durationMS):
            guard AgentCommand.durationRange.contains(durationMS) else { return "error 无效的毫秒数。" }
            // 先松开上次单击的修饰键，再用同一个槽更新方向，保留共用键。
            InputTap.active?.end()
            move(direction, durationMS: durationMS)
        case let .keys(names):
            guard (1...3).contains(names.count), let keys = AgentCommand.keyCodes(names) else { return "error 无效键位。" }
            if keys.count > 1, let blocked = keys.first(where: preset.singleOnlyKeys.contains) {
                return "error 当前禁止 \(keyTitle([blocked])) 参与组合键。"
            }
            if keys.count > 1, let direction, !Set(direction.keys).isDisjoint(with: keys) {
                return "error 移动已按住组合中的键，请先停止移动。"
            }
            if keys.count == 1, direction != nil, MovementDirection.movementKeys.contains(keys[0]) {
                // 同方向也要先松开，确保短按产生独立的按下和松开事件。
                stopMovement()
            }
            guard tap.send(keys: keys, mouse: nil) else { return "error 无法发送按键。" }
        case let .mouse(action):
            guard !action.isClick, tap.send(keys: [], mouse: action) else { return "error 无法发送鼠标事件。" }
        case .stop, .status, .set: break
        }
        return "ok"
    }

    private func move(_ direction: MovementDirection, durationMS: Int64) {
        releaseTask?.cancel()
        direction.keys.withUnsafeBufferPointer { pressButton(movementSlot, $0.baseAddress, Int32($0.count)) }
        self.direction = direction
        let deadline = ContinuousClock.now + .milliseconds(durationMS)
        releaseTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(until: deadline, tolerance: .zero, clock: .continuous)
            } catch { return }
            guard !Task.isCancelled else { return }
            self?.stopMovement()
        }
    }

    private func stopMovement() {
        releaseTask?.cancel()
        releaseTask = nil
        direction = nil
        releaseSlot(movementSlot)
    }

    func cancel() {
        tap.end()
        stopMovement()
    }
}
