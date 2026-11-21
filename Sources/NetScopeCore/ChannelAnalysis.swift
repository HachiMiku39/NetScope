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
        let values = Set(channels(for: band) + observed + (supported ?? []))
        return values.compactMap { channel in
            band.frequency(channel: channel).map { frequency in
                ChannelSlot(channel: channel, frequencyMHz: frequency,
                    coordinate: coordinate(frequencyMHz: Double(frequency), band: band),
                    available: supported.map { $0.contains(channel) })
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
    public static func bins(networks: [WiFiNetwork], band: WiFiBand, supported: [Int]? = nil, observed: [Int] = []) -> [ChannelBin] {
        let items = networks.filter { $0.band == band }
        return ChannelPlan.slots(band: band, observed: items.compactMap(\.channel) + observed, supported: supported).map { slot in
            let primary = items.filter { $0.channel == slot.channel }
            let overlapping = items.filter { network in
                let segments = network.effectiveSegments
                // Unknown width/center contributes only to its known primary channel.
                if segments.isEmpty { return network.channel == slot.channel }
                return segments.contains { min($0.upperMHz, Double(slot.frequencyMHz) + 10)
                    - max($0.lowerMHz, Double(slot.frequencyMHz) - 10) > 0.01 }
            }
            let widths = Dictionary(grouping: overlapping, by: \.widthLabel).mapValues(\.count)
            return ChannelBin(slot: slot, primaryCount: primary.count, overlappingCount: overlapping.count,
                strongestRSSI: primary.compactMap(\.rssi).max(),
                reportedUtilization: primary.compactMap(\.channelUtilizationPercent).max(), widths: widths)
        }
    }
    /// A nominal RSSI/bandwidth envelope. These samples are not measured spectral power density.
    public static func spectrum(networks: [WiFiNetwork], band: WiFiBand, floor: Double = -110) -> [SpectrumPoint] {
        networks.filter { $0.band == band }.flatMap { network -> [SpectrumPoint] in
            guard let rssi = network.rssi else { return [] }
            return network.effectiveSegments.enumerated().flatMap { index, segment -> [SpectrumPoint] in
                let series = network.id + ":" + String(index)
                let edge = min(3, Double(segment.widthMHz) / 8)
                let frequencies = [segment.lowerMHz, segment.lowerMHz + edge, segment.centerMHz,
                    segment.upperMHz - edge, segment.upperMHz]
                return frequencies.enumerated().map { point, frequency in
                    SpectrumPoint(id: series + ":" + String(point), networkID: network.id, seriesID: series,
                        coordinate: ChannelPlan.coordinate(frequencyMHz: frequency, band: band),
                        rssi: point == 0 || point == 4 ? floor : Double(rssi))
                }
            }
        }
    }
}
