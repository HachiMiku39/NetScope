import Foundation

public enum CSV {
    /// RFC 4180 quoting with embedded commas, escaped quotes and newlines.
    public static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        forEachRow(in: text) { rows.append($0) }
        return rows
    }

    static func forEachRow(in text: String, _ visit: ([String]) throws -> Void) rethrows {
        // CSV syntax uses ASCII bytes. Keep only the current row and decode fields once.
        let bytes = text.utf8
        var offset = bytes.startIndex
        func nextByte() -> UInt8? {
            while offset != bytes.endIndex {
                let byte = bytes[offset]
                bytes.formIndex(after: &offset)
                if byte == 0xEF, offset != bytes.endIndex, bytes[offset] == 0xBB {
                    let last = bytes.index(after: offset)
                    if last != bytes.endIndex, bytes[last] == 0xBF {
                        offset = bytes.index(after: last)
                        continue
                    }
                }
                return byte
            }
            return nil
        }

        var row: [String] = [], field: [UInt8] = []
        var quoted = false
        var current = nextByte()
        while let byte = current {
            current = nextByte()
            switch byte {
            case 0x22:
                if quoted, current == 0x22 {
                    field.append(byte)
                    current = nextByte()
                } else { quoted.toggle() }
            case 0x2C where !quoted:
                row.append(String(decoding: field, as: UTF8.self))
                field.removeAll(keepingCapacity: true)
            case 0x0A where !quoted, 0x0D where !quoted:
                row.append(String(decoding: field, as: UTF8.self))
                try visit(row)
                row.removeAll(keepingCapacity: true)
                field.removeAll(keepingCapacity: true)
                if byte == 0x0D, current == 0x0A { current = nextByte() }
            default:
                field.append(byte)
            }
        }
        if !row.isEmpty || !field.isEmpty {
            row.append(String(decoding: field, as: UTF8.self))
            try visit(row)
        }
    }
    public static func encode(_ rows: [[String]], protectFormulas: Bool = true) -> String {
        rows.map { row in
            row.map { original in
                var value = original
                // Text imported from LAN devices may otherwise execute a spreadsheet formula.
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if protectFormulas, let first = trimmed.first, "=+@".contains(first) || (first == "-" && Double(trimmed) == nil) {
                    value = "'" + value
                }
                return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }.joined(separator: ",")
        }.joined(separator: "\r\n") + "\r\n"
    }
}

public enum Exporter {
    public static func lanCSV(_ devices: [LANDevice]) -> Data {
        let rows = [["IP", "Hostname", "MAC", "Vendor", "RTT_ms", "Open_TCP_ports", "Evidence", "Last_seen", "MAC_source"]] + devices.map {
            [$0.ip, $0.hostname ?? "", $0.mac ?? "", $0.vendor ?? "", $0.latency.map { String(format: "%.2f", $0) } ?? "",
             $0.openPorts.map(String.init).joined(separator: ";"), $0.evidence.joined(separator: ";"), ISO8601DateFormatter().string(from: $0.lastSeen), $0.macSource ?? ""]
        }
        return Data(("\u{feff}" + CSV.encode(rows)).utf8)
    }
    public static func wifiCSV(_ networks: [WiFiNetwork]) -> Data {
        let header = ["SSID", "BSSID", "Vendor", "Band", "Primary_channel", "Width_MHz", "Frequency_MHz", "RSSI_dBm", "Noise_dBm", "SNR_dB", "Advertised_country", "Security", "PHY", "Manufacturer", "Model", "Device_name", "Connected", "Last_seen", "SSID_visibility", "Bandwidth", "AP_reported_utilization_percent", "Spectrum_segments_MHz", "Puncturing_bitmap", "AP_reported_TX_dBm", "AP_TX_source"]
        let rows: [[String]] = networks.map { n -> [String] in
            func number(_ value: Int?) -> String { value.map { String($0) } ?? "" }
            var fields = [n.ssid ?? "", n.bssid ?? "", n.vendor ?? "", n.band.rawValue]
            fields += [number(n.channel), number(n.widthMHz), number(n.frequencyMHz)]
            fields += [number(n.rssi), number(n.noise), number(n.snr)]
            fields += [n.country ?? "", n.security, n.phy, n.manufacturer ?? "", n.model ?? "", n.deviceName ?? ""]
            fields += [n.connected ? "true" : "false", ISO8601DateFormatter().string(from: n.lastSeen)]
            fields += [n.visibility.rawValue, n.widthLabel, n.channelUtilizationPercent.map { String(format: "%.1f", $0) } ?? "",
                n.effectiveSegments.map { "\(Int($0.centerMHz)):\($0.widthMHz)" }.joined(separator: ";"), number(n.puncturingBitmap)]
            fields += [number(n.apReportedTransmitPowerDBm), n.apReportedTransmitPowerDBm == nil ? "" : "TPC Report"]
            return fields
        }
        return Data(("\u{feff}" + CSV.encode([header] + rows)).utf8)
    }
    public static func json<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(value)
    }
}
