import Foundation

public struct OperatingChannel: Sendable {
    public let widthMHz: Int?
    public let centers: [Int]
    public let puncturingBitmap: Int?
    public let source: String
    public func segments(band: WiFiBand, primary: Int?) -> [SpectrumSegment]? {
        guard let primary, let primaryFrequency = band.frequency(channel: primary),
              !centers.isEmpty, widthMHz != 320 || band == .six else { return nil }
        let width = widthMHz ?? 80
        let limits: ClosedRange<Double>
        switch band { case .two: limits = 2400...2500; case .five: limits = 4900...5925;
        case .six: limits = 5925...7125; case .unknown: return nil }
        var result: [SpectrumSegment] = []
        for center in centers {
            guard let frequency = band.frequency(channel: center) else { return nil }
            let nominal = SpectrumSegment(centerMHz: Double(frequency), widthMHz: width)
            guard nominal.lowerMHz >= limits.lowerBound, nominal.upperMHz <= limits.upperBound else { return nil }
            if let bitmap = puncturingBitmap, width >= 80 {
                let count = width / 20
                guard bitmap & ~((1 << count) - 1) == 0 else { return nil }
                var index = 0
                while index < count {
                    if bitmap & (1 << index) != 0 { index += 1; continue }
                    let start = index
                    while index < count, bitmap & (1 << index) == 0 { index += 1 }
                    let activeWidth = (index - start) * 20
                    result.append(SpectrumSegment(centerMHz: nominal.lowerMHz + Double(start * 20) + Double(activeWidth) / 2,
                        widthMHz: activeWidth))
                }
            } else { result.append(nominal) }
        }
        guard result.contains(where: { Double(primaryFrequency) - 10 >= $0.lowerMHz - 0.01
            && Double(primaryFrequency) + 10 <= $0.upperMHz + 0.01 }) else { return nil }
        return result
    }
}

