import Cocoa

struct SearchDisplay {
    let id: CGDirectDisplayID
    let visibleFrame: NSRect

    static var connected: [SearchDisplay] {
        NSScreen.screens.compactMap { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return nil
            }
            return SearchDisplay(id: id.uint32Value, visibleFrame: screen.visibleFrame)
        }
    }

    static var preferredID: CGDirectDisplayID? {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        return (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
