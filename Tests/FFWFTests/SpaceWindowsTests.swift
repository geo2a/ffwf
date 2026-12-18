import Cocoa
import XCTest
@testable import FFWF

final class SpaceWindowsTests: XCTestCase {
    private let brave = SpaceWindow(number: 12, pid: 42, desktop: "Desktop 2", title: "")

    private func row(_ number: CGWindowID, layer: Int = 0, height: Double = 800, alpha: Double = 1) -> [String: Any] {
        [kCGWindowNumber as String: number, kCGWindowOwnerPID as String: pid_t(42),
         kCGWindowLayer as String: layer, kCGWindowAlpha as String: alpha,
         kCGWindowBounds as String: ["Width": 1200.0, "Height": height]]
    }

    func testFiltersVisibleWindowsDuplicatesAndBrowserHelperSurfaces() {
        let rows = [row(11), row(12), row(12), row(13, layer: 3), row(14, height: 40),
                    row(15, alpha: 0), row(16), [:]]
        let desktops: [CGWindowID: String] = [11: "Desktop 2", 12: "Desktop 2", 13: "Desktop 2",
                                               14: "Desktop 2", 15: "Desktop 2"]
        let results = SpaceWindow.candidates(rows, desktops: desktops, visible: [11])
        XCTAssertEqual(results.map(\.number), [12])
    }

    func testUnseenWindowsAreSearchableAndDistinctWithoutTitles() {
        let second = SpaceWindow(number: 13, pid: 42, desktop: "Desktop 2", title: "")
        let windows = [brave, second].map { $0.result(appName: "Brave Browser", icon: nil, previous: nil) }
        let rows = FuzzyMatcher.filterWindows(windows, query: "brave desktop 2")
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(Set(rows.map(\.id)).count, 2)
        XCTAssertEqual(Set(rows.map { $0.window.recencyKey }).count, 2)
        XCTAssertEqual(windows.first?.subtitle, "Desktop 2 · Window 12")
    }

    func testWindowKeepsIdentityAndLastSeenTitleAcrossSpaces() {
        let local = WindowInfo(id: 5, title: "Inbox", ownerName: "Brave Browser", processID: 42,
                               windowNumber: 12, accessibilityWindowID: 77, icon: nil)
        let remote = brave.result(appName: local.ownerName, icon: nil, previous: local)
        XCTAssertEqual(remote.title, "Inbox")
        XCTAssertEqual(remote.otherDesktop, "Desktop 2")
        XCTAssertEqual(remote.focusRecencyKey, local.focusRecencyKey)
        XCTAssertEqual(remote.recencyKey, local.recencyKey)
        let unseen = brave.result(appName: local.ownerName, icon: nil, previous: nil)
        let ids = [local, remote, unseen].map { ScoredWindow(window: $0, score: 0).id }
        XCTAssertEqual(Set(ids).count, 1)
    }

    func testReusedWindowNumberDoesNotInheritAnotherAppsTitle() {
        let other = WindowInfo(id: 0, title: "Notes", ownerName: "Editor", processID: 9,
                               windowNumber: 12, accessibilityWindowID: 123, icon: nil)
        let remote = brave.result(appName: "Brave Browser", icon: nil, previous: other)
        XCTAssertTrue(remote.title.isEmpty)
        XCTAssertNil(remote.accessibilityWindowID)
    }

    func testInvalidWindowDoesNotActivateAnUnrelatedSibling() {
        SpaceWindows.bringForward(pid: 42, number: 0) { XCTFail("Unexpected application activation") }
    }
}
