import Foundation
import Combine

/// One search session shared by the panels on every display.
final class SearchSession: ObservableObject {
    @Published var searchQuery = "" {
        willSet {
            if newValue != searchQuery {
                resetSelection()
            }
        }
    }
    @Published var resultLimit = 10
    @Published var historyNavigationIndex: Int?
    @Published var selectedIndex = 0
    @Published var isBringAllFocused = false
    @Published var focusedDisplayID: UInt32?

    private(set) var refreshTimer: Timer?
    private let refreshWindows: () -> Void

    init(refreshWindows: @escaping () -> Void = { WindowManager.shared.refreshWindows() }) {
        self.refreshWindows = refreshWindows
    }

    func begin() {
        end()
        searchQuery = ""
        resetSelection()
        refreshWindows()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.refreshWindows()
        }
    }

    func end() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        focusedDisplayID = nil
    }

    private func resetSelection() {
        resultLimit = 10
        historyNavigationIndex = nil
        selectedIndex = 0
        isBringAllFocused = false
    }

    deinit {
        refreshTimer?.invalidate()
    }
}
