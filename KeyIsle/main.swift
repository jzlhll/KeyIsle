import SwiftUI
import Carbon.HIToolbox

private func postKey(_ key: UInt16, _ down: Bool, _ modifiers: UInt32) {
    guard let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down) else { return }
    let active = modifierCodes.indices.filter { modifiers & (1 << $0) != 0 }.map { modifierCodes[$0] }
    event.flags = eventFlags(active)
    event.post(tap: .cghidEventTap)
}

// 仅在使用模式注册快捷键，避免编辑时截获待录入的组合键。
private final class Shortcuts {
    private var registrations: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var key = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID), nil, numericCast(MemoryLayout<EventHotKeyID>.size), nil, &key)
            guard status == noErr, key.signature == 0x54444D43 else { return OSStatus(eventNotHandledErr) }
            let action = key.id
            DispatchQueue.main.async {
                guard let host = NSApp.delegate as? AppDelegate else { return }
                if action == 0 { host.toggleVisible() } else { host.openEditor() }
            }
            return noErr
        }, 1, &spec, nil, &handler)
    }

    func clear() {
        for ref in registrations { UnregisterEventHotKey(ref) }
        registrations.removeAll()
    }

    func register(_ bindings: [[UInt16]]) -> [String] {
        clear()
        var failed: [String] = []
        for (index, keys) in bindings.enumerated() {
            guard let key = keys.last else { continue }
            var flags: UInt32 = 0
            let masks = [shiftKey, controlKey, optionKey, cmdKey]
            for i in modifierCodes.indices where keys.contains(modifierCodes[i]) { flags |= UInt32(masks[i]) }
            let id = EventHotKeyID(signature: 0x54444D43, id: UInt32(index))
            var ref: EventHotKeyRef?
            if handler != nil, RegisterEventHotKey(UInt32(key), flags, id, GetApplicationEventTarget(), 0, &ref) == noErr,
               let ref {
                registrations.append(ref)
            } else {
                failed.append(keyTitle(keys))
            }
        }
        return failed
    }
}

private final class EditorPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

// 编辑时暂停所有输入，使用时只显示不激活应用的独立按键窗口。
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var layout = Layout.load()
    private var item: NSStatusItem!
    private var editor: EditorPanel?
    private var panels: [KeyPanel] = []
    private var wasVisible = false
    private var monitor: Any?
    private var previousApp: NSRunningApplication?
    private lazy var shortcuts = Shortcuts()
    private var failedShortcuts: [String] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        setKeySink(postKey)
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(named: "MenuBarIcon")
        item.button?.setAccessibilityLabel("键屿 KeyIsle")
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.willSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            workspace.addObserver(self, selector: #selector(contextChanged(_:)), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged(_:)),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        if UserDefaults.standard.data(forKey: "layout") == nil {
            openEditor()
        } else {
            failedShortcuts = shortcuts.register(layout.bindings)
            display()
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector) -> NSMenuItem {
            let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            entry.target = self
            return entry
        }
        if editor == nil {
            _ = add(panels.isEmpty ? "显示按键" : "隐藏按键", #selector(toggleVisible))
            _ = add("编辑按键布局", #selector(openEditor))
            for title in failedShortcuts {
                menu.addItem(withTitle: "快捷键不可用  " + title, action: nil, keyEquivalent: "")
            }
            menu.addItem(.separator())
            for (i, profile) in layout.profiles.enumerated() {
                let entry = add(profile.name, #selector(selectProfile(_:)))
                entry.tag = i
                entry.state = layout.current == i ? .on : .off
            }
        } else {
            _ = add("返回编辑", #selector(openEditor))
            _ = add("取消编辑", #selector(cancelEditor))
        }
        menu.addItem(.separator())
        if AXIsProcessTrusted() {
            menu.addItem(withTitle: "已授予辅助功能权限", action: nil, keyEquivalent: "").isEnabled = false
        } else {
            _ = add("授予辅助功能权限…", #selector(requestAccess))
        }
        _ = add("释放全部按键", #selector(cancelInput))
        _ = add("退出 键屿 KeyIsle", #selector(quit))
    }

    @objc private func selectProfile(_ sender: NSMenuItem) {
        layout.current = sender.tag
        layout.save()
        display()
    }

    @objc func openEditor() {
        if let editor {
            NSApp.activate(ignoringOtherApps: true)
            editor.makeKeyAndOrderFront(nil)
            return
        }
        guard let screen = NSScreen.screens.first?.visibleFrame else { return }
        previousApp = NSWorkspace.shared.frontmostApplication
        wasVisible = !panels.isEmpty
        hidePanels()
        shortcuts.clear()
        let draft = Draft(layout, area: screen.size)
        let panel = EditorPanel(contentRect: screen, styleMask: [.borderless], backing: .buffered, defer: false)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hidesOnDeactivate = true
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: Editor(draft: draft) { [weak self] save in
            self?.closeEditor(save ? draft.layout : nil)
        })
        panel.setFrame(screen, display: true)
        editor = panel
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged, .scrollWheel]) {
            [weak panel] event in
            guard let panel, panel.isKeyWindow, event.window == nil || event.window === panel else { return event }
            return draft.handle(event) ? nil : event
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    @objc private func cancelEditor() { closeEditor(nil) }

    private func closeEditor(_ saved: Layout?) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        editor?.orderOut(nil)
        editor = nil
        if let saved {
            layout = saved
            layout.save()
        }
        failedShortcuts = shortcuts.register(layout.bindings)
        if let previousApp, previousApp.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApp.activate(options: [])
        } else {
            NSApp.deactivate()
        }
        previousApp = nil
        if saved != nil || wasVisible { display() }
    }

    @objc func toggleVisible() {
        guard editor == nil else { return }
        if panels.isEmpty { display() } else { hidePanels() }
    }

    @objc private func screenChanged(_ notification: Notification) {
        if let editor, let screen = NSScreen.screens.first?.visibleFrame {
            editor.setFrame(screen, display: true)
        } else if !panels.isEmpty {
            display()
        }
    }

    @objc private func contextChanged(_ notification: Notification) { cancelInput() }
    @objc private func cancelInput() {
        panels.forEach { $0.cancelPress() }
        releaseAllKeys()
    }
    @objc private func quit() { NSApp.terminate(nil) }
    func applicationWillTerminate(_ notification: Notification) {
        cancelInput()
        shortcuts.clear()
    }

    private func hidePanels() {
        cancelInput()
        panels.forEach { $0.orderOut(nil) }
        panels.removeAll()
    }

    @objc private func requestAccess() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    private func display() {
        hidePanels()
        guard !layout.profiles[layout.current].pads.isEmpty else { return }
        guard AXIsProcessTrusted() else {
            requestAccess()
            return
        }
        guard let screen = NSScreen.screens.first?.visibleFrame else { return }
        for (index, pad) in layout.profiles[layout.current].pads.enumerated() {
            let panel = KeyPanel(pad: pad, slot: index, screen: screen)
            panels.append(panel)
            panel.orderFrontRegardless()
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
