import Cocoa
import ApplicationServices

/// A window on a Space that is currently inactive on every display.
struct SpaceWindow {
    let number: CGWindowID
    let pid: pid_t
    let desktop: String
    let title: String

    static func candidates(_ rows: [[String: Any]], desktops: [CGWindowID: String],
                           visible: Set<CGWindowID>) -> [SpaceWindow] {
        var seen = visible
        return rows.compactMap { row in
            guard let id = row[kCGWindowNumber as String] as? CGWindowID,
                  let desktop = desktops[id], !seen.contains(id),
                  let pid = row[kCGWindowOwnerPID as String] as? pid_t,
                  row[kCGWindowLayer as String] as? Int == 0,
                  (row[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let bounds = row[kCGWindowBounds as String] as? [String: Any],
                  // Exclude browser toolbars, status strips and tiny helper surfaces.
                  (bounds["Width"] as? Double ?? 0) >= 100,
                  (bounds["Height"] as? Double ?? 0) >= 80 else { return nil }
            seen.insert(id)
            return SpaceWindow(number: id, pid: pid, desktop: desktop,
                               title: row[kCGWindowName as String] as? String ?? "")
        }
    }

    func result(appName: String, icon: NSImage?, previous: WindowInfo?) -> WindowInfo {
        let known = previous?.processID == pid && previous?.windowNumber == Int(number) ? previous : nil
        let name = title.isEmpty ? known?.title ?? "" : title
        return WindowInfo(id: 0, title: name, ownerName: appName, processID: pid,
                          windowNumber: Int(number), accessibilityWindowID: known?.accessibilityWindowID,
                          otherDesktop: desktop, icon: icon)
    }
}

/// Optional macOS interfaces used by window switchers. Resolve them at runtime
/// so a missing symbol leaves the ordinary Accessibility path intact.
enum SpaceWindows {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Displays = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias Windows = @convention(c) (Int32, UInt32, CFArray, UInt32,
        UnsafeMutablePointer<UInt64>, UnsafeMutablePointer<UInt64>) -> Unmanaged<CFArray>?
    private typealias Number = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    private typealias Process = @convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus
    private typealias Front = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, CGWindowID, UInt32) -> OSStatus

    private static let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        guard let raw = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name)
                ?? skyLight.flatMap({ dlsym($0, name) }) else { return nil }
        return unsafeBitCast(raw, to: type)
    }
    private static let connection = symbol("SLSMainConnectionID", as: Connection.self)
    private static let displays = symbol("SLSCopyManagedDisplaySpaces", as: Displays.self)
    private static let windows = symbol("SLSCopyWindowsWithOptionsAndTags", as: Windows.self)
    private static let getNumber = symbol("_AXUIElementGetWindow", as: Number.self)
    private static let process = symbol("GetProcessForPID", as: Process.self)
    private static let front = symbol("_SLPSSetFrontProcessWithOptions", as: Front.self)

    static func number(of window: AXUIElement) -> CGWindowID {
        var id: CGWindowID = 0
        return getNumber?(window, &id) == .success ? id : 0
    }

    static func inactiveWindows() -> [pid_t: [SpaceWindow]] {
        guard let cid = connection?(), let displays, let windows, getNumber != nil,
              let screens = displays(cid)?.takeRetainedValue() as? [[String: Any]] else { return [:] }

        var visible = Set<CGWindowID>()
        var desktops: [CGWindowID: String] = [:]
        var desktopIndex = 0
        for screen in screens {
            guard let active = (screen["Current Space"] as? [String: Any])?["id64"] as? UInt64,
                  let spaces = screen["Spaces"] as? [[String: Any]] else { return [:] }
            for space in spaces {
                guard let id = space["id64"] as? UInt64 else { continue }
                let fullScreen = space["type"] as? Int == 4
                if !fullScreen { desktopIndex += 1 }
                var required: UInt64 = 0, excluded: UInt64 = 0
                // Option 2 requests windows ordered into this Space.
                guard let ids = windows(cid, 0, [NSNumber(value: id)] as CFArray, 2, &required, &excluded)?
                    .takeRetainedValue() as? [CGWindowID] else { return [:] }
                if id == active {
                    visible.formUnion(ids)
                } else {
                    for number in ids {
                        desktops[number] = fullScreen ? "Full Screen" : "Desktop \(desktopIndex)"
                    }
                }
            }
        }

        // CGWindowListCreateDescriptionFromArray expects raw IDs, not CFNumbers.
        var pointers = desktops.keys.filter { !visible.contains($0) }.map { UnsafeRawPointer(bitPattern: UInt($0)) }
        let count = pointers.count
        guard count > 0, let ids = CFArrayCreate(nil, &pointers, count, nil),
              let rows = CGWindowListCreateDescriptionFromArray(ids) as? [[String: Any]] else { return [:] }
        let candidates = SpaceWindow.candidates(rows, desktops: desktops, visible: visible)
        return Dictionary(grouping: candidates, by: \.pid)
    }

    static func bringForward(pid: pid_t, number: CGWindowID, fallback: () -> Void) {
        // Validate the owner again in case the window closed between search and Return.
        guard number != 0,
              let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, number) as? [[String: Any]],
              rows.first?[kCGWindowOwnerPID as String] as? pid_t == pid else { return }
        var psn = ProcessSerialNumber()
        // kCPSUserGenerated selects the specified window on its original Space.
        guard let process, let front, process(pid, &psn) == noErr,
              front(&psn, number, 0x200) == noErr else {
            fallback()
            return
        }
    }
}
