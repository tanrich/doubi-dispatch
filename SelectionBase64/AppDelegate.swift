import AppKit
import ApplicationServices
import Carbon.HIToolbox

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let panel = SelectionPanel()
    private let selectionQueue = DispatchQueue(label: "local.selection-base64.selection", qos: .userInitiated)
    private let permissionItem = NSMenuItem(title: "开启辅助功能…", action: nil, keyEquivalent: "")
    private var statusItem: NSStatusItem?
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
        status.button?.title = "B64"
        status.button?.toolTip = "划词 Base64"
        status.button?.setAccessibilityLabel("划词 Base64")
        statusItem = status

        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        permissionItem.target = self
        permissionItem.action = #selector(openAccessibilitySettings)
        menu.addItem(permissionItem)
        let setup = NSMenuItem(title: "初始化设置…", action: #selector(showSetup), keyEquivalent: "")
        setup.target = self
        menu.addItem(setup)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "退出划词 Base64", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)
        status.menu = menu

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
        if !UserDefaults.standard.bool(forKey: "DidShowDoubaoSetup") {
            showSetup()
        } else if !AXIsProcessTrusted() {
            requestAccessibilityPermission()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        setupWindow?.cancelLogin()
        permissionTimer?.invalidate()
        stopMonitoring()
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        dismissSelection()
        refreshPermission()
    }

    private func requestAccessibilityPermission() {
        let option = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        AXIsProcessTrustedWithOptions([option: true] as CFDictionary)
    }

    private func refreshPermission() {
        let trusted = AXIsProcessTrusted()
        setupWindow?.updateAccessibility(trusted)
        if trusted {
            if eventMonitor == nil {
                let events: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .otherMouseDown, .scrollWheel]
                eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] event in
                    MainActor.assumeIsolated {
                        self?.handleMouse(event)
                    }
                }
            }
            permissionItem.title = eventMonitor == nil ? "等待启用划词" : "划词已启用"
            permissionItem.isEnabled = false
        } else {
            if eventMonitor != nil {
                stopMonitoring()
            }
            permissionItem.title = "开启辅助功能…"
            permissionItem.isEnabled = true
        }
    }

    @objc private func showSetup() {
        if setupWindow == nil {
            setupWindow = SetupWindow { [weak self] in self?.openAccessibilitySettings() }
        }
        setupWindow?.updateAccessibility(AXIsProcessTrusted())
        setupWindow?.present()
        UserDefaults.standard.set(true, forKey: "DidShowDoubaoSetup")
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

    private func handleMouse(_ event: NSEvent) {
        switch event.type {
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

    private func checkSelection(from dragStart: NSPoint, at pointer: NSPoint) {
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
        // Give the foreground app time to publish the completed mouse selection.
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
