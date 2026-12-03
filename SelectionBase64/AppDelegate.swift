import AppKit
import ApplicationServices
import Carbon.HIToolbox

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let assignmentLevelKey = "AssignmentLevel"
    private let panel = SelectionPanel()
    private let skills = DoubaoSkillStore.current
    private let selectionQueue = DispatchQueue(label: "local.selection-base64.selection", qos: .userInitiated)
    private let workItem = NSMenuItem(title: "逗包上班", action: nil, keyEquivalent: "")
    private let levelItem = NSMenuItem(title: "指派等级", action: nil, keyEquivalent: "")
    private var assignmentLevel = UserDefaults.standard.string(forKey: AppDelegate.assignmentLevelKey)
        .flatMap(AssignmentLevel.init(rawValue:)) ?? .medium
    private var statusItem: NSStatusItem?
    private var cleanupPending = false
    private var setupWindow: SetupWindow?
    private var permissionTimer: Timer?
    private var eventMonitor: Any?
    private var activationObserver: NSObjectProtocol?
    private var mouseDownPoint: NSPoint?
    private var pendingSelection: DispatchWorkItem?
    private var selectionVersion = 0

    static func main() {
        let application = NSApplication.shared
        let environment = ProcessInfo.processInfo.environment
        if environment["SELECTION_BASE64_UNIT_TESTING"] == "1" || environment["XCTestConfigurationFilePath"] != nil {
            application.run()
            return
        }
        let delegate = AppDelegate()
        application.setActivationPolicy(.accessory)
        application.delegate = delegate
        withExtendedLifetime(delegate) {
            application.run()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let icon = NSImage(named: "MenuBarIcon")?.copy() as? NSImage {
            icon.size = NSSize(width: 18, height: 18)
            icon.isTemplate = false
            status.button?.image = icon
        } else {
            status.button?.title = "逗包"
        }
        status.button?.toolTip = "逗包派活"
        status.button?.setAccessibilityLabel("逗包派活")
        statusItem = status

        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        workItem.target = self
        workItem.action = #selector(toggleWork)
        menu.addItem(workItem)

        let levels = NSMenu(title: levelItem.title)
        levels.autoenablesItems = false
        for level in AssignmentLevel.allCases {
            let item = NSMenuItem(title: level.title, action: #selector(changeAssignmentLevel), keyEquivalent: "")
            item.representedObject = level.rawValue
            item.target = self
            levels.addItem(item)
        }
        levelItem.submenu = levels
        menu.addItem(levelItem)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "退出逗包派活", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)
        status.menu = menu
        clockOut()

        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.2)
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.dismissSelection()
            }
        }
        refreshPermission()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshPermission()
            }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        setupWindow?.cancelPendingCheckOrLogin()
        return clockOut() ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        setupWindow?.cancelPendingCheckOrLogin()
        permissionTimer?.invalidate()
        stopMonitoring()
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        dismissSelection()
        refreshPermission()
        updateMenu()
    }

    private func requestAccessibilityPermission() {
        let option = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        AXIsProcessTrustedWithOptions([option: true] as CFDictionary)
    }

    private func refreshPermission() {
        let trusted = AXIsProcessTrusted()
        setupWindow?.updateAccessibility(trusted)
        if !trusted, eventMonitor != nil {
            clockOut()
        }
    }

    @objc private func toggleWork() {
        if eventMonitor != nil || cleanupPending {
            clockOut()
        } else {
            checkForWork()
        }
    }

    @objc private func changeAssignmentLevel(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String, let level = AssignmentLevel(rawValue: value),
              level != assignmentLevel, setupWindow?.isBusy != true, !cleanupPending else { return }

        let wasWorking = eventMonitor != nil
        if wasWorking, !clockOut() { return }
        setupWindow?.close()
        setupWindow = nil
        assignmentLevel = level
        UserDefaults.standard.set(level.rawValue, forKey: Self.assignmentLevelKey)
        updateMenu()
        if wasWorking { checkForWork() }
    }

    private func checkForWork() {
        if setupWindow == nil {
            setupWindow = SetupWindow(
                skills: skills,
                level: assignmentLevel,
                openAccessibility: { [weak self] in self?.openAccessibilitySettings() },
                checkForWork: { [weak self] in self?.checkForWork() }
            )
        }
        guard let setupWindow, !setupWindow.isBusy else { return }
        setupWindow.updateAccessibility(AXIsProcessTrusted())
        setupWindow.check { [weak self] completed in
            if completed { self?.finishWorkCheck() }
            self?.updateMenu()
        }
        updateMenu()
    }

    private func finishWorkCheck() {
        guard let setupWindow else { return }
        setupWindow.updateAccessibility(AXIsProcessTrusted())
        if setupWindow.isReady {
            let events: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .otherMouseDown, .scrollWheel, .keyDown]
            eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] event in
                MainActor.assumeIsolated {
                    self?.handleEvent(event)
                }
            }
            if eventMonitor != nil {
                setupWindow.close()
            } else {
                clockOut()
                setupWindow.present(monitoringFailed: true)
            }
        } else {
            // Permission can change between the configuration check and starting the monitor.
            if setupWindow.didConfigure { clockOut() }
            setupWindow.present()
        }
    }

    @discardableResult
    private func clockOut() -> Bool {
        stopMonitoring()
        do {
            try skills.clockOut()
            cleanupPending = false
        } catch {
            cleanupPending = true
            let alert = NSAlert()
            alert.messageText = "划词已暂停，配置清理未完成"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "确定")
            NSApp.activate()
            alert.runModal()
        }
        updateMenu()
        return !cleanupPending
    }

    private func updateMenu() {
        let checking = setupWindow?.isChecking == true
        let busy = setupWindow?.isBusy == true
        let workAction = eventMonitor != nil || cleanupPending ? "逗包下班" : "逗包上班"
        workItem.title = checking ? "正在检查配置…" : workAction
        workItem.isEnabled = eventMonitor != nil || !busy
        levelItem.isEnabled = !busy && !cleanupPending
        for item in levelItem.submenu?.items ?? [] {
            item.state = (item.representedObject as? String) == assignmentLevel.rawValue ? .on : .off
        }
    }

    private func stopMonitoring() {
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
        }
        eventMonitor = nil
        mouseDownPoint = nil
        dismissSelection()
    }

    @objc private func openAccessibilitySettings() {
        requestAccessibilityPermission()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func handleEvent(_ event: NSEvent) {
        switch event.type {
        case .keyDown:
            mouseDownPoint = nil
            guard !event.isARepeat else { return }
            dismissSelection()
            let shortcutModifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
            guard shortcutModifiers == .command,
                  event.charactersIgnoringModifiers?.lowercased() == "a" else { return }
            checkSelection(from: nil, at: NSEvent.mouseLocation)
        case .leftMouseDown:
            dismissSelection()
            mouseDownPoint = event.locationInWindow
        case .leftMouseUp:
            guard let start = mouseDownPoint else { return }
            mouseDownPoint = nil
            let pointer = event.locationInWindow
            let distance = hypot(pointer.x - start.x, pointer.y - start.y)
            guard distance >= 3 || event.clickCount > 1 else { return }
            checkSelection(from: start, at: pointer)
        case .rightMouseDown, .otherMouseDown, .scrollWheel:
            mouseDownPoint = nil
            dismissSelection()
        default:
            break
        }
    }

    private func checkSelection(from dragStart: NSPoint?, at pointer: NSPoint) {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, pid != getpid() else { return }
        let version = selectionVersion
        let work = DispatchWorkItem { [weak self] in
            guard let selection = SelectionAccess.selection(in: pid),
                  let conversion = Conversion(selection: selection.text) else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.selectionVersion == version,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
                self.panel.show(conversion: conversion, bounds: selection.screenBounds, dragStart: dragStart, pointer: pointer) { [weak self] in
                    self?.apply(conversion, to: selection, in: pid)
                }
            }
        }
        pendingSelection = work
        // Give the foreground app time to publish the completed selection.
        selectionQueue.asyncAfter(deadline: .now() + .milliseconds(90), execute: work)
    }

    private func apply(_ conversion: Conversion, to selection: TextSelection, in pid: pid_t) {
        dismissSelection()
        guard AXIsProcessTrusted(), NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              let current = SelectionAccess.selection(in: pid, includeBounds: false), current.matches(selection),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }

        let result = conversion.result
        guard let original = current.editableValue else {
            copyToClipboard(result)
            return
        }
        current.replace(with: result)
        let version = selectionVersion
        // Some WebKit editors acknowledge AXSelectedText without changing the field.
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(120)) { [weak self] in
            guard let self, self.selectionVersion == version,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                  let selection = SelectionAccess.selection(in: pid, includeBounds: false),
                  selection.matches(current), selection.editorValue == original,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
            self.insertText(result, in: pid)
        }
    }

    private func insertText(_ text: String, in pid: pid_t) {
        // Codex handles a pasted URL separately from ordinary text typed into its editor.
        if NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.openai.codex",
           Conversion.isHTTPURL(text),
           postKey(kVK_ANSI_A, flags: [], characters: text, in: pid) {
            return
        }
        if copyToClipboard(text) {
            postKey(kVK_ANSI_V, flags: .maskCommand, in: pid)
        }
    }

    @discardableResult
    private func postKey(_ key: Int, flags: CGEventFlags, characters: String? = nil, in pid: pid_t) -> Bool {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid, CGPreflightPostEventAccess(),
              let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: false) else { return false }
        down.flags = flags
        up.flags = flags
        if let characters {
            let units = Array(characters.utf16)
            units.withUnsafeBufferPointer {
                down.keyboardSetUnicodeString(stringLength: $0.count, unicodeString: $0.baseAddress)
            }
        }
        down.postToPid(pid)
        up.postToPid(pid)
        return true
    }

    @discardableResult
    private func copyToClipboard(_ text: String) -> Bool {
        let clipboard = NSPasteboard.general
        clipboard.clearContents()
        return clipboard.setString(text, forType: .string)
    }

    private func dismissSelection() {
        selectionVersion += 1
        pendingSelection?.cancel()
        pendingSelection = nil
        panel.hide()
    }
}
