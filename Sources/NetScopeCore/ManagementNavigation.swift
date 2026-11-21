import Foundation

public struct ManagementAddressField {
    private var pageAddress: String
    private var draft: String?

    public init(_ address: String) { pageAddress = address }

    public var text: String { draft ?? pageAddress }

    public mutating func edit(_ text: String) { draft = text }

    public mutating func submit(_ address: String) {
        draft = nil
        pageAddress = address
    }

    public mutating func pageChanged(to address: String) { pageAddress = address }
}

/// The browser owns this state on the main actor. WebKit provides one identity per load.
@MainActor public final class ManagementNavigation<Navigation: AnyObject> {
    private let seen = NSHashTable<Navigation>(options: [.weakMemory, .objectPointerPersonality])
    private var current: Navigation?
    public private(set) var awaitingCommit = false

    public init() {}

    /// Record the return value of load/reload/history navigation before delegate events arrive.
    public func requested(_ navigation: Navigation) {
        guard !seen.contains(navigation) else { return }
        seen.add(navigation)
        current = navigation
        awaitingCommit = true
    }

    /// A page can start a load through a link, form, script or swipe gesture.
    public func started(_ navigation: Navigation?) -> Bool {
        guard let navigation else { return false }
        if current === navigation { return awaitingCommit }
        guard !seen.contains(navigation) else { return false }
        requested(navigation)
        return true
    }

    public func committed(_ navigation: Navigation?) -> Bool {
        guard let navigation, current === navigation else { return false }
        awaitingCommit = false
        return true
    }

    public func finished(_ navigation: Navigation?) -> Bool {
        guard committed(navigation) else { return false }
        current = nil
        return true
    }

    public func invalidate() {
        current = nil
        awaitingCommit = false
    }
}
