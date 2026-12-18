import SwiftUI
import Carbon

@main
struct FFWFApp: App {
    static let version = "1.2.0"

    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}

// Custom window that can become key even when borderless
class KeyableWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var statusItem: NSStatusItem?
    var searchWindows: [CGDirectDisplayID: NSWindow] = [:]
    let searchSession = SearchSession()
    private let windowUsageTracker = WindowUsageTracker()
    private(set) var isSearchVisible = false
    var settingsWindow: NSWindow?
    var aboutWindow: NSWindow?
    var eventMonitor: Any?
    var localEventMonitor: Any?
    var hotkeyRef: EventHotKeyRef?
    var hotkeyEventHandler: EventHandlerRef?
    var menu: NSMenu?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Listen for hotkey changes
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(hotkeyDidChange),
            name: .hotkeyChanged,
            object: nil
        )
        // Create status bar item
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        if let button = statusItem?.button {
            button.image = NSImage(systemSymbolName: "magnifyingglass.circle", accessibilityDescription: "FFWF Window Finder")
            button.action = #selector(handleStatusItemClick)
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])

            // Update tooltip with current hotkey
            updateTooltip()
        }

        // Create menu for right-click (but don't assign it yet)
        menu = NSMenu()
        menu?.addItem(NSMenuItem(title: "About FFWF", action: #selector(showAbout), keyEquivalent: ""))
        menu?.addItem(NSMenuItem.separator())
        menu?.addItem(NSMenuItem(title: "Settings...", action: #selector(showSettings), keyEquivalent: ","))
        menu?.addItem(NSMenuItem.separator())
        menu?.addItem(NSMenuItem(title: "Quit FFWF", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        // Keep one search panel per connected display.
        synchronizeSearchWindows(for: SearchDisplay.connected)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersDidChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        // Register global hotkey (Cmd+Shift+Space)
        registerGlobalHotkey()

        // Don't show in Dock
        NSApp.setActivationPolicy(.accessory)

        // Check for required permissions
        checkAccessibilityPermission()

        windowUsageTracker.start()
        // Start loading windows immediately at startup
        WindowManager.shared.refreshWindows()
    }

    func checkAccessibilityPermission() {
        // Check if we have accessibility permission
        let trusted = AXIsProcessTrusted()

        if !trusted {
            // Show alert after a short delay to ensure the app is fully loaded
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                let alert = NSAlert()
                alert.messageText = "Accessibility Permission Required"
                alert.informativeText = """
                FFWF needs Accessibility permission to function properly.

                Without this permission, FFWF cannot:
                • Read the list of open windows
                • Switch between windows
                • Display window titles

                Please grant Accessibility permission in System Settings.
                """
                alert.alertStyle = .warning
                alert.addButton(withTitle: "Open System Settings")
                alert.addButton(withTitle: "Quit")

                let response = alert.runModal()

                if response == .alertFirstButtonReturn {
                    // Open System Settings to Accessibility
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)

                    // Show follow-up instructions
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                        let followUp = NSAlert()
                        followUp.messageText = "Enable FFWF in Accessibility"
                        followUp.informativeText = """
                        1. Click the lock icon and enter your password
                        2. Find "FFWF" in the list
                        3. Toggle the switch ON
                        4. Quit and relaunch FFWF

                        FFWF will continue running in the background, but won't work until you grant permission and restart.
                        """
                        followUp.alertStyle = .informational
                        followUp.addButton(withTitle: "OK")
                        followUp.runModal()
                    }
                } else {
                    // User chose to quit
                    NSApp.terminate(nil)
                }
            }
        }
    }

    @objc func handleStatusItemClick(_ sender: Any?) {
        // Check if this is a right click
        if let event = NSApp.currentEvent, event.type == .rightMouseUp {
            // Show menu for right-click
            if let button = statusItem?.button, let menu = menu {
                statusItem?.menu = menu
                button.performClick(nil)
                statusItem?.menu = nil
            }
            return
        }

        // Left-click: toggle popover
        togglePopover()
    }

    func synchronizeSearchWindows(for displays: [SearchDisplay]) {
        let connectedIDs = Set(displays.map(\.id))
        for id in Array(searchWindows.keys) where !connectedIDs.contains(id) {
            if let window = searchWindows.removeValue(forKey: id) {
                window.delegate = nil
                window.close()
            }
        }

        for display in displays {
            let window: NSWindow
            if let existing = searchWindows[display.id] {
                window = existing
            } else {
                let contentView = ContentView(
                    hideWindow: hideSearchWindows,
                    session: searchSession,
                    displayID: display.id
                )
                window = KeyableWindow(contentViewController: NSHostingController(rootView: contentView))
                window.styleMask = [.borderless]
                window.isOpaque = false
                window.backgroundColor = .clear
                window.level = .floating
                window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
                window.setContentSize(NSSize(width: 600, height: 400))
                window.isMovableByWindowBackground = false
                window.isReleasedWhenClosed = false
                window.delegate = self
                searchWindows[display.id] = window
            }

            window.setFrameOrigin(NSPoint(
                x: display.visibleFrame.midX - window.frame.width / 2,
                y: display.visibleFrame.midY - window.frame.height / 2
            ))
            if isSearchVisible {
                window.orderFront(nil)
            }
        }
    }

    @objc func screenParametersDidChange() {
        let focusedID = searchSession.focusedDisplayID
        synchronizeSearchWindows(for: SearchDisplay.connected)
        guard isSearchVisible else { return }
        guard !searchWindows.isEmpty else {
            hideSearchWindows()
            return
        }
        if focusedID.flatMap({ searchWindows[$0] }) == nil {
            focusSearchWindow(on: SearchDisplay.preferredID)
        }
    }

    func togglePopover() {
        if isSearchVisible {
            hideSearchWindows()
        } else {
            showSearchWindows()
        }
    }

    func showSearchWindows() {
        guard !isSearchVisible else { return }
        windowUsageTracker.captureCurrentFocus()
        let preferredID = SearchDisplay.preferredID
        synchronizeSearchWindows(for: SearchDisplay.connected)
        guard !searchWindows.isEmpty else { return }

        searchSession.begin()
        isSearchVisible = true
        for window in searchWindows.values {
            window.orderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        focusSearchWindow(on: preferredID)
        startEventMonitor()
    }

    private func focusSearchWindow(on preferredID: CGDirectDisplayID?) {
        guard let id = preferredID.flatMap({ searchWindows[$0] == nil ? nil : $0 })
                ?? searchWindows.keys.sorted().first,
              let window = searchWindows[id] else { return }
        window.makeKeyAndOrderFront(nil)
        searchSession.focusedDisplayID = id
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              let id = searchWindows.first(where: { $0.value === window })?.key else { return }
        searchSession.focusedDisplayID = id
    }

    func hideSearchWindows() {
        isSearchVisible = false
        for window in searchWindows.values {
            window.orderOut(nil)
        }
        searchSession.end()
        stopEventMonitor()
    }

    func startEventMonitor() {
        stopEventMonitor()
        eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.hideSearchWindows()
        }
        localEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, let window = event.window else { return event }
            // Clicking another search panel transfers focus without dismissing the session.
            if !self.searchWindows.values.contains(where: { $0 === window }),
               window !== self.statusItem?.button?.window {
                self.hideSearchWindows()
            }
            return event
        }
    }

    func stopEventMonitor() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
        if let monitor = localEventMonitor {
            NSEvent.removeMonitor(monitor)
            localEventMonitor = nil
        }
    }

    func registerGlobalHotkey() {
        // Unregister existing hotkey if any
        if let existingRef = hotkeyRef {
            UnregisterEventHotKey(existingRef)
            hotkeyRef = nil
        }

        // Remove existing event handler if any
        if let existingHandler = hotkeyEventHandler {
            RemoveEventHandler(existingHandler)
            hotkeyEventHandler = nil
        }

        // Get hotkey from settings
        let hotkey = HotkeySettings.shared.hotkey

        var hotKeyID = EventHotKeyID()
        hotKeyID.id = 1
        hotKeyID.signature = 0x46464657 // 'FFFW' as OSType

        var eventType = EventTypeSpec()
        eventType.eventClass = OSType(kEventClassKeyboard)
        eventType.eventKind = OSType(kEventHotKeyPressed)

        var handler: EventHandlerRef?
        InstallEventHandler(GetApplicationEventTarget(), { (nextHandler, theEvent, userData) -> OSStatus in
            guard let userData = userData else { return noErr }
            let appDelegate = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async {
                appDelegate.togglePopover()
            }
            return noErr
        }, 1, &eventType, Unmanaged.passUnretained(self).toOpaque(), &handler)

        hotkeyEventHandler = handler

        RegisterEventHotKey(hotkey.keyCode, hotkey.modifiers, hotKeyID, GetApplicationEventTarget(), 0, &hotkeyRef)
    }

    @objc func hotkeyDidChange() {
        registerGlobalHotkey()
        updateTooltip()
    }

    func updateTooltip() {
        let hotkey = HotkeySettings.shared.hotkey
        let tooltip = "FFWF - Fast Fuzzy Window Finder (\(hotkey.displayString))"

        if let button = statusItem?.button {
            button.toolTip = tooltip
            button.setAccessibilityLabel("FFWF Window Finder")
            button.setAccessibilityHelp("Click to search and switch windows, or press \(hotkey.displayString)")
        }
    }

    @objc func showSettings() {
        // Create or show settings window
        if settingsWindow == nil {
            let settingsView = SettingsView()
            let hostingController = NSHostingController(rootView: settingsView)

            let window = NSWindow(contentViewController: hostingController)
            window.title = "FFWF Settings"
            window.styleMask = [.titled, .closable]
            window.center()
            window.setFrameAutosaveName("SettingsWindow")

            settingsWindow = window
        }

        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func showAbout() {
        // Create or show about window
        if aboutWindow == nil {
            let aboutView = AboutView(version: FFWFApp.version)
            let hostingController = NSHostingController(rootView: aboutView)

            let window = NSWindow(contentViewController: hostingController)
            window.title = "About FFWF"
            window.styleMask = [.titled, .closable]
            window.center()
            window.setFrameAutosaveName("AboutWindow")

            aboutWindow = window
        }

        aboutWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        windowUsageTracker.stop()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }
}
