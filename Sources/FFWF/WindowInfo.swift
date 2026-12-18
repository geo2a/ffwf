import Foundation
import AppKit

enum WindowKind: Hashable {
    case window
    case terminalTab(windowTitle: String, tabTitle: String, tabIndex: Int)
    case chromeTab(windowTitle: String, tabTitle: String, tabIndex: Int)
    case slackWorkspace(name: String)
    case slackChannel(workspace: String, name: String)
    case slackDM(workspace: String, name: String)
    case messagesChat(chatID: String, handle: String, serviceType: String)
}

struct WindowInfo: Identifiable, Hashable {
    let id: Int
    let title: String
    let ownerName: String
    let processID: pid_t
    /// WindowServer ID, or zero for targets without a native window.
    let windowNumber: Int
    let accessibilityWindowID: CFHashCode?
    let kind: WindowKind
    let otherDesktop: String?
    let subtitle: String?
    let detailText: String
    let icon: NSImage? // Cache the icon

    // Pre-lowercased for faster fuzzy matching
    let titleLower: String
    let ownerNameLower: String
    let subtitleLower: String
    let detailTextLower: String

    init(
        id: Int,
        title: String,
        ownerName: String,
        processID: pid_t,
        windowNumber: Int,
        accessibilityWindowID: CFHashCode? = nil,
        kind: WindowKind = .window,
        otherDesktop: String? = nil,
        subtitle: String? = nil,
        detailText: String = "",
        icon: NSImage?
    ) {
        self.id = id
        self.title = title
        self.ownerName = ownerName
        self.processID = processID
        self.windowNumber = windowNumber
        self.accessibilityWindowID = accessibilityWindowID
        self.kind = kind
        self.otherDesktop = otherDesktop
        self.subtitle = subtitle ?? otherDesktop.map {
            title.isEmpty ? "\($0) · Window \(windowNumber)" : $0
        }
        self.detailText = detailText
        self.icon = icon
        self.titleLower = title.lowercased()
        self.ownerNameLower = ownerName.lowercased()
        self.subtitleLower = self.subtitle?.lowercased() ?? ""
        self.detailTextLower = detailText.lowercased()
    }

