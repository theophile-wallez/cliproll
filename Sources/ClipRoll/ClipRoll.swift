import AppKit
import Carbon.HIToolbox
import SwiftUI

@main @MainActor
final class ClipRollApp: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let clipboard = Clipboard(board: .general, defaults: .standard, vault: .local(), recognizesImages: true)
    private let hover = HoverPreview()
    private var nextHotKey: EventHotKeyRef?
    private var pasteTarget: (app: NSRunningApplication, clip: Clip.ID)?
    private var iconReset: Task<Void, Never>?
    private var panelState: PanelState? {
        (popover.contentViewController as? NSHostingController<HistoryPanel>)?.rootView.state
    }
    private let popover = NSPopover()
    private var item: NSStatusItem!
    private var hotKey: EventHotKeyRef?
    private var keyMonitor: Any?
    private var previousApp: NSRunningApplication?
    private var shouldReturnFocus = false
    private var update: AppUpdate?
    // Outside clicks can dismiss a transient popover. Keep just the unsaved limits,
    // never a panel, its search text, or any clip payloads.
    private var pendingLimits: HistoryLimits?

    private var hasUnfinishedWork: Bool {
        if pendingLimits != nil || panelState?.unsavedLimits != nil { return true }
        return panelState?.draftText != nil || panelState?.imageTool == .convert || NSApp.modalWindow != nil
    }

    static func main() {
        if CommandLine.arguments.dropFirst().first == "--activate-update" {
            exit(AppUpdate.activateInstalledBuild())
        }
        if CommandLine.arguments.dropFirst().first == "--launch-at-login" {
            exit(LoginItem.configure(Array(CommandLine.arguments.dropFirst(2))))
        }
        let app = NSApplication.shared
        let delegate = ClipRollApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        update = AppUpdate { [weak self] in
            guard let self, !hasUnfinishedWork, await clipboard.prepareForUpdate() else { return false }
            return !hasUnfinishedWork
        }
        installEditMenu()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(activated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil
        )
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.target = self
        item.button?.action = #selector(toggle)
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        registerShortcut()
        clipboard.onStatusChange = { [weak self] in self?.updateIcon() }
        clipboard.onCopy = { [weak self] in self?.indicateCopy() }
        updateIcon()
        if UserDefaults.standard.bool(forKey: "historyEnabled") {
            clipboard.start()
        } else {
            show()
        }
    }

    func applicationWillTerminate(_ notification: Notification) { clipboard.shutdown() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if popover.isDetached { popover.contentViewController?.view.window?.makeKeyAndOrderFront(nil) }
        else if !popover.isShown { show() }
        return true
    }

    func popoverShouldDetach(_ popover: NSPopover) -> Bool { clipboard.started }

    func popoverDidDetach(_ popover: NSPopover) {
        panelState?.hovered = nil
        panelState?.floating = true
        item.button?.highlight(false)
        guard let window = popover.contentViewController?.view.window else { return }
        window.level = .floating
        window.hidesOnDeactivate = false
        window.collectionBehavior.insert(.fullScreenAuxiliary)
    }

    @objc private func activated(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        clipboard.foregroundChanged(to: app?.bundleIdentifier)
        if popover.isDetached, let app, app.processIdentifier != getpid() {
            previousApp = app
            panelState?.hovered = nil
        }
    }

    private func indicateCopy() {
        guard !clipboard.paused, !clipboard.needsPermission else { return }
        iconReset?.cancel()
        item.button?.image = Mark.menuBarImage(paused: false, copied: true)
        iconReset = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            self?.updateIcon()
        }
    }

    private func updateIcon() {
        let paused = clipboard.paused || clipboard.needsPermission
        item.button?.image = Mark.menuBarImage(paused: paused)
        let title = paused ? "ClipRoll — History paused" : "ClipRoll"
        item.button?.toolTip = title + (hotKey == nil ? "" : "  ⌃⌥V")
        item.button?.setAccessibilityLabel(title)
    }

    @objc private func toggle() {
        if popover.isDetached, let window = popover.contentViewController?.view.window, !window.isKeyWindow {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        } else if popover.isShown || popover.isDetached { close() }
        else { show() }
    }

    private func show() {
        guard let button = item.button else { return }
        if clipboard.started { clipboard.poll() }
        let previous = NSWorkspace.shared.frontmostApplication
        previousApp = previous?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : previous
        shouldReturnFocus = false
        let state = PanelState(clipboard: clipboard, hasShortcut: hotKey != nil, close: { [weak self] in self?.close() })
        state.onPickerChange = { [weak self] picking in
            guard let self, !popover.isDetached else { return }
            // The app chooser temporarily takes focus; keep the settings it belongs to open.
            popover.behavior = picking ? .applicationDefined : .transient
            if !picking { popover.contentViewController?.view.window?.makeKey() }
        }
        if clipboard.started, let name = UserDefaults.standard.string(forKey: "panelLayout"),
           let layout = PanelLayout(rawValue: name) { state.layout = layout }
        if let pendingLimits {
            state.openSettings(.history, animated: false)
            state.settings.draft = pendingLimits
            self.pendingLimits = nil
        }
        let host = NSHostingController(rootView: HistoryPanel(state: state))
        host.title = "ClipRoll"
        state.returnFocus = { [weak self, weak host] in
            if host?.view.window?.isKeyWindow == true, NSApp.isActive { self?.previousApp?.activate() }
        }
        state.onLayout = { [weak self, weak host] layout in
            guard let self else { return }
            UserDefaults.standard.set(layout.rawValue, forKey: "panelLayout")
            if popover.isDetached { host?.view.window?.setContentSize(layout.size) }
            else { popover.contentSize = layout.size }
        }
        state.onHoverImage = { [weak self, weak host] clip, seed in
            guard let self else { return }
            guard let window = host?.view.window, let clip, let seed else { hover.hide(); return }
            hover.show(clip, seed: seed, beside: window)
        }
        popover.contentViewController = host
        popover.contentSize = state.layout.size
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        host.view.window?.makeKey()
        button.highlight(true)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak host] event in
            guard let window = host?.view.window, event.window === window,
                  (window.firstResponder as? NSTextView)?.hasMarkedText() != true
            else { return event }
            return state.handle(event) ? nil : event
        }
    }

    private func close() {
        shouldReturnFocus = true
        popover.performClose(nil)
    }

    func popoverDidClose(_ notification: Notification) {
        pendingLimits = panelState?.unsavedLimits
        panelState?.endSession()
        hover.hide()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        item.button?.highlight(false)
        popover.contentViewController = nil
        if shouldReturnFocus, NSApp.isActive { previousApp?.activate() }
        previousApp = nil
    }

    // Carbon delivers only the registered shortcuts. Reserve Paste Next only while needed.
    private func registerShortcut() {
        let target = GetApplicationEventTarget()
        var events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let result = InstallEventHandler(target, { _, event, _ in
            var key = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
                  key.signature == 0x43524F4C else { return OSStatus(eventNotHandledErr) }
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            let id = key.id
            MainActor.assumeIsolated {
                let app = NSApp.delegate as? ClipRollApp
                if id == 1 && pressed { app?.toggle() }
                if id == 2 { app?.pasteNext(pressed: pressed) }
            }
            return noErr
        }, 2, &events, nil, nil)
        guard result == noErr else { return }
        let identifier = EventHotKeyID(signature: 0x43524F4C, id: 1)
        RegisterEventHotKey(UInt32(kVK_ANSI_V), UInt32(controlKey | optionKey), identifier, target, 0, &hotKey)
        clipboard.onQueueChange = { [weak self] in self?.updateQueueShortcut() }
    }

    private func updateQueueShortcut() {
        if clipboard.queue.isEmpty {
            if let nextHotKey { UnregisterEventHotKey(nextHotKey) }
            nextHotKey = nil
            pasteTarget = nil
        } else if nextHotKey == nil {
            let identifier = EventHotKeyID(signature: 0x43524F4C, id: 2)
            RegisterEventHotKey(UInt32(kVK_ANSI_V), UInt32(controlKey | optionKey | shiftKey),
                                identifier, GetApplicationEventTarget(), 0, &nextHotKey)
        }
        clipboard.nextShortcutAvailable = nextHotKey != nil
    }

    private func pasteNext(pressed: Bool) {
        if pressed {
            clipboard.expire()
            guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid(),
                  let clip = clipboard.queue.first else { pasteTarget = nil; return }
            pasteTarget = (app, clip)
            return
        }
        // Send exactly one Paste on release. Never redirect it after an app switch or permission prompt.
        defer { pasteTarget = nil }
        clipboard.expire()
        guard let (app, id) = pasteTarget, app.isActive, !app.isTerminated, clipboard.queue.first == id else { return }
        guard CGPreflightPostEventAccess() else {
            clipboard.notice = "Paste Next needs Accessibility access. The queue is unchanged. You can use Copy next instead."
            _ = CGRequestPostEventAccess()
            return
        }
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else { return }
        down.flags = .maskCommand
        up.flags = .maskCommand
        guard app.isActive, clipboard.copyNext(expected: id) else { return }
        down.postToPid(app.processIdentifier)
        up.postToPid(app.processIdentifier)
    }

    private func installEditMenu() {
        let main = NSMenu()
        let app = NSMenu(title: "ClipRoll")
        let appItem = NSMenuItem()
        appItem.submenu = app
        main.addItem(appItem)
        app.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        app.addItem(withTitle: "Quit ClipRoll", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenu(title: "Edit")
        let parent = NSMenuItem()
        parent.submenu = edit
        main.addItem(parent)
        for (title, action, key) in [
            ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
            ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a"),
        ] {
            edit.addItem(withTitle: title, action: action, keyEquivalent: key)
        }
        NSApp.mainMenu = main
    }
}
