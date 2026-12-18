import XCTest
@testable import FFWF

final class SearchSessionTests: XCTestCase {
    func testChangingQueryResetsNavigationAcrossPanels() {
        let session = SearchSession(refreshWindows: {})
        session.searchQuery = "chrome"
        session.selectedIndex = 4
        session.isBringAllFocused = true

        session.searchQuery = "terminal"

        XCTAssertEqual(session.selectedIndex, 0)
        XCTAssertFalse(session.isBringAllFocused)
    }

    func testWritingSameQueryDoesNotResetSelection() {
        let session = SearchSession(refreshWindows: {})
        session.searchQuery = "chrome"
        session.selectedIndex = 3

        session.searchQuery = "chrome"

        XCTAssertEqual(session.selectedIndex, 3)
    }

    @MainActor
    func testReopeningHasOneRefreshTimerAndClosingStopsIt() async throws {
        var refreshCount = 0
        let session = SearchSession(refreshWindows: { refreshCount += 1 })
        session.begin()
        let firstTimer = try XCTUnwrap(session.refreshTimer)
        session.searchQuery = "slack"
        session.selectedIndex = 2
        session.focusedDisplayID = 7

        session.begin()
        let currentTimer = try XCTUnwrap(session.refreshTimer)

        XCTAssertFalse(firstTimer.isValid)
        XCTAssertTrue(currentTimer.isValid)
        XCTAssertEqual(refreshCount, 2)
        XCTAssertEqual(session.searchQuery, "")
        XCTAssertEqual(session.selectedIndex, 0)
        XCTAssertNil(session.focusedDisplayID)
        currentTimer.fire()
        XCTAssertEqual(refreshCount, 3)

        session.end()
        XCTAssertFalse(currentTimer.isValid)
        XCTAssertNil(session.refreshTimer)
    }
}
