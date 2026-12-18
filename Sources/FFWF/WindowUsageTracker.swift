import Cocoa
import ApplicationServices

/// Observe only the frontmost app, including focus changes between its windows.
final class WindowUsageTracker {
    private let recency: WindowRecency
    private var workspaceObserver: NSObjectProtocol?
    private var observer: AXObserver?
    private var application: AXUIElement?
    private var observedWindow: AXUIElement?
    private var processID: pid_t?
    private var ownerName = ""
    private var lastFocus: Focus?

    private struct Focus: Equatable {
        let processID: pid_t
        let windowID: CFHashCode
        let title: String
    }

    init(recency: WindowRecency = .shared) {
        self.recency = recency
    }

    func start() {
        guard workspaceObserver == nil else { return }
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.captureCurrentFocus()
        }
        captureCurrentFocus()
    }

    /// Also capture the current window just before FFWF takes keyboard focus.
    func captureCurrentFocus() {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            detachAccessibilityObserver()
            return
        }
        if processID != app.processIdentifier {
            attach(to: app)
        }
        recordFocusedWindow()
    }

    private func attach(to app: NSRunningApplication) {
        detachAccessibilityObserver()
        processID = app.processIdentifier
        ownerName = app.localizedName ?? "Unknown"
        application = AXUIElementCreateApplication(app.processIdentifier)
        var created: AXObserver?
        let result = AXObserverCreate(app.processIdentifier, { _, _, _, context in
            guard let context else { return }
            Unmanaged<WindowUsageTracker>.fromOpaque(context).takeUnretainedValue().recordFocusedWindow()
        }, &created)
        guard result == .success, let created, let application else { return }
        observer = created
        let context = Unmanaged.passUnretained(self).toOpaque()
        AXObserverAddNotification(created, application, kAXFocusedWindowChangedNotification as CFString, context)
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
    }

    private func recordFocusedWindow() {
        guard let processID, let application,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == processID else { return }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXFocusedWindowAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return }
        let window = value as! AXUIElement
        if observedWindow.map({ CFEqual($0, window) }) != true {
            if let observer {
                if let oldWindow = observedWindow {
                    AXObserverRemoveNotification(observer, oldWindow, kAXTitleChangedNotification as CFString)
                }
                AXObserverAddNotification(observer, window, kAXTitleChangedNotification as CFString,
                                          Unmanaged.passUnretained(self).toOpaque())
            }
            observedWindow = window
        }
        var titleValue: CFTypeRef?
        AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &titleValue)
        let title = titleValue as? String ?? ""
        let focus = Focus(processID: processID, windowID: CFHash(window), title: title)
        guard focus != lastFocus else { return }
        lastFocus = focus
        recency.recordFocus(ownerName: ownerName, title: title, processID: processID, windowID: focus.windowID)
    }

    private func detachAccessibilityObserver() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
        observedWindow = nil
        application = nil
        processID = nil
    }

    func stop() {
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
        }
        workspaceObserver = nil
        detachAccessibilityObserver()
    }

    deinit {
        stop()
    }
}
