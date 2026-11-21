public struct APConfirmations {
    private var knownMACs: Set<String> = []
    private var unresolvedIPs: Set<String> = []

    public init() {}

    public func contains(_ device: LANDevice) -> Bool {
        unresolvedIPs.contains(device.ip) || Self.mac(of: device).map(knownMACs.contains) == true
    }

    public mutating func toggle(_ device: LANDevice) {
        let mac = Self.mac(of: device)
        if contains(device) {
            unresolvedIPs.remove(device.ip)
            if let mac { knownMACs.remove(mac) }
        } else if let mac {
            knownMACs.insert(mac)
        } else {
            unresolvedIPs.insert(device.ip)
        }
    }

    /// Promote an IP-only confirmation when the same scan result learns a MAC.
    public mutating func reconcile(_ devices: [LANDevice]) {
        for device in devices {
            if let mac = Self.mac(of: device), unresolvedIPs.remove(device.ip) != nil {
                knownMACs.insert(mac)
            }
        }
    }

    public mutating func beginScan() {
        // A new scan may give a different device the same address.
        unresolvedIPs.removeAll()
    }

    private static func mac(of device: LANDevice) -> String? {
        device.mac.flatMap(MACMappings.unicastMAC)
    }
}
