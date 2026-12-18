import Foundation

/// Tracks normal window focus and targets selected through FFWF.
final class WindowRecency: ObservableObject {
    static let shared = WindowRecency()

    private let maxEntries = 500
    private let userDefaultsKey = "windowRecency"
    private let lock = NSLock()
    private let defaults: UserDefaults
    private let clock: () -> TimeInterval
    private var store: [String: TimeInterval] = [:]

    @Published private(set) var lastActivation: [String: TimeInterval] = [:]

    init(defaults: UserDefaults = .standard, clock: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 }) {
        self.defaults = defaults
        self.clock = clock
        if let saved = defaults.dictionary(forKey: userDefaultsKey) as? [String: TimeInterval] {
            store = saved
            lastActivation = saved
        }
    }

    func recordActivation(_ window: WindowInfo) {
        record(key: window.recencyKey)
    }

    func recordFocus(ownerName: String, title: String, processID: pid_t? = nil, windowID: CFHashCode? = nil) {
        guard !title.isEmpty || windowID != nil else { return }
        record(key: WindowInfo.focusKey(ownerName: ownerName, title: title, processID: processID, windowID: windowID))
    }

    private func record(key: String) {
        lock.lock()
        store[key] = clock()
        if store.count > maxEntries {
            let survivors = store.sorted { $0.value > $1.value }.prefix(maxEntries)
            store = Dictionary(uniqueKeysWithValues: survivors.map { ($0.key, $0.value) })
        }
        let snapshot = store
        lock.unlock()

        let publish = {
            self.lastActivation = snapshot
            self.defaults.set(snapshot, forKey: self.userDefaultsKey)
        }
        if Thread.isMainThread {
            publish()
        } else {
            DispatchQueue.main.async(execute: publish)
        }
    }
}
