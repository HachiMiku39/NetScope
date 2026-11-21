import Foundation
import CoreWLAN

public struct WiFiScanResult: Sendable {
    public var networks: [WiFiNetwork]
    public var interface: String
    public var supportedBands: Set<WiFiBand>
    public var supportedChannels: [WiFiBand: [Int]]
}

public enum WiFiScanner {
    // CoreWLAN's scan blocks. Execute it on a dedicated queue, away from the main actor.
    private static let queue = DispatchQueue(label: "netscope.wifi.scan", qos: .userInitiated)
    public static func scan() async throws -> WiFiScanResult {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do { continuation.resume(returning: try blockingScan()) }
                catch { continuation.resume(throwing: error) }
            }
        }
    }

    static func connectedBSSID(on name: String) async -> String? {
        await withCheckedContinuation { continuation in
            queue.async {
                let interface = CWWiFiClient.shared().interface(withName: name)
                continuation.resume(returning: interface?.bssid())
            }
        }
    }

    private static func blockingScan() throws -> WiFiScanResult {
        let client = CWWiFiClient.shared()
        guard let interface = client.interfaces()?.first(where: { $0.powerOn() }) else {
            throw ScanError.unavailable("没有可用的 Wi-Fi 接口。请开启 Wi-Fi，并确认 Mac 配有无线网卡。")
        }
        let scanned = try interface.scanForNetworks(withName: nil, includeHidden: true)
        let connectedBSSID = interface.bssid()?.uppercased()
        var networks: [WiFiNetwork] = []
        for network in scanned {
            let ie = InformationElements(network.informationElementData)
            let channel = network.wlanChannel
            let band = WiFiBand.from(raw: channel?.channelBand.rawValue ?? 0, heSixGHz: ie.sixGHzPrimary != nil)
            let widths = [1: 20, 2: 40, 3: 80, 4: 160]
            let bssid = network.bssid?.uppercased()
            let country = network.countryCode?.trimmingCharacters(in: .whitespacesAndNewlines)
            let modes: [(Int, String)] = [(7, "802.11be"), (6, "802.11ax"), (5, "802.11ac"), (4, "802.11n"), (3, "802.11g"), (2, "802.11b"), (1, "802.11a")]
            let phy = ie.operation(for: band)?.source == "EHT Operation" ? "802.11be" : modes.first { CWPHYMode(rawValue: $0.0).map { network.supportsPHYMode($0) } ?? false }?.1 ?? "未知"
            let securityModes: [(Int, String)] = [(13, "WPA2/WPA3"), (11, "WPA3 Personal"), (12, "WPA3 Enterprise"), (15, "OWE Transition"), (14, "OWE"), (9, "WPA2 Enterprise"), (4, "WPA2 Personal"), (8, "WPA/WPA2 Enterprise"), (3, "WPA/WPA2"), (7, "WPA Enterprise"), (2, "WPA Personal"), (6, "Dynamic WEP"), (1, "WEP"), (0, "开放网络")]
            let security = securityModes.first { CWSecurity(rawValue: $0.0).map { network.supportsSecurity($0) } ?? false }?.1 ?? "未知"
            let advertisedPrimary = band == .six ? ie.sixGHzPrimary : ie.htPrimary
            let number = advertisedPrimary.flatMap { band.frequency(channel: $0) != nil ? $0 : nil } ?? channel?.channelNumber
            let operation = ie.operation(for: band)
            let width = operation.map(\.widthMHz) ?? channel.flatMap { widths[$0.channelWidth.rawValue] }
            let visibility = ie.ssidVisibility ?? (network.ssid == "" ? .hidden : network.ssid == nil ? .unavailable : .visible)
            networks.append(WiFiNetwork(id: bssid ?? UUID().uuidString, ssid: network.ssid ?? ie.advertisedSSID, bssid: bssid,
                band: band, channel: number.flatMap { $0 > 0 ? $0 : nil },
                widthMHz: width,
                rssi: (-130..<0).contains(network.rssiValue) ? network.rssiValue : nil,
                noise: (-130..<0).contains(network.noiseMeasurement) ? network.noiseMeasurement : nil,
                country: country.flatMap { $0.isEmpty ? nil : $0 } ?? ie.country,
                security: security, phy: phy, beaconMS: network.beaconInterval > 0 ? network.beaconInterval : nil,
                manufacturer: ie.manufacturer, model: ie.model, deviceName: ie.deviceName,
                connected: bssid != nil && bssid == connectedBSSID,
                spectrumSegments: operation?.segments(band: band, primary: number), ssidVisibility: visibility,
                channelUtilizationPercent: ie.channelUtilizationPercent, puncturingBitmap: operation?.puncturingBitmap,
                apReportedTransmitPowerDBm: ie.apReportedTransmitPowerDBm))
        }
        var bands = Set<WiFiBand>()
        var supportedChannels: [WiFiBand: [Int]] = [:]
        for channel in interface.supportedWLANChannels() ?? [] {
            let band = WiFiBand.from(raw: channel.channelBand.rawValue)
            bands.insert(band); supportedChannels[band, default: []].append(channel.channelNumber)
        }
        networks.sort { ($0.rssi ?? -150) > ($1.rssi ?? -150) }
        return WiFiScanResult(networks: networks, interface: interface.interfaceName ?? "Wi-Fi", supportedBands: bands,
            supportedChannels: supportedChannels.mapValues { Array(Set($0)).sorted() })
    }
}
