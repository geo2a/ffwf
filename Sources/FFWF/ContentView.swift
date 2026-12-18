import SwiftUI

struct ContentView: View {
    let hideWindow: () -> Void

    @ObservedObject private var windowManager = WindowManager.shared
    @ObservedObject private var searchHistory = SearchHistory.shared
    @ObservedObject private var searchSettings = SearchSettings.shared
    @ObservedObject var session: SearchSession
    let displayID: CGDirectDisplayID

    private var isInputWindow: Bool { session.focusedDisplayID == displayID }
    @FocusState private var isSearchFocused: Bool

    private var searchPrompt: String {
        var sources: [String] = []
        if searchSettings.includeChromeTabs || searchSettings.includeTerminalTabs {
            sources.append("tabs")
        }
        if searchSettings.includeSlack {
            sources.append("Slack")
        }
        if searchSettings.includeMessages {
            sources.append("Messages")
        }
        if sources.isEmpty {
            return "Search windows..."
        } else if sources.count == 1 {
            return "Search windows and \(sources[0])..."
        } else if sources.count == 2 {
            return "Search windows, \(sources[0]), and \(sources[1])..."
        } else {
            return "Search windows, \(sources.dropLast().joined(separator: ", ")), and \(sources.last!)..."
        }
    }

    private var searchAccessibilityHint: String {
        var parts = ["windows"]
        if searchSettings.includeChromeTabs || searchSettings.includeTerminalTabs {
            parts.append("tabs")
        }
        if searchSettings.includeSlack {
            parts.append("Slack workspaces, channels, direct messages")
        }
        if searchSettings.includeMessages {
            parts.append("Messages chats")
        }
        parts.append("and application names")
        return "Type to filter \(parts.joined(separator: ", "))"
    }

    var filteredItems: [ScoredWindow] {
        session.results
    }

    private var resultCountAnnouncement: String {
        let count = filteredItems.count
        if count == 0 {
            return "No results found"
        } else if count == 1 {
            return "1 result found"
        } else {
            return "\(count) results found"
        }
    }

    private var selectedAnnouncementToken: String {
        guard !session.isBringAllFocused,
              !filteredItems.isEmpty,
              session.selectedIndex < filteredItems.count else {
            return ""
        }

        return filteredItems[session.selectedIndex].id
    }

    private func announceSelectedItem() {
        guard isInputWindow, !session.isBringAllFocused, !filteredItems.isEmpty,
              session.selectedIndex < filteredItems.count else { return }

        let item = filteredItems[session.selectedIndex].window
        let title = item.title.isEmpty ? item.ownerName : item.title
        let announcement: String
        if item.isTab {
            let tabPrefix: String
            if let tabIndex = item.tabIndex {
                tabPrefix = "tab \(tabIndex)"
            } else {
                tabPrefix = "tab"
            }
            announcement = "\(tabPrefix) \(title), \(item.ownerName)"
        } else if item.isSlackItem {
            let prefix: String
            switch item.kind {
            case .slackWorkspace:
                prefix = "workspace"
            case .slackChannel:
                prefix = "channel"
            case .slackDM:
                prefix = "dm"
            case .window, .terminalTab, .chromeTab, .messagesChat:
                prefix = "item"
            }
            announcement = "\(prefix) \(title), Slack"
        } else if item.isMessagesItem {
            announcement = "message \(title), Messages"
        } else {
            let app = item.title.isEmpty ? "" : ", \(item.ownerName)"
            announcement = "\(title)\(app)"
        }

        // Post announcement directly to the application
        DispatchQueue.main.async {
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
                .announcement: announcement,
                .priority: NSAccessibilityPriorityLevel.high.rawValue
            ])
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Search field & actions
            HStack(spacing: 8) {
                TextField(searchPrompt, text: $session.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 18))
                    .padding(12)
                    .focused($isSearchFocused)
                    .accessibilityLabel(searchPrompt.replacingOccurrences(of: "...", with: ""))
                    .accessibilityHint(searchAccessibilityHint)
                    .accessibilityValue(session.searchQuery.isEmpty ? "Empty" : session.searchQuery)
                    .onSubmit {
                        if session.isBringAllFocused {
                            bringAllWindowsToFront()
                            return
                        }
                        let flags = NSEvent.modifierFlags
                        if flags.contains(.option) || flags.contains(.command) || flags.contains(.shift) {
                            bringAllWindowsToFront()
                            return
                        }
                        selectWindow()
                    }

