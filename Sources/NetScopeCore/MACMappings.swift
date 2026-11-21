import Foundation
import Security

public enum NetworkTopologyAccess {
    public static let entitlement = "com.apple.developer.networking.topology-observation"
    public static var automaticMACRestricted: Bool {
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 else { return false }
        guard let task = SecTaskCreateFromSelf(nil) else { return true }
        return (SecTaskCopyValueForEntitlement(task, entitlement as CFString, nil) as? Bool) != true
    }
    public static let restrictionMessage = "macOS 27 limits automatic MAC access in this build. Import an IP/MAC CSV or ARP text file to fill MAC and vendor fields."
}

public struct MACMappings: Sendable {
    public let addresses: [String: String]
    public init(text: String) throws {
        guard text.utf8.count <= 8_000_000 else {
            throw ScanError.unavailable("Import a UTF-8 IP/MAC CSV or ARP text file smaller than 8 MB.")
        }
        var pairs: [(String, String)] = []
        let rows = CSV.parse(text)
        let header = rows.first?.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() } ?? []
        let ipNames = ["ip", "ipv4", "ip address", "ip地址", "ip 地址"]
        let macNames = ["mac", "mac address", "hardware address", "mac地址", "mac 地址"]
        if let ip = header.firstIndex(where: ipNames.contains), let mac = header.firstIndex(where: macNames.contains) {
            pairs = rows.dropFirst().compactMap { row in
                guard row.count > max(ip, mac) else { return nil }
                return (row[ip].trimmingCharacters(in: .whitespacesAndNewlines), row[mac])
            }
        } else {
            pairs = Self.arpPairs(text)
        }
        var result: [String: String] = [:]
        for (ip, value) in pairs {
            guard (try? IPv4(ip)) != nil, let mac = Self.unicastMAC(value) else { continue }
            if let previous = result[ip], previous != mac {
                throw ScanError.unavailable(F("Conflicting MAC mappings for %@. Use one interface/subnet per file.", ip))
            }
            result[ip] = mac
        }
        guard !result.isEmpty else {
            throw ScanError.unavailable("No valid IP/MAC mappings found. Use CSV columns IP,MAC or macOS/Windows ARP text.")
        }
        addresses = result
    }
    /// Only enrich devices which responded; imported rows never create live devices.
    public func applying(to devices: [LANDevice]) -> (devices: [LANDevice], matched: Int) {
        var matched = 0
        let result = devices.map { original in
            var device = original
            if let mac = addresses[device.ip] {
                device.mac = mac; device.macSource = "Imported mapping"; device.vendor = nil; matched += 1
            }
            return device
        }
        return (result, matched)
    }
    public static func unicastMAC(_ text: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let compact: String
        if value.contains(":") || value.contains("-") {
            let delimiter: Character = value.contains(":") ? ":" : "-"
            let parts = value.split(separator: delimiter, omittingEmptySubsequences: false)
            guard parts.count == 6, parts.allSatisfy({ (1...2).contains($0.count) && $0.utf8.allSatisfy(Self.isHex) }) else { return nil }
            compact = parts.map { String(format: "%02X", UInt8($0, radix: 16)!) }.joined()
        } else { compact = value.uppercased() }
        guard compact.count == 12, compact.utf8.allSatisfy(Self.isHex),
              compact != "000000000000", compact != "020000000000",
              let first = UInt8(compact.prefix(2), radix: 16), first & 1 == 0 else { return nil }
        return stride(from: 0, to: 12, by: 2).map { start in
            let index = compact.index(compact.startIndex, offsetBy: start)
            return String(compact[index..<compact.index(index, offsetBy: 2)])
        }.joined(separator: ":")
    }
    private static func isHex(_ c: UInt8) -> Bool { (48...57).contains(c) || (65...70).contains(c) || (97...102).contains(c) }
    private static func arpPairs(_ text: String) -> [(String, String)] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let words = line.split(whereSeparator: \.isWhitespace)
            // macOS: ? (IPv4) at MAC on en0 ...
            if let at = words.firstIndex(of: "at"), at > 0, at + 1 < words.count {
                return (words[at - 1].trimmingCharacters(in: CharacterSet(charactersIn: "()")), String(words[at + 1]))
            }
            // Windows arp -a rows: IPv4  MAC  dynamic/static (possibly localized).
            guard words.count >= 2, (try? IPv4(String(words[0]))) != nil else { return nil }
            return (String(words[0]), String(words[1]))
        }
    }
}
