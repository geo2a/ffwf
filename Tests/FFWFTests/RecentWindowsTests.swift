import Cocoa
import XCTest
@testable import FFWF

final class RecentWindowsTests: XCTestCase {
    private func window(_ id: Int, title: String, accessibilityID: UInt? = nil, kind: WindowKind = .window) -> WindowInfo {
        WindowInfo(id: id, title: title, ownerName: "Google Chrome", processID: 42,
                   windowNumber: 0, accessibilityWindowID: accessibilityID, kind: kind, icon: nil)
    }

    func testEmptyQueryShowsEveryWindowInRecentUseOrder() {
        let windows = (0..<40).map { window($0, title: "Window \($0)") }
        let recency = Dictionary(uniqueKeysWithValues: windows.map { ($0.recencyKey, Double($0.id)) })

        let result = FuzzyMatcher.filterWindows(windows, query: "", recency: recency)

        XCTAssertEqual(result.count, 40)
        XCTAssertEqual(result.map { $0.window.id }, Array((0..<40).reversed()))
    }

    func testUntrackedWindowsHaveStableOrderAfterRefreshReassignsIDs() {
        let alpha = window(9, title: "Alpha")
        let beta = window(1, title: "Beta")
        let refreshedAlpha = window(1, title: "Alpha")
        let refreshedBeta = window(9, title: "Beta")

        let first = FuzzyMatcher.filterWindows([beta, alpha], query: "")
        let refreshed = FuzzyMatcher.filterWindows([refreshedAlpha, refreshedBeta], query: "")

        XCTAssertEqual(first.map { $0.window.title }, ["Alpha", "Beta"])
        XCTAssertEqual(first.map { $0.window.title }, refreshed.map { $0.window.title })
    }

    func testRowIDsSurviveRenumberingAndDistinguishDuplicateTabsAndNames() {
        func tab(_ id: Int, _ number: Int) -> WindowInfo {
            window(id, title: "Inbox", accessibilityID: 7,
                   kind: .chromeTab(windowTitle: "Chrome", tabTitle: "Inbox", tabIndex: number))
        }
        let first = FuzzyMatcher.filterWindows([tab(1, 1), tab(2, 2), window(3, title: "Same"),
                                                 window(4, title: "Same")], query: "")
        let next = FuzzyMatcher.filterWindows([window(1, title: "Same"), tab(4, 2),
                                                window(2, title: "Same"), tab(3, 1)], query: "")
        XCTAssertEqual(Set(first.map(\.id)).count, 4)
        XCTAssertEqual(first.map(\.id), next.map(\.id))
        XCTAssertEqual(next.compactMap { $0.window.tabIndex }, [1, 2])
    }

    @MainActor
    func testArrowsKeepOrderAndSelectionAcrossLiveRefreshes() async {
        _ = NSApplication.shared
        let manager = WindowManager.shared
        let previous = manager.windows
        defer { manager.windows = previous }
        let session = SearchSession(refreshWindows: {})
        manager.windows = [window(0, title: "Alpha", accessibilityID: 10),
                           window(1, title: "Bravo", accessibilityID: 20),
                           window(2, title: "Charlie", accessibilityID: 30)]
        session.begin()
        defer { session.end() }
        session.moveSelection(by: 1)
        session.moveSelection(by: 1)
        session.moveSelection(by: -1)
        XCTAssertEqual(session.selectedIndex, 1)
        let selected = session.results[1].id

        manager.windows = [window(0, title: "Charlie", accessibilityID: 30),
                           window(1, title: "Aardvark", accessibilityID: 40),
                           window(2, title: "Zulu", accessibilityID: 20),
                           window(3, title: "Alpha", accessibilityID: 10)]
        XCTAssertEqual(session.results.map { $0.window.title }, ["Alpha", "Zulu", "Charlie", "Aardvark"])
        XCTAssertEqual(session.results[session.selectedIndex].id, selected)

        manager.windows = Array(manager.windows.dropLast())
        XCTAssertEqual(session.selectedIndex, 0)
        XCTAssertEqual(session.results[session.selectedIndex].id, selected)
        session.searchQuery = "Google Chrome"
        XCTAssertEqual(session.results.map { $0.window.title }, ["Aardvark", "Charlie", "Zulu"])
        session.moveSelection(by: 1)
        session.moveSelection(by: 1)
        manager.windows = Array(manager.windows.dropLast())
        XCTAssertEqual(session.selectedIndex, 1)
        manager.windows = []
        XCTAssertEqual(session.selectedIndex, 0)
        XCTAssertTrue(session.results.isEmpty)
    }

    @MainActor
    func testViewExposesAllWindowsWithoutAResultLimit() async {
        _ = NSApplication.shared
        let manager = WindowManager.shared
        let previous = manager.windows
        defer { manager.windows = previous }
        manager.windows = (0..<35).map { window($0, title: "FFWF regression window \($0)") }
        let session = SearchSession(refreshWindows: {})
        session.begin()
        defer { session.end() }
        let view = ContentView(hideWindow: {}, session: session, displayID: 1)

        XCTAssertEqual(view.filteredItems.count, 35)
        session.searchQuery = "regression"
        XCTAssertEqual(view.filteredItems.count, 35)
        session.searchQuery = "no matching title"
        XCTAssertTrue(view.filteredItems.isEmpty)
    }
}
