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

    func testTypingNarrowsListWithoutChangingRecentUseOrder() {
        let older = window(1, title: "mail")
        let newer = window(2, title: "Company mail archive")
        let unrelated = window(3, title: "Calendar")
        let recency = [older.recencyKey: 10.0, newer.recencyKey: 20.0, unrelated.recencyKey: 30.0]
        let windows = [older, newer, unrelated]
        let initial = FuzzyMatcher.filterWindows(windows, query: "", recency: recency)

        let narrowed = FuzzyMatcher.filterWindows(windows, query: "mail", recency: recency)

        XCTAssertEqual(narrowed.map { $0.window.id }, [2, 1])
        XCTAssertEqual(narrowed.map { $0.window.id }, initial.filter { $0.window.id != 3 }.map { $0.window.id })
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
        session.searchQuery = "chrome"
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

    @MainActor
    func testNormalWindowFocusUpdatesOrderAndPersistsIt() async throws {
        let suite = "FFWFTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var now = 10.0
        let recency = WindowRecency(defaults: defaults, clock: { now })
        let first = window(1, title: "First", accessibilityID: 100)
        let second = window(2, title: "Second", accessibilityID: 200)
        recency.recordFocus(ownerName: "Google Chrome", title: "First", processID: 42, windowID: 100)
        now = 20
        recency.recordFocus(ownerName: "Google Chrome", title: "Second", processID: 42, windowID: 200)

        let result = FuzzyMatcher.filterWindows([first, second], query: "", recency: recency.lastActivation)
        let restored = WindowRecency(defaults: defaults)

        XCTAssertEqual(result.map { $0.window.id }, [2, 1])
        XCTAssertEqual(restored.lastActivation, recency.lastActivation)
    }

    @MainActor
    func testUntitledWindowStillRecordsItsUse() async throws {
        let suite = "FFWFTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let recency = WindowRecency(defaults: defaults, clock: { 20 })
        let untitled = window(1, title: "", accessibilityID: 100)
        let named = window(2, title: "Named", accessibilityID: 200)

        recency.recordFocus(ownerName: "Google Chrome", title: "", processID: 42, windowID: 100)
        let result = FuzzyMatcher.filterWindows([named, untitled], query: "", recency: recency.lastActivation)

        XCTAssertEqual(result.map { $0.window.id }, [1, 2])
        XCTAssertEqual(recency.lastActivation[try XCTUnwrap(untitled.focusRecencyKey)], 20)
    }

    func testSameTitlesInDifferentWindowsDoNotShareFocusTime() {
        let first = window(1, title: "Same title", accessibilityID: 100)
        let second = window(2, title: "Same title", accessibilityID: 200)
        let key = WindowInfo.focusKey(ownerName: "Google Chrome", title: "Same title", processID: 42, windowID: 200)

        let result = FuzzyMatcher.filterWindows([first, second], query: "", recency: [key: 20])

        XCTAssertEqual(result.map { $0.window.id }, [2, 1])
        XCTAssertNotEqual(first.recencyKey, second.recencyKey)
    }

    func testChromeFocusPromotesActiveTabWithoutPromotingSiblingTabs() {
        let active = window(1, title: "Inbox", accessibilityID: 100,
                            kind: .chromeTab(windowTitle: "Inbox - Google Chrome", tabTitle: "Inbox", tabIndex: 1))
        let sibling = window(2, title: "Calendar", accessibilityID: 100,
                             kind: .chromeTab(windowTitle: "Inbox - Google Chrome", tabTitle: "Calendar", tabIndex: 2))
        let key = WindowInfo.focusKey(ownerName: "Google Chrome", title: "Inbox - Google Chrome", processID: 42, windowID: 100)

        let result = FuzzyMatcher.filterWindows([sibling, active], query: "", recency: [key: 20])

        XCTAssertEqual(result.map { $0.window.id }, [1, 2])
        XCTAssertEqual(active.focusRecencyKey, key)
        XCTAssertNotEqual(sibling.focusRecencyKey, key)
    }
}