                if !session.searchQuery.isEmpty && !filteredItems.isEmpty {
                    Button(action: {
                        bringAllWindowsToFront()
                    }) {
                        HStack(spacing: 4) {
                            Image(systemName: "square.3.layers.3d.down.right")
                                .font(.system(size: 11))
                            Text("Bring All to Front")
                                .font(.system(size: 11, weight: .medium))
                            Text(session.isBringAllFocused ? "↵" : "⌥↵")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(session.isBringAllFocused ? .white.opacity(0.9) : .secondary)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(session.isBringAllFocused ? Color.white.opacity(0.2) : Color.secondary.opacity(0.15))
                                .cornerRadius(3)
                        }
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .background(session.isBringAllFocused ? Color.accentColor : Color.clear)
                    .foregroundColor(session.isBringAllFocused ? .white : .primary)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(session.isBringAllFocused ? Color.accentColor : Color.secondary.opacity(0.3), lineWidth: session.isBringAllFocused ? 2 : 1)
                    )
                    .cornerRadius(6)
                    .help("Bring all matching windows to front (Tab to focus, ⌥↵, or ⌘↵)")
                    .padding(.trailing, 10)
                }
            }
            .background(Color(NSColor.controlBackgroundColor))

            Divider()

            // Results list
            ScrollViewReader { proxy in
                if windowManager.windows.isEmpty {
                    // Loading state
                    VStack(spacing: 16) {
                        ProgressView()
                            .scaleEffect(1.5)
                        Text("Loading windows...")
                            .font(.system(size: 14))
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(Array(filteredItems.enumerated()), id: \.element.id) { index, scoredWindow in
                            WindowRow(
                                window: scoredWindow.window,
                                isSelected: !session.isBringAllFocused && index == session.selectedIndex,
                                index: index + 1,
                                total: filteredItems.count
                            )
                            .contentShape(Rectangle())
                            .onTapGesture {
                                session.isBringAllFocused = false
                                session.selectedIndex = index
                                selectWindow()
                            }
                        }
                    }
                    .listStyle(.plain)
                    // List uses its minimum row height to estimate offscreen positions.
                    .environment(\.defaultMinListRowHeight, 54)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Result list")
                    .accessibilityHint("Use arrow keys to navigate, Enter to switch to the selected result, Escape to close")
                    .onChange(of: session.selectedIndex) { _, index in
                        guard filteredItems.indices.contains(index) else { return }
                        // With no anchor SwiftUI scrolls only enough to reveal the row.
                        proxy.scrollTo(filteredItems[index].id)
                    }
                    .onChange(of: selectedAnnouncementToken) { oldValue, newValue in
                        guard !newValue.isEmpty, oldValue != newValue else { return }
                        announceSelectedItem()
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Search results")
            .accessibilityValue(resultCountAnnouncement)
        }
        .frame(width: 600, height: 400)
        .onAppear {
            isSearchFocused = isInputWindow
        }
        .onChange(of: isInputWindow) { _, isInputWindow in
            isSearchFocused = isInputWindow
        }
        .onKeyPress(.tab) {
            let flags = NSEvent.modifierFlags
            if flags.contains(.shift) {
                // Shift+Tab: move backward
                if session.isBringAllFocused {
                    session.isBringAllFocused = false
                    isSearchFocused = true
                    return .handled
                } else if !session.searchQuery.isEmpty && !filteredItems.isEmpty {
                    session.isBringAllFocused = true
                    return .handled
                }
            } else {
                // Tab: move forward to "Bring All to Front" before list
                if !session.isBringAllFocused && !session.searchQuery.isEmpty && !filteredItems.isEmpty {
                    session.isBringAllFocused = true
                    return .handled
                } else if session.isBringAllFocused {
                    session.isBringAllFocused = false
                    session.selectedIndex = 0
                    return .handled
                } else if let completion = searchHistory.autocomplete(for: session.searchQuery) {
                    session.searchQuery = completion
                    return .handled
                }
            }
            return .handled
        }
        .onKeyPress(.upArrow) {
            if session.isBringAllFocused {
                session.isBringAllFocused = false
                isSearchFocused = true
                return .handled
            }
            if !filteredItems.isEmpty {
                if session.selectedIndex > 0 {
                    session.moveSelection(by: -1)
                } else if !session.searchQuery.isEmpty {
                    session.isBringAllFocused = true
                }
            }
            return .handled
        }
        .onKeyPress(.downArrow) {
            // Down arrow goes directly into the list, bypassing the button
            if session.isBringAllFocused {
                session.isBringAllFocused = false
                session.selectedIndex = 0
                return .handled
            }
            session.moveSelection(by: 1)
            return .handled
        }
        .onKeyPress(.return) {
            if session.isBringAllFocused {
                bringAllWindowsToFront()
                return .handled
            }
            let flags = NSEvent.modifierFlags
            if flags.contains(.option) || flags.contains(.command) || flags.contains(.shift) {
                bringAllWindowsToFront()
                return .handled
            }
            return .ignored
        }
        .onKeyPress(.space) {
            if session.isBringAllFocused {
                bringAllWindowsToFront()
                return .handled
            }
            return .ignored
        }
        .onKeyPress(.escape) {
            hideWindow()
            return .handled
        }
    }

    private func selectWindow() {
        guard !filteredItems.isEmpty, session.selectedIndex < filteredItems.count else { return }
        let window = filteredItems[session.selectedIndex].window

        // Save search to history if not empty
        if !session.searchQuery.isEmpty {
            searchHistory.addSearch(session.searchQuery)
        }

        windowManager.activateWindow(window)
        hideWindow()
    }

    private func bringAllWindowsToFront() {
        let windowsToActivate = filteredItems.map(\.window)
        guard !windowsToActivate.isEmpty else { return }

        // Save search to history if not empty
        if !session.searchQuery.isEmpty {
            searchHistory.addSearch(session.searchQuery)
        }

        let count = windowsToActivate.count
        DispatchQueue.main.async {
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
                .announcement: "Bringing \(count) window\(count == 1 ? "" : "s") to front",
                .priority: NSAccessibilityPriorityLevel.high.rawValue
            ])
        }

        windowManager.activateAllWindows(windowsToActivate)
        hideWindow()
    }
}

