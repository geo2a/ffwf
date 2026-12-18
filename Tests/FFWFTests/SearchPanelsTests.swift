import Cocoa
import SwiftUI
import XCTest
@testable import FFWF

final class SearchPanelsTests: XCTestCase {
    @MainActor
    private func makeDelegate() -> AppDelegate {
        _ = NSApplication.shared
        return AppDelegate()
    }

    @MainActor
    func testArrowNavigationScrollsOnlyWhenLeavingVisibleRows() async throws {
        _ = NSApplication.shared
        let manager = WindowManager.shared
        let previous = manager.windows
        let session = SearchSession(refreshWindows: {})
        defer {
            session.end()
            manager.windows = previous
        }
        manager.windows = (0..<40).map {
            let title = String(format: "Row %02d", $0) + String(repeating: " long title", count: $0 % 3 * 10)
            return WindowInfo(id: $0, title: title, ownerName: "Test",
                       processID: 42, windowNumber: 0, accessibilityWindowID: UInt($0), icon: nil)
        }
        session.begin()
        let content = ContentView(hideWindow: {}, session: session, displayID: 1)
        let host = NSHostingController(rootView: content)
        let panel = KeyableWindow(contentViewController: host)
        panel.setContentSize(NSSize(width: 600, height: 400))
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        func table(in view: NSView) -> NSTableView? {
            if let table = view as? NSTableView { return table }
            for child in view.subviews {
                if let found = table(in: child) { return found }
            }
            return nil
        }
        func layout() async throws {
            host.view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(40))
            host.view.layoutSubtreeIfNeeded()
        }
        try await layout()
        let list = try XCTUnwrap(table(in: host.view))
        XCTAssertEqual(list.numberOfRows, 40)
        let start = list.visibleRect.minY
        for _ in 0..<2 {
            session.moveSelection(by: 1)
            try await layout()
            XCTAssertEqual(list.visibleRect.minY, start, accuracy: 1)
        }
        for _ in 0..<12 { session.moveSelection(by: 1) }
        try await layout()
        let scrolled = list.visibleRect.minY
        XCTAssertGreaterThan(scrolled, start)
        XCTAssertTrue(list.visibleRect.contains(list.rect(ofRow: session.selectedIndex)))
        session.moveSelection(by: -1)
        try await layout()
        XCTAssertEqual(list.visibleRect.minY, scrolled, accuracy: 1)
        for _ in 0..<13 { session.moveSelection(by: -1) }
        try await layout()
        XCTAssertEqual(list.visibleRect.minY, start, accuracy: 1)
    }

    @MainActor
    func testCentersOneHiddenPanelInEachDisplaysUsableFrame() async throws {
        let delegate = makeDelegate()
        defer { delegate.synchronizeSearchWindows(for: []) }
        let displays = [
            SearchDisplay(id: 1, visibleFrame: NSRect(x: 0, y: 30, width: 1440, height: 850)),
            SearchDisplay(id: 2, visibleFrame: NSRect(x: -1920, y: -200, width: 1920, height: 1040))
        ]

        delegate.synchronizeSearchWindows(for: displays)

        XCTAssertEqual(delegate.searchWindows.count, 2)
        for display in displays {
            let window = try XCTUnwrap(delegate.searchWindows[display.id])
            XCTAssertEqual(window.frame.midX, display.visibleFrame.midX, accuracy: 0.5)
            XCTAssertEqual(window.frame.midY, display.visibleFrame.midY, accuracy: 0.5)
            XCTAssertEqual(window.frame.size, NSSize(width: 600, height: 400))
            XCTAssertFalse(window.isVisible)
        }
    }

    @MainActor
    func testEveryPanelUsesSameSearchAndSelectionState() async throws {
        let delegate = makeDelegate()
        defer { delegate.synchronizeSearchWindows(for: []) }
        let frame = NSRect(x: 0, y: 0, width: 1440, height: 900)
        delegate.synchronizeSearchWindows(for: [SearchDisplay(id: 1, visibleFrame: frame)])
        delegate.searchSession.searchQuery = "terminal"
        delegate.searchSession.selectedIndex = 3
        delegate.searchSession.isBringAllFocused = true

        delegate.synchronizeSearchWindows(for: [
            SearchDisplay(id: 1, visibleFrame: frame),
            SearchDisplay(id: 2, visibleFrame: frame.offsetBy(dx: 1440, dy: 0))
        ])

        for (id, window) in delegate.searchWindows {
            let host = try XCTUnwrap(window.contentViewController as? NSHostingController<ContentView>)
            XCTAssertTrue(host.rootView.session === delegate.searchSession)
            XCTAssertEqual(host.rootView.displayID, id)
            XCTAssertEqual(host.rootView.session.searchQuery, "terminal")
            XCTAssertEqual(host.rootView.session.selectedIndex, 3)
            XCTAssertTrue(host.rootView.session.isBringAllFocused)
        }
        XCTAssertNil(delegate.searchSession.refreshTimer)
    }

    @MainActor
    func testDisplayRearrangementReusesAndRecentersPanel() async throws {
        let delegate = makeDelegate()
        defer { delegate.synchronizeSearchWindows(for: []) }
        delegate.synchronizeSearchWindows(for: [
            SearchDisplay(id: 1, visibleFrame: NSRect(x: 0, y: 0, width: 1440, height: 900))
        ])
        let original = try XCTUnwrap(delegate.searchWindows[1])
        delegate.searchSession.searchQuery = "chrome"
        let rearranged = NSRect(x: -1600, y: 100, width: 1600, height: 1000)

        delegate.synchronizeSearchWindows(for: [SearchDisplay(id: 1, visibleFrame: rearranged)])

        XCTAssertTrue(delegate.searchWindows[1] === original)
        XCTAssertEqual(original.frame.midX, rearranged.midX, accuracy: 0.5)
        XCTAssertEqual(original.frame.midY, rearranged.midY, accuracy: 0.5)
        XCTAssertEqual(delegate.searchSession.searchQuery, "chrome")
    }

    @MainActor
    func testDisconnectRemovesOnlyThatPanelAndKeepsSearch() async throws {
        let delegate = makeDelegate()
        defer { delegate.synchronizeSearchWindows(for: []) }
        let frame = NSRect(x: 0, y: 0, width: 1440, height: 900)
        delegate.synchronizeSearchWindows(for: [
            SearchDisplay(id: 1, visibleFrame: frame),
            SearchDisplay(id: 2, visibleFrame: frame.offsetBy(dx: 1440, dy: 0))
        ])
        let retained = try XCTUnwrap(delegate.searchWindows[1])
        let removed = try XCTUnwrap(delegate.searchWindows[2])
        delegate.searchSession.searchQuery = "messages"
        delegate.searchSession.selectedIndex = 2

        delegate.synchronizeSearchWindows(for: [SearchDisplay(id: 1, visibleFrame: frame)])

        XCTAssertEqual(delegate.searchWindows.count, 1)
        XCTAssertTrue(delegate.searchWindows[1] === retained)
        XCTAssertNil(delegate.searchWindows[2])
        XCTAssertNil(removed.delegate)
        XCTAssertFalse(removed.isVisible)
        XCTAssertEqual(delegate.searchSession.searchQuery, "messages")
        XCTAssertEqual(delegate.searchSession.selectedIndex, 2)
    }

    @MainActor
    func testKeyboardFocusTransfersWithoutResettingSearch() async throws {
        let delegate = makeDelegate()
        defer { delegate.synchronizeSearchWindows(for: []) }
        let frame = NSRect(x: 0, y: 0, width: 1440, height: 900)
        delegate.synchronizeSearchWindows(for: [
            SearchDisplay(id: 1, visibleFrame: frame),
            SearchDisplay(id: 2, visibleFrame: frame.offsetBy(dx: 1440, dy: 0))
        ])
        delegate.searchSession.searchQuery = "slack"
        delegate.searchSession.selectedIndex = 4
        let first = try XCTUnwrap(delegate.searchWindows[1])
        let second = try XCTUnwrap(delegate.searchWindows[2])

        delegate.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: first))
        XCTAssertEqual(delegate.searchSession.focusedDisplayID, 1)
        delegate.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: second))

        XCTAssertEqual(delegate.searchSession.focusedDisplayID, 2)
        XCTAssertEqual(delegate.searchSession.searchQuery, "slack")
        XCTAssertEqual(delegate.searchSession.selectedIndex, 4)
    }
}
