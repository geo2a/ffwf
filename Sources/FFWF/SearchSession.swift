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
    @Published private(set) var results: [ScoredWindow] = []
    @Published var selectedIndex = 0
    @Published var isBringAllFocused = false
    @Published var focusedDisplayID: UInt32?

    private(set) var refreshTimer: Timer?
    private let refreshWindows: () -> Void
    private var updates: AnyCancellable?
    private var navigating = false

    init(refreshWindows: @escaping () -> Void = { WindowManager.shared.refreshWindows() }) {
        self.refreshWindows = refreshWindows
    }

    func begin() {
        end()
        searchQuery = ""
        resetSelection()
        observeResults()
        refreshWindows()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.refreshWindows()
        }
    }

    func end() {
        updates = nil
        refreshTimer?.invalidate()
        refreshTimer = nil
        focusedDisplayID = nil
    }

    func moveSelection(by delta: Int) {
        guard results.indices.contains(selectedIndex + delta) else { return }
        navigating = true
        selectedIndex += delta
    }

    private func updateResults(_ fresh: [ScoredWindow]) {
        guard navigating else {
            results = fresh
            return
        }

        // Keep surviving rows in place while navigating. Append newcomers and
        // follow the highlighted target if a preceding row disappears.
        let selectedID = results.indices.contains(selectedIndex) ? results[selectedIndex].id : nil
        var remaining = Dictionary(uniqueKeysWithValues: fresh.map { ($0.id, $0) })
        var ordered = results.compactMap { remaining.removeValue(forKey: $0.id) }
        ordered.append(contentsOf: fresh.filter { remaining[$0.id] != nil })
        let index = ordered.firstIndex { $0.id == selectedID } ?? min(selectedIndex, max(0, ordered.count - 1))
        results = ordered
        if selectedIndex != index { selectedIndex = index }
    }

    private func observeResults() {
        updates = WindowManager.shared.$windows
            .combineLatest(WindowRecency.shared.$lastActivation, $searchQuery.removeDuplicates())
            .sink { [weak self] windows, recency, query in
                self?.updateResults(FuzzyMatcher.filterWindows(windows, query: query, recency: recency))
            }
    }

    private func resetSelection() {
        navigating = false
        selectedIndex = 0
        isBringAllFocused = false
    }

    deinit {
        refreshTimer?.invalidate()
    }
}
