import Foundation

public struct SpectrumSegment: Codable, Hashable, Sendable {
    public let centerMHz: Double
    public let widthMHz: Int
    public init(centerMHz: Double, widthMHz: Int) { self.centerMHz = centerMHz; self.widthMHz = widthMHz }
    public var lowerMHz: Double { centerMHz - Double(widthMHz) / 2 }
    public var upperMHz: Double { centerMHz + Double(widthMHz) / 2 }
}

public enum SSIDVisibility: String, Codable, Sendable { case visible, hidden, unavailable }

public struct ChannelSlot: Identifiable, Hashable, Sendable {
    public var id: Int { channel }
    public let channel: Int
    public let frequencyMHz: Int
    public let coordinate: Double
    public let available: Bool?
}

public enum ChannelPlan {
    /// A cross-region display plan, not a claim that every channel is legal or supported locally.
    public static func channels(for band: WiFiBand) -> [Int] {
        switch band {
        case .two: return Array(1...14)
        case .five: return [34, 36, 38, 40, 42, 44, 46, 48, 52, 56, 60, 64]
            + Array(stride(from: 100, through: 144, by: 4)) + Array(stride(from: 149, through: 177, by: 4))
        case .six: return [2] + Array(stride(from: 1, through: 233, by: 4))
        case .unknown: return []
        }
    }
    public static func coordinate(frequencyMHz: Double, band: WiFiBand) -> Double {
        switch band { case .two: return (frequencyMHz - 2407) / 5; case .five: return (frequencyMHz - 5000) / 5;
        case .six: return (frequencyMHz - 5950) / 5; case .unknown: return frequencyMHz }
    }
    public static func slots(band: WiFiBand, observed: [Int] = [], supported: [Int]? = nil) -> [ChannelSlot] {
        let supportedChannels = supported.map { Set($0) }
        let values = Set(channels(for: band) + observed + (supported ?? []))
        return values.compactMap { channel in
            band.frequency(channel: channel).map { frequency in
                ChannelSlot(channel: channel, frequencyMHz: frequency,
                    coordinate: coordinate(frequencyMHz: Double(frequency), band: band),
                    available: supportedChannels.map { $0.contains(channel) })
            }
        }.sorted { $0.frequencyMHz < $1.frequencyMHz }
    }
}

public struct ChannelBin: Identifiable, Sendable {
    public var id: Int { slot.channel }
    public let slot: ChannelSlot
    public let primaryCount: Int
    public let overlappingCount: Int
    public let strongestRSSI: Int?
    public let reportedUtilization: Double?
    public let widths: [String: Int]
}

public struct SpectrumPoint: Identifiable, Sendable {
    public let id: String
    public let networkID: String
    public let seriesID: String
    public let coordinate: Double
    public let rssi: Double
}

public enum ChannelAnalysis {
    public struct ChartData: Sendable {
        public let bins: [ChannelBin]
        public let points: [SpectrumPoint]
        public let legendNetworks: [WiFiNetwork]
        public let networkCount: Int
        public let missingGeometryCount: Int
        public let signalDomain: ClosedRange<Double>
    }

    /// Derives all views of one band's scan. A width filter limits the AP data, while the axis keeps
    /// every standard, driver-supported or observed channel in the band.
    public static func chartData(networks: [WiFiNetwork], band: WiFiBand, width: String? = nil,
                                 supported: [Int]? = nil) -> ChartData {
        var observed = Set<Int>()
        var items: [PreparedNetwork] = []
        var weakest = -105.0
        var strongest = -25.0
        for network in networks where network.band == band {
            if let channel = network.channel { observed.insert(channel) }
            let label = network.widthLabel
            guard width == nil || width == label else { continue }
            items.append(PreparedNetwork(network, width: label))
            if let rssi = network.rssi {
                weakest = min(weakest, Double(rssi))
                strongest = max(strongest, Double(rssi))
            }
        }
        let floor = weakest - 5
        var points: [SpectrumPoint] = []
        var legend: [WiFiNetwork] = []
        var missingGeometryCount = 0
        for item in items {
            if item.segments.isEmpty {
                missingGeometryCount += 1
            } else if let rssi = item.network.rssi {
                legend.append(item.network)
                appendSpectrum(networkID: item.network.id, segments: item.segments, rssi: rssi, band: band, floor: floor, to: &points)
            }
        }
        let slots = ChannelPlan.slots(band: band, observed: Array(observed), supported: supported)
        return ChartData(bins: bins(items: items, slots: slots), points: points, legendNetworks: legend,
                         networkCount: items.count, missingGeometryCount: missingGeometryCount,
                         signalDomain: floor...(strongest + 5))
    }

