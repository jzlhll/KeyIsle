import SwiftUI

private func postKey(_ key: UInt16, _ down: Bool, _ modifiers: UInt32) {
    guard let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down) else { return }
    let active = modifierCodes.indices.filter { modifiers & (1 << $0) != 0 }.map { modifierCodes[$0] }
    event.flags = eventFlags(active)
    event.post(tap: .cghidEventTap)
}

private extension NSScreen {
    var padArea: PadArea {
        let desktop = visibleFrame
        let canvas = CGRect(x: desktop.minX, y: frame.minY, width: desktop.width,
                            height: desktop.maxY - frame.minY)
        return PadArea(screen: frame, desktop: desktop, canvas: canvas)
    }
}

private final class EditorPanel: NSPanel {
    weak var draft: Draft?
    override var canBecomeKey: Bool { true }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

// 编辑时暂停所有输入，使用时只显示不激活应用的独立按键窗口。
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var layout = Layout.load()
    private lazy var agentInput = AgentInput { [weak self] in self?.editor != nil }
    private var item: NSStatusItem!
    private var editor: EditorPanel?
    private var panels: [KeyPanel] = []
    private var visibilityButton: KeyPanel?
    private var mouseInput: MouseInput?
    private var wasVisible = false
    private var monitor: Any?
    private var previousApp: NSRunningApplication?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setKeySink(postKey)
        agentInput.listen()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(named: "MenuBarIcon")
        item.button?.image?.isTemplate = true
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
        updateScreenLayout()
        display()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector) -> NSMenuItem {
            let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            entry.target = self
            return entry
        }
        if let editor {
            if !editor.isVisible || !NSApp.isActive {
                _ = add("返回编辑", #selector(openEditor))
            }
            _ = add("取消编辑", #selector(cancelEditor))
        } else {
            _ = add(panels.isEmpty ? "显示按键" : "隐藏按键", #selector(toggleVisible))
            _ = add("编辑按键布局", #selector(openEditor))
            menu.addItem(.separator())
            for (i, profile) in layout.allProfiles.enumerated() {
                let entry = add(profile.name, #selector(selectProfile(_:)))
                entry.tag = i
                entry.state = layout.current == i ? .on : .off
            }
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
        activateProfile(at: sender.tag)
    }

    private func activateProfile(at index: Int) {
        guard layout.allProfiles.indices.contains(index) else { return }
        layout.current = index
        layout.save()
        display()
    }

    private func showPadMenu(_ panel: KeyPanel, at point: CGPoint) {
        let menu = NSMenu()
        let pad = panel.pad
        let title = pad.label.isEmpty ? pad.mapping : pad.label + " · " + pad.mapping
        menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        let item = menu.addItem(withTitle: "编辑按键…", action: #selector(editPad(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = pad.id
        // 菜单可能盖住鼠标操作按钮，菜单打开期间不截获它的点击。
        let input = mouseInput
        input?.menuOpen = true
        defer { input?.menuOpen = false }
        menu.popUp(positioning: nil, at: point, in: nil)
    }

    @objc private func editPad(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              layout.activeProfile.pads.contains(where: { $0.id == id }) else { return }
        presentEditor(selecting: id)
    }

    @objc private func openEditor() { presentEditor(selecting: nil) }

    private func presentEditor(selecting padID: UUID?) {
        // 等菜单退出事件跟踪后再激活，避免菜单关闭时把焦点交还原应用。
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            guard let self else { return }
            if self.editor == nil { self.createEditor(selecting: padID) }
            guard let editor = self.editor else { return }
            editor.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            self.updateVisibilityIcon()
        }
    }

    private func createEditor(selecting padID: UUID?) {
        guard let area = NSScreen.screens.first?.padArea else { return }
        previousApp = NSWorkspace.shared.frontmostApplication
        wasVisible = !panels.isEmpty
        hidePanels()
        let draft = Draft(layout, area: area)
        draft.selection = padID
        let panel = EditorPanel(contentRect: area.canvas, styleMask: [.borderless], backing: .buffered, defer: false)
        panel.draft = draft
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hidesOnDeactivate = true
        panel.hasShadow = false
        panel.level = KeyPanel.pointerLevel
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: Editor(draft: draft) { [weak self] save in
            self?.closeEditor(save ? draft.layout : nil)
        })
        panel.setFrame(area.canvas, display: true)
        editor = panel
        let events: NSEvent.EventTypeMask = [.keyDown, .keyUp, .flagsChanged, .scrollWheel,
                                             .otherMouseDown, .otherMouseUp]
        monitor = NSEvent.addLocalMonitorForEvents(matching: events) {
            [weak panel] event in
            guard let panel, panel.isKeyWindow, event.window == nil || event.window === panel else { return event }
            return draft.handle(event) ? nil : event
        }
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
        if let previousApp, previousApp.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApp.activate(options: [])
        } else {
            NSApp.deactivate()
        }
        previousApp = nil
        if saved != nil || wasVisible { display() } else { updateVisibilityIcon() }
    }

    // 开关位置独立于布局，切换方案和取消编辑都不影响它。
    private func updateScreenLayout() {
        guard let area = NSScreen.screens.first?.padArea else { return }
        layout.arrangePresets(in: area)
        visibilityButton?.orderOut(nil)
        let positionKey = "visibilityButtonPosition"
        var pad = Pad(keys: [], size: 68)
        if let position = UserDefaults.standard.dictionary(forKey: positionKey) as? [String: Double],
           let x = position["x"], let y = position["y"] {
            pad.x = x
            pad.y = y
        } else {
            let inset: CGFloat = 48
            pad.move(to: CGPoint(x: area.width - inset, y: inset), in: area)
        }
        let button = KeyPanel(pad: pad, slot: -1, area: area) { [weak self] isDoubleClick in
            guard let self else { return }
            if isDoubleClick && self.editor == nil {
                self.activateProfile(at: (self.layout.current + 1) % self.layout.allProfiles.count)
            } else {
                self.toggleVisible()
            }
        }
        button.onMove = { pad in
            UserDefaults.standard.set(["x": pad.x, "y": pad.y], forKey: positionKey)
        }
        visibilityButton = button
        updateVisibilityIcon()
        button.orderFrontRegardless()
    }

    private func updateVisibilityIcon() {
        let visible = editor.map { $0.isVisible && NSApp.isActive } ?? !panels.isEmpty
        visibilityButton?.updateVisibilityIcon(keysVisible: visible)
    }

    func applicationDidBecomeActive(_ notification: Notification) { updateVisibilityIcon() }
    func applicationDidResignActive(_ notification: Notification) { updateVisibilityIcon() }

    @objc private func toggleVisible() {
        if let editor {
            if editor.isVisible && NSApp.isActive {
                editor.orderOut(nil)
                previousApp?.activate(options: [])
                updateVisibilityIcon()
            } else {
                openEditor()
            }
        } else if panels.isEmpty {
            display()
        } else {
            hidePanels()
        }
    }

    @objc private func screenChanged(_ notification: Notification) {
        updateScreenLayout()
        if let editor, let area = NSScreen.screens.first?.padArea {
            editor.draft?.area = area
            editor.draft?.layout.arrangePresets(in: area)
            editor.setFrame(area.canvas, display: true)
        } else if !panels.isEmpty {
            display()
        }
    }

    @objc private func contextChanged(_ notification: Notification) { cancelInput() }
    @objc private func cancelInput() {
        agentInput.cancel()
        visibilityButton?.cancelPress()
        mouseInput?.cancel()
        panels.forEach { $0.cancelPress() }
        releaseAllKeys()
    }
    @objc private func quit() { NSApp.terminate(nil) }
    func applicationWillTerminate(_ notification: Notification) {
        cancelInput()
    }

    private func hidePanels() {
        cancelInput()
        mouseInput = nil
        panels.forEach { $0.orderOut(nil) }
        panels.removeAll()
        updateVisibilityIcon()
    }

    @objc private func requestAccess() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    private func display() {
        hidePanels()
        guard !layout.activeProfile.pads.isEmpty else { return }
        guard AXIsProcessTrusted() else {
            requestAccess()
            return
        }
        guard let area = NSScreen.screens.first?.padArea else { return }
        panels = layout.activeProfile.pads.enumerated().map { index, pad in
            let panel = KeyPanel(pad: pad, slot: index, area: area, isPreset: layout.isPreset)
            if !layout.isPreset {
                panel.onMenu = { [weak self] panel, point in self?.showPadMenu(panel, at: point) }
            }
            if !layout.isPreset || pad.mouse?.isClick == true {
                panel.onMove = { [weak self] pad in self?.layout.savePosition(of: pad) }
            }
            return panel
        }
        let mousePanels = panels.filter { $0.pad.mouse != nil }
        if !mousePanels.isEmpty {
            mouseInput = MouseInput(panels: mousePanels, visibilityButton: visibilityButton)
            if mouseInput == nil {
                panels.removeAll { $0.pad.mouse != nil }
                let alert = NSAlert()
                alert.messageText = "无法接收鼠标操作按钮的点击"
                alert.informativeText = "请检查键屿的辅助功能权限，重新显示按键。"
                alert.runModal()
            }
        }
        panels.forEach { $0.orderFrontRegardless() }
        updateVisibilityIcon()
    }
}

if CommandLine.arguments.dropFirst().first == "--agent" {
    runAgentCommand(Array(CommandLine.arguments.dropFirst(2)))
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
