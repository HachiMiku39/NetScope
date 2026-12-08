import Foundation

/// Permission decisions are independent of a location fix. Wi-Fi only needs authorization.
public enum LocationAuthorization: Sendable {
    case notDetermined, restricted, denied, authorized, unknown
}

public enum WiFiPermissionGate {
    public enum Intent: Hashable, Sendable {
        case permissionOnly, manualScan, automaticScan
    }

    public struct Request: Sendable {
        public enum Phase: Sendable {
            case checkingServices, waitingForForeground, prompting
        }

        public let id = UUID()
        public var phase: Phase = .checkingServices
        private var intents: Set<Intent>

        public init(_ intent: Intent) { intents = [intent] }
        public var isNeeded: Bool { !intents.isEmpty }
        public var wantsManualScan: Bool { intents.contains(.manualScan) }
        public var wantsAutomaticScan: Bool { intents.contains(.automaticScan) }
        public var wantsScan: Bool { wantsManualScan || wantsAutomaticScan }

        public mutating func add(_ intent: Intent) { intents.insert(intent) }
        public mutating func cancelAutomaticScan() { intents.remove(.automaticScan) }
        public mutating func cancelScans() {
            intents.remove(.manualScan)
            intents.remove(.automaticScan)
        }
    }

    public enum ScanCompletion: Equatable, Sendable {
        case publish, stopped, permissionLost
    }

    public static func completion(cancelled: Bool, authorization: LocationAuthorization,
                                  servicesEnabled: Bool) -> ScanCompletion {
        guard servicesEnabled, authorization == .authorized else { return .permissionLost }
        return cancelled ? .stopped : .publish
    }

    public enum Decision: Equatable, Sendable {
        case scan, requestAuthorization, activateApp, openSettings, servicesDisabled, wait, unsupported
    }
    public static func decision(authorization: LocationAuthorization, servicesEnabled: Bool,
                                appActive: Bool, requestInProgress: Bool) -> Decision {
        guard servicesEnabled else { return .servicesDisabled }
        switch authorization {
        case .authorized: return .scan
        case .denied, .restricted: return .openSettings
        case .unknown: return .unsupported
        case .notDetermined:
            if requestInProgress { return .wait }
            return appActive ? .requestAuthorization : .activateApp
        }
    }
}
