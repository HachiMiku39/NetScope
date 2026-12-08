public enum WiFiRefreshInterval: Int, CaseIterable, Sendable {
    case fast = 10
    case balanced = 30
    case relaxed = 60

    public func whileVisible(enabled: Bool, onWirelessPage: Bool, appActive: Bool,
                             windowVisible: @autoclosure () -> Bool, demo: Bool) -> Self? {
        enabled && onWirelessPage && appActive && !demo && windowVisible() ? self : nil
    }
}