/// Bounded TLV parsing. No private frameworks; never guess the band from a channel number.
public struct InformationElements: Sendable {
    public var country: String?
    public var manufacturer: String?
    public var model: String?
    public var deviceName: String?
    public var sixGHzPrimary: Int?
    public var sixGHzWidth: Int?
    public var htPrimary: Int?
    public var advertisedSSID: String?
    public var ssidVisibility: SSIDVisibility?
    public var channelUtilizationPercent: Double?
    /// Signed dBm from the AP's TPC Report, for the management frame carrying it.
    /// Country, Power Constraint and Transmit Power Envelope specify limits instead.
    public var apReportedTransmitPowerDBm: Int?
    private var htOperation: OperatingChannel?
    private var vhtOperation: OperatingChannel?
    private var heOperation: OperatingChannel?
    private var ehtOperation: OperatingChannel?
    public func operation(for band: WiFiBand) -> OperatingChannel? {
        if let ehtOperation, ehtOperation.widthMHz != 320 || band == .six { return ehtOperation }
        if band == .six { return heOperation }
        return vhtOperation ?? htOperation
    }
    public init(_ data: Data?) {
        guard let data else { return }
        let bytes = [UInt8](data)
        var offset = 0
        var wps: [UInt8] = []
        while offset + 2 <= bytes.count {
            let tag = bytes[offset]; let length = Int(bytes[offset + 1]); offset += 2
            guard offset + length <= bytes.count else { break }
            let payload = Array(bytes[offset..<(offset + length)]); offset += length
            if tag == 0, payload.count <= 32 {
                if payload.isEmpty || payload.allSatisfy({ $0 == 0 }) { ssidVisibility = .hidden }
                else if let name = String(bytes: payload, encoding: .utf8) { advertisedSSID = name; ssidVisibility = .visible }
            }
            if tag == 11, payload.count >= 5 { channelUtilizationPercent = Double(payload[2]) / 255 * 100 }
            if tag == 35, payload.count == 2 {
                apReportedTransmitPowerDBm = Int(Int8(bitPattern: payload[0]))
            }
            if tag == 61, payload.count >= 22, payload[0] > 0 {
                htPrimary = Int(payload[0])
                let secondary = payload[1] & 3
                if payload[1] & 4 != 0, secondary == 1 || secondary == 3 {
                    let center = Int(payload[0]) + (secondary == 1 ? 2 : -2)
                    if center > 0 { htOperation = OperatingChannel(widthMHz: 40, centers: [center], puncturingBitmap: nil, source: "HT Operation") }
                } else { htOperation = OperatingChannel(widthMHz: 20, centers: [Int(payload[0])], puncturingBitmap: nil, source: "HT Operation") }
            }
            if tag == 192, payload.count >= 5, payload[1] > 0 {
                let a = Int(payload[1]), b = Int(payload[2])
                switch payload[0] {
                case 1:
                    if b == 0 { vhtOperation = OperatingChannel(widthMHz: 80, centers: [a], puncturingBitmap: nil, source: "VHT Operation") }
                    else if abs(a - b) == 8 { vhtOperation = OperatingChannel(widthMHz: 160, centers: [b], puncturingBitmap: nil, source: "VHT Operation") }
                    else if abs(a - b) > 16 { vhtOperation = OperatingChannel(widthMHz: nil, centers: [a, b], puncturingBitmap: nil, source: "VHT Operation") }
                case 2: vhtOperation = OperatingChannel(widthMHz: 160, centers: [a], puncturingBitmap: nil, source: "VHT Operation")
                case 3: if b > 0, abs(a - b) > 16 { vhtOperation = OperatingChannel(widthMHz: nil, centers: [a, b], puncturingBitmap: nil, source: "VHT Operation") }
                default: break
                }
            }
            // EHT Operation: extension 106, params + four MCS/NSS bytes + optional operation info.
            if tag == 255, payload.count >= 9, payload[0] == 106, payload[1] & 1 != 0 {
                let widths = [20, 40, 80, 160, 320], code = Int(payload[6] & 7)
                let bitmapPresent = payload[1] & 2 != 0
                if code < widths.count, !bitmapPresent || payload.count >= 11 {
                    let center = Int(payload[code >= 3 ? 8 : 7])
                    if center > 0 {
                        let bitmap = bitmapPresent ? Int(payload[9]) | Int(payload[10]) << 8 : nil
                        ehtOperation = OperatingChannel(widthMHz: widths[code], centers: [center], puncturingBitmap: bitmap, source: "EHT Operation")
                    }
                }
            }
            if tag == 7, payload.count >= 3 {
                let letters = payload.prefix(2)
                if letters.allSatisfy({ (65...90).contains($0) }) { country = String(bytes: letters, encoding: .ascii) }
            }
            if tag == 221, payload.count >= 4, Array(payload.prefix(4)) == [0x00, 0x50, 0xF2, 0x04] {
                wps += payload.dropFirst(4)
            }
            // HE Operation extension (36): 3-byte parameters, BSS color, 2-byte MCS/NSS.
            if tag == 255, payload.count >= 7, payload[0] == 36 {
                let params = UInt32(payload[1]) | UInt32(payload[2]) << 8 | UInt32(payload[3]) << 16
                var cursor = 7
                if params & 0x4000 != 0 { cursor += 3 }
                if params & 0x8000 != 0 { cursor += 1 }
                if params & 0x20000 != 0, cursor + 5 <= payload.count, payload[cursor] > 0 {
                    sixGHzPrimary = Int(payload[cursor])
                    let control = payload[cursor + 1] & 3
                    let a = Int(payload[cursor + 2]), b = Int(payload[cursor + 3])
                    if control < 3 {
                        sixGHzWidth = [20, 40, 80][Int(control)]
                        let center = control == 0 ? Int(payload[cursor]) : a
                        if center > 0 { heOperation = OperatingChannel(widthMHz: sixGHzWidth, centers: [center], puncturingBitmap: nil, source: "HE Operation") }
                    } else if a > 0 {
                        if b == 0 { sixGHzWidth = 80; heOperation = OperatingChannel(widthMHz: 80, centers: [a], puncturingBitmap: nil, source: "HE Operation") }
                        else if abs(a - b) == 8 { sixGHzWidth = 160; heOperation = OperatingChannel(widthMHz: 160, centers: [b], puncturingBitmap: nil, source: "HE Operation") }
                        else if abs(a - b) > 16 { heOperation = OperatingChannel(widthMHz: nil, centers: [a, b], puncturingBitmap: nil, source: "HE Operation") }
                    }
                }
            }
        }
        offset = 0
        var modelName: String?
        var modelNumber: String?
        while offset + 4 <= wps.count {
            let tag = UInt16(wps[offset]) << 8 | UInt16(wps[offset + 1])
            let length = Int(wps[offset + 2]) << 8 | Int(wps[offset + 3]); offset += 4
            guard offset + length <= wps.count else { break }
            let value = String(bytes: wps[offset..<(offset + length)], encoding: .utf8)?
                .trimmingCharacters(in: .controlCharacters.union(.whitespacesAndNewlines))
            offset += length
            guard let value, !value.isEmpty else { continue }
            switch tag {
            case 0x1021: manufacturer = value
            case 0x1023: modelName = value
            case 0x1024: modelNumber = value
            case 0x1011: deviceName = value
            default: break
            }
        }
        model = [modelName, modelNumber].compactMap { $0 }.reduce(into: [String]()) { result, value in
            if !result.contains(value) { result.append(value) }
        }.joined(separator: " / ")
        if model?.isEmpty == true { model = nil }
    }
}
