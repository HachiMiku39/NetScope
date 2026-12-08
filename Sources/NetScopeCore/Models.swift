import Foundation

public struct LANDevice: Identifiable, Codable, Hashable, Sendable {
    private static let portNames: [UInt16: String] = [
        22: "SSH", 23: "Telnet", 80: "HTTP", 443: "HTTPS", 445: "SMB", 548: "AFP", 3389: "RDP", 8080: "HTTP-alt"
    ]
    public var id: String { ip }
    public var ip: String
    public var hostname: String?
    public var mac: String?
    public var vendor: String?
    public var macSource: String?
    public var latency: Double?
    public var openPorts: [UInt16]
    public var evidence: [String]
    public var lastSeen: Date
    public init(ip: String, hostname: String? = nil, mac: String? = nil, vendor: String? = nil,
                latency: Double? = nil, openPorts: [UInt16] = [], evidence: [String] = [], lastSeen: Date = Date(), macSource: String? = nil) {
        self.ip = ip; self.hostname = hostname; self.mac = mac; self.vendor = vendor
        self.latency = latency; self.openPorts = openPorts; self.evidence = evidence; self.lastSeen = lastSeen
        self.macSource = macSource
    }
    public var serviceLabels: String {
        openPorts.map { port in
            let name = Self.portNames[port]
            return name.map { "\($0):\(port)" } ?? String(port)
        }.joined(separator: " · ")
    }
}

public enum WiFiBand: String, CaseIterable, Codable, Sendable, Identifiable {
    case two = "2.4 GHz", five = "5 GHz", six = "6 GHz", unknown = "Unknown"
    public var id: String { rawValue }
    public static func from(raw: Int, heSixGHz: Bool = false) -> Self {
        if heSixGHz { return .six }
        switch raw { case 1: return .two; case 2: return .five; case 3: return .six; default: return .unknown }
    }
    public func frequency(channel: Int) -> Int? {
        guard channel > 0 else { return nil }
        switch self {
        case .two: return channel == 14 ? 2484 : (1...13).contains(channel) ? 2407 + 5 * channel : nil
        case .five: return (1...196).contains(channel) ? (channel >= 182 ? 4000 : 5000) + 5 * channel : nil
        case .six: return channel == 2 ? 5935 : (1...233).contains(channel) ? 5950 + 5 * channel : nil
        case .unknown: return nil
        }
    }
}

public struct WiFiNetwork: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var ssid: String?
    public var bssid: String?
    public var vendor: String?
    public var band: WiFiBand
    public var channel: Int?
    public var widthMHz: Int?
    public var spectrumSegments: [SpectrumSegment]?
    public var ssidVisibility: SSIDVisibility?
    public var channelUtilizationPercent: Double?
    public var apReportedTransmitPowerDBm: Int?
    public var puncturingBitmap: Int?
    public var rssi: Int?
    public var noise: Int?
    public var country: String?
    public var security: String
    public var phy: String
    public var beaconMS: Int?
    public var manufacturer: String?
    public var model: String?
    public var deviceName: String?
    public var connected: Bool
    public var lastSeen: Date
    public var visibility: SSIDVisibility {
        ssidVisibility ?? (ssid == "" ? .hidden : ssid == nil ? .unavailable : .visible)
    }
    public var displayName: String {
        if let ssid, !ssid.isEmpty { return ssid }
        return visibility == .hidden ? T("Hidden SSID") : T("SSID unavailable")
    }
    public var widthLabel: String {
        if let widthMHz { return String(widthMHz) + " MHz" }
        if spectrumSegments?.count == 2, spectrumSegments?.allSatisfy({ $0.widthMHz == 80 }) == true { return "80+80 MHz" }
        return "Unknown"
    }
    public var effectiveSegments: [SpectrumSegment] {
        if let segments = spectrumSegments { return segments }
        if widthMHz == 20, let frequencyMHz { return [SpectrumSegment(centerMHz: Double(frequencyMHz), widthMHz: 20)] }
        return []
    }
    public var snr: Int? { if let rssi, let noise { return rssi - noise }; return nil }
    public var frequencyMHz: Int? { channel.flatMap { band.frequency(channel: $0) } }
    public init(id: String = UUID().uuidString, ssid: String?, bssid: String?, vendor: String? = nil,
                band: WiFiBand, channel: Int?, widthMHz: Int? = nil, rssi: Int?, noise: Int? = nil,
                country: String? = nil, security: String, phy: String, beaconMS: Int? = nil,
                manufacturer: String? = nil, model: String? = nil, deviceName: String? = nil,
                connected: Bool = false, lastSeen: Date = Date(), spectrumSegments: [SpectrumSegment]? = nil,
                ssidVisibility: SSIDVisibility? = nil, channelUtilizationPercent: Double? = nil, puncturingBitmap: Int? = nil,
                apReportedTransmitPowerDBm: Int? = nil) {
        self.id = id; self.ssid = ssid; self.bssid = bssid; self.vendor = vendor; self.band = band
        self.channel = channel; self.widthMHz = widthMHz; self.rssi = rssi; self.noise = noise
        self.country = country; self.security = security; self.phy = phy; self.beaconMS = beaconMS
        self.manufacturer = manufacturer; self.model = model; self.deviceName = deviceName
        self.connected = connected; self.lastSeen = lastSeen
        self.spectrumSegments = spectrumSegments; self.ssidVisibility = ssidVisibility
        self.channelUtilizationPercent = channelUtilizationPercent; self.puncturingBitmap = puncturingBitmap
        self.apReportedTransmitPowerDBm = apReportedTransmitPowerDBm
    }
}

public struct SignalSample: Identifiable, Sendable {
    public let id = UUID()
    public let time: Date
    public let rssi: Int
    public init(time: Date, rssi: Int) { self.time = time; self.rssi = rssi }
}