    public static func bins(networks: [WiFiNetwork], band: WiFiBand, supported: [Int]? = nil, observed: [Int] = []) -> [ChannelBin] {
        let items = networks.filter { $0.band == band }.map { PreparedNetwork($0, width: $0.widthLabel) }
        let slots = ChannelPlan.slots(band: band, observed: observed + items.compactMap { $0.network.channel }, supported: supported)
        return bins(items: items, slots: slots)
    }

    private struct PreparedNetwork {
        let network: WiFiNetwork
        let segments: [SpectrumSegment]
        let width: String

        init(_ network: WiFiNetwork, width: String) {
            self.network = network
            segments = network.effectiveSegments
            self.width = width
        }
    }

    private struct BinCounts {
        var primary = 0
        var overlapping = 0
        var strongestRSSI: Int?
        var reportedUtilization: Double?
        var widths: [String: Int] = [:]
        private var lastNetwork: Int?

        mutating func addPrimary(_ network: WiFiNetwork) {
            primary += 1
            if let rssi = network.rssi, strongestRSSI.map({ rssi > $0 }) ?? true { strongestRSSI = rssi }
            if let load = network.channelUtilizationPercent, reportedUtilization.map({ load > $0 }) ?? true { reportedUtilization = load }
        }

        mutating func addCoverage(width: String, networkIndex: Int) {
            guard networkIndex != lastNetwork else { return }
            lastNetwork = networkIndex
            overlapping += 1
            widths[width, default: 0] += 1
        }
    }

    private static func bins(items: [PreparedNetwork], slots: [ChannelSlot]) -> [ChannelBin] {
        let indexByChannel = Dictionary(uniqueKeysWithValues: slots.enumerated().map { ($1.channel, $0) })
        let frequencies = slots.map { Double($0.frequencyMHz) }
        var counts = [BinCounts](repeating: BinCounts(), count: slots.count)
        for (networkIndex, item) in items.enumerated() {
            if let channel = item.network.channel, let index = indexByChannel[channel] {
                counts[index].addPrimary(item.network)
                // Without width/center information, only the known primary channel contributes coverage.
                if item.segments.isEmpty { counts[index].addCoverage(width: item.width, networkIndex: networkIndex) }
            }
            for segment in item.segments {
                let lower = segment.lowerMHz
                let upper = segment.upperMHz
                var index = firstSlot(overlappingLowerEdge: lower, frequencies: frequencies)
                while index < frequencies.count, frequencies[index] - 10 < upper {
                    let frequency = frequencies[index]
                    if min(upper, frequency + 10) - max(lower, frequency - 10) > 0.01 {
                        counts[index].addCoverage(width: item.width, networkIndex: networkIndex)
                    }
                    index += 1
                }
            }
        }
        return zip(slots, counts).map { slot, count in
            ChannelBin(slot: slot, primaryCount: count.primary, overlappingCount: count.overlapping,
                       strongestRSSI: count.strongestRSSI, reportedUtilization: count.reportedUtilization, widths: count.widths)
        }
    }

    private static func firstSlot(overlappingLowerEdge edge: Double, frequencies: [Double]) -> Int {
        var start = 0
        var end = frequencies.count
        while start < end {
            let middle = start + (end - start) / 2
            if frequencies[middle] + 10 <= edge { start = middle + 1 }
            else { end = middle }
        }
        return start
    }

    /// A nominal RSSI/bandwidth envelope. These samples are not measured spectral power density.
    public static func spectrum(networks: [WiFiNetwork], band: WiFiBand, floor: Double = -110) -> [SpectrumPoint] {
        var points: [SpectrumPoint] = []
        for network in networks where network.band == band {
            guard let rssi = network.rssi else { continue }
            appendSpectrum(networkID: network.id, segments: network.effectiveSegments, rssi: rssi, band: band, floor: floor, to: &points)
        }
        return points
    }

    private static func appendSpectrum(networkID: String, segments: [SpectrumSegment], rssi: Int,
                                       band: WiFiBand, floor: Double, to points: inout [SpectrumPoint]) {
        for (index, segment) in segments.enumerated() {
            let series = networkID + ":" + String(index)
            let edge = min(3, Double(segment.widthMHz) / 8)
            let frequencies = [segment.lowerMHz, segment.lowerMHz + edge, segment.centerMHz,
                segment.upperMHz - edge, segment.upperMHz]
            for (point, frequency) in frequencies.enumerated() {
                points.append(SpectrumPoint(id: series + ":" + String(point), networkID: networkID, seriesID: series,
                    coordinate: ChannelPlan.coordinate(frequencyMHz: frequency, band: band),
                    rssi: point == 0 || point == 4 ? floor : Double(rssi)))
            }
        }
    }
}