struct WindowRow: View {
    let window: WindowInfo
    let isSelected: Bool
    let index: Int
    let total: Int

    var accessibilityDescription: String {
        let title = window.title.isEmpty ? window.ownerName : window.title
        let app = window.title.isEmpty ? "" : ", \(window.ownerName)"
        let role: String
        switch window.kind {
        case .terminalTab, .chromeTab:
            role = "Tab"
        case .slackWorkspace:
            role = "Workspace"
        case .slackChannel:
            role = "Channel"
        case .slackDM:
            role = "Direct message"
        case .messagesChat:
            role = "Message"
        case .window:
            role = "Window"
        }
        let position = "\(role) \(index) of \(total)"
        let state = isSelected ? ", selected" : ""
        if window.isTab {
            let tabPrefix: String
            if let tabIndex = window.tabIndex {
                tabPrefix = "tab \(tabIndex)"
            } else {
                tabPrefix = "tab"
            }
            let subtitle = window.subtitle.map { ", \($0)" } ?? ""
            return "\(tabPrefix) \(title)\(subtitle)\(app). \(position)\(state)"
        }
        if window.isSlackItem {
            let prefix: String
            switch window.kind {
            case .slackWorkspace:
                prefix = "workspace"
            case .slackChannel:
                prefix = "channel"
            case .slackDM:
                prefix = "dm"
            case .window, .terminalTab, .chromeTab, .messagesChat:
                prefix = "item"
            }
            let subtitle = window.subtitle.map { ", \($0)" } ?? ""
            return "\(prefix) \(title)\(subtitle), Slack. \(position)\(state)"
        }
        if window.isMessagesItem {
            let subtitle = window.subtitle.map { ", \($0)" } ?? ""
            return "message \(title)\(subtitle), Messages. \(position)\(state)"
        }
        return "\(title)\(app). \(position)\(state)"
    }

    var body: some View {
        HStack(spacing: 12) {
            // App icon (cached)
            if let icon = window.icon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 32, height: 32)
                    .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    if let badgeText = rowBadgeText {
                        Text(badgeText)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.accentColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.12))
                            .clipShape(Capsule())
                    }

                    Text(window.title.isEmpty ? window.ownerName : window.title)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.primary)
                }

                if let subtitle = window.subtitle {
                    Text("\(subtitle) · \(window.ownerName)")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                } else if !window.title.isEmpty {
                    Text(window.ownerName)
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
            }

            Spacer()
        }
        .lineLimit(1)
        .help(window.displayName)
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .background(isSelected ? Color.accentColor.opacity(0.3) : Color.clear)
        .cornerRadius(4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityDescription)
        .accessibilityHint(accessibilityHintText)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : [.isButton])
    }

    private var rowBadgeText: String? {
        if window.isTab {
            return "TAB"
        }

        if let slackBadge = window.slackBadgeText {
            return slackBadge
        }

        return window.messagesBadgeText
    }

    private var accessibilityHintText: String {
        switch window.kind {
        case .terminalTab, .chromeTab:
            return "Press Enter to switch to this tab"
        case .slackWorkspace:
            return "Press Enter to switch to this Slack workspace"
        case .slackChannel:
            return "Press Enter to open this Slack channel"
        case .slackDM:
            return "Press Enter to open this Slack direct message"
        case .messagesChat:
            return "Press Enter to open this Messages chat"
        case .window:
            return "Press Enter to switch to this window"
        }
    }
}