    // Custom Hashable implementation since NSImage isn't Hashable
    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(title)
        hasher.combine(ownerName)
        hasher.combine(processID)
        hasher.combine(windowNumber)
        hasher.combine(accessibilityWindowID)
        hasher.combine(kind)
        hasher.combine(otherDesktop)
        hasher.combine(subtitle)
        hasher.combine(detailText)
    }

    static func == (lhs: WindowInfo, rhs: WindowInfo) -> Bool {
        lhs.id == rhs.id &&
        lhs.title == rhs.title &&
        lhs.ownerName == rhs.ownerName &&
        lhs.processID == rhs.processID &&
        lhs.windowNumber == rhs.windowNumber &&
        lhs.accessibilityWindowID == rhs.accessibilityWindowID &&
        lhs.kind == rhs.kind &&
        lhs.otherDesktop == rhs.otherDesktop &&
        lhs.subtitle == rhs.subtitle &&
        lhs.detailText == rhs.detailText
    }

    /// Stable identity across refreshes (ids are reassigned every refresh), used for recency tracking.
    var recencyKey: String {
        guard let accessibilityWindowID else {
            if windowNumber != 0 { return "\(legacyRecencyKey)|\(processID)|cg\(windowNumber)" }
            return legacyRecencyKey
        }
        return "\(legacyRecencyKey)|\(processID)|\(accessibilityWindowID)"
    }

    var legacyRecencyKey: String {
        let kindPart: String
        switch kind {
        case .window:
            kindPart = "window"
        case let .terminalTab(windowTitle, tabTitle, _):
            kindPart = "terminalTab|\(windowTitle)|\(tabTitle)"
        case let .chromeTab(windowTitle, tabTitle, _):
            kindPart = "chromeTab|\(windowTitle)|\(tabTitle)"
        case let .slackWorkspace(name):
            kindPart = "slackWorkspace|\(name)"
        case let .slackChannel(workspace, name):
            kindPart = "slackChannel|\(workspace)|\(name)"
        case let .slackDM(workspace, name):
            kindPart = "slackDM|\(workspace)|\(name)"
        case let .messagesChat(chatID, _, _):
            kindPart = "messagesChat|\(chatID)"
        }
        return "\(ownerName)|\(kindPart)|\(title)"
    }

    /// Match normal macOS focus events to the corresponding window or active tab.
    var focusRecencyKey: String? {
        switch kind {
        case .window:
            return Self.focusKey(ownerName: ownerName, title: title, processID: processID, windowID: accessibilityWindowID)
        case let .terminalTab(_, tabTitle, _), let .chromeTab(_, tabTitle, _):
            return Self.focusKey(ownerName: ownerName, title: tabTitle, processID: processID, windowID: accessibilityWindowID)
        case .slackWorkspace, .slackChannel, .slackDM, .messagesChat:
            return nil
        }
    }

    static func focusKey(ownerName: String, title: String, processID: pid_t? = nil, windowID: CFHashCode? = nil) -> String {
        let suffix = " - " + ownerName
        let normalized = title.hasSuffix(suffix) ? String(title.dropLast(suffix.count)) : title
        let identity = windowID.map { "|\(processID ?? 0)|\($0)" } ?? ""
        return "focus|\(ownerName)|\(normalized)\(identity)"
    }

    var displayName: String {
        if title.isEmpty {
            return ownerName
        }
        return "\(ownerName): \(title)"
    }

    var isTab: Bool {
        switch kind {
        case .terminalTab, .chromeTab:
            return true
        case .window, .slackWorkspace, .slackChannel, .slackDM, .messagesChat:
            return false
        }
    }

    var isSlackItem: Bool {
        switch kind {
        case .slackWorkspace, .slackChannel, .slackDM:
            return true
        case .window, .terminalTab, .chromeTab, .messagesChat:
            return false
        }
    }

    var isMessagesItem: Bool {
        if case .messagesChat = kind {
            return true
        }
        return false
    }

    var slackBadgeText: String? {
        switch kind {
        case .slackWorkspace:
            return "WORKSPACE"
        case .slackChannel:
            return "CHAN"
        case .slackDM:
            return "DM"
        case .window, .terminalTab, .chromeTab, .messagesChat:
            return nil
        }
    }

    var messagesBadgeText: String? {
        if case .messagesChat = kind {
            return "MSG"
        }
        return nil
    }

    var isTerminalTab: Bool {
        if case .terminalTab = kind {
            return true
        }
        return false
    }

    var isChromeTab: Bool {
        if case .chromeTab = kind {
            return true
        }
        return false
    }

    var terminalTabIndex: Int? {
        if case .terminalTab(_, _, let tabIndex) = kind {
            return tabIndex
        }
        return nil
    }

    var tabIndex: Int? {
        switch kind {
        case .terminalTab(_, _, let tabIndex), .chromeTab(_, _, let tabIndex):
            return tabIndex
        case .window, .slackWorkspace, .slackChannel, .slackDM, .messagesChat:
            return nil
        }
    }
}

struct ScoredWindow: Identifiable {
    let window: WindowInfo
    let score: Int

    // Enumeration numbers change with the order in which applications reply.
    // Keep the same row when a window's title or a tab's parent title changes.
    var targetKey: String {
        if window.windowNumber != 0 {
            return "cg|\(window.processID)|\(window.windowNumber)|\(window.tabIndex ?? 0)"
        }
        if let windowID = window.accessibilityWindowID {
            return "ax|\(window.processID)|\(windowID)|\(window.tabIndex ?? 0)"
        }
        return "target|\(window.recencyKey)"
    }

    // Integrations can report more than one entry with the same name.
    var occurrence = 0
    var id: String { "\(targetKey)|\(occurrence)" }
}
