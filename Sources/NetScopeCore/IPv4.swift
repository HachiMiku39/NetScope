import Foundation
import Darwin

public enum ScanError: LocalizedError {
    case invalidAddress, invalidRange, tooLarge(UInt64), unavailable(String)
    public var errorDescription: String? {
        switch self {
        case .invalidAddress: return T("请输入有效的 IPv4 地址，例如 192.168.1.1。")
        case .invalidRange: return T("请输入 CIDR（192.168.1.0/24）或地址范围（192.168.1.10-192.168.1.80）。")
        case .tooLarge(let count): return F("范围包含 %@ 个地址；单次最多扫描 4096 个，请缩小网段。", count)
        case .unavailable(let message): return T(message)
        }
    }
}

public struct IPv4: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    public let value: UInt32
    public init(value: UInt32) { self.value = value }
    public init(_ text: String) throws {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { throw ScanError.invalidAddress }
        var number: UInt32 = 0
        for part in parts {
            guard !part.isEmpty, part.count <= 3, part.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }),
                  let byte = UInt32(part), byte <= 255 else { throw ScanError.invalidAddress }
            number = (number << 8) | byte
        }
        value = number
    }
    public var description: String {
        [24, 16, 8, 0].map { String((value >> $0) & 255) }.joined(separator: ".")
    }
    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.value < rhs.value }
}

public struct IPv4Range: Sendable {
    public let first: IPv4
    public let last: IPv4
    public let count: Int
    public let label: String
    public init(_ input: String, limit: UInt64 = 4096) throws {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        var lower: UInt64
        var upper: UInt64
        var normalized: String
        if text.contains("/") {
            let parts = text.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 2, !parts[1].isEmpty,
                  parts[1].utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }),
                  let prefix = Int(parts[1]), (0...32).contains(prefix) else { throw ScanError.invalidRange }
            let ip = try IPv4(String(parts[0]))
            let mask: UInt32 = prefix == 0 ? 0 : UInt32.max << (32 - prefix)
            let network = ip.value & mask
            lower = UInt64(network)
            upper = UInt64(network | ~mask)
            // RFC 3021 point-to-point /31 and a single /32 both retain all addresses.
            if prefix <= 30 { lower += 1; upper -= 1 }
            normalized = "\(IPv4(value: network))/\(prefix)"
        } else if text.contains("-") {
            let parts = text.split(separator: "-", omittingEmptySubsequences: false)
            guard parts.count == 2 else { throw ScanError.invalidRange }
            lower = UInt64(try IPv4(String(parts[0]).trimmingCharacters(in: .whitespaces)).value)
            upper = UInt64(try IPv4(String(parts[1]).trimmingCharacters(in: .whitespaces)).value)
            normalized = "\(IPv4(value: UInt32(lower)))-\(IPv4(value: UInt32(upper)))"
        } else {
            lower = UInt64(try IPv4(text).value); upper = lower; normalized = text
        }
        guard lower <= upper else { throw ScanError.invalidRange }
        let size = upper - lower + 1
        guard size <= limit else { throw ScanError.tooLarge(size) }
        first = IPv4(value: UInt32(lower)); last = IPv4(value: UInt32(upper))
        count = Int(size); label = normalized
    }
    public var addresses: [IPv4] { (0..<count).map { IPv4(value: first.value + UInt32($0)) } }
    public func contains(_ address: IPv4) -> Bool { address >= first && address <= last }
}

public struct LocalInterface: Identifiable, Hashable, Sendable {
    public var id: String { "\(name):\(address)" }
    public let name: String
    public let address: IPv4
    public let prefix: Int
    public var mac: String?
    public var cidr: String {
        let mask: UInt32 = prefix == 0 ? 0 : UInt32.max << (32 - prefix)
        return "\(IPv4(value: address.value & mask))/\(prefix)"
    }
    public static func all() -> [LocalInterface] {
        var start: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&start) == 0 else { return [] }
        defer { freeifaddrs(start) }
        var result: [LocalInterface] = []
        var hardware: [String: String] = [:]
        var current = start
        while let item = current {
            defer { current = item.pointee.ifa_next }
            let flags = Int32(item.pointee.ifa_flags)
            let name = String(cString: item.pointee.ifa_name)
            if let addr = item.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK) {
                let link = UnsafeRawPointer(addr).assumingMemoryBound(to: sockaddr_dl.self).pointee
                let dataOffset = MemoryLayout<sockaddr_dl>.offset(of: \sockaddr_dl.sdl_data)!
                if link.sdl_alen == 6, dataOffset + Int(link.sdl_nlen) + 6 <= Int(link.sdl_len) {
                    let first = UnsafeRawPointer(addr).advanced(by: dataOffset + Int(link.sdl_nlen)).assumingMemoryBound(to: UInt8.self)
                    let mac = (0..<6).map { String(format: "%02X", first[$0]) }.joined(separator: ":")
                    hardware[name] = MACMappings.unicastMAC(mac)
                }
            }
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0,
                  let addr = item.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                  let netmask = item.pointee.ifa_netmask else { continue }
            let ip = UnsafeRawPointer(addr).assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr.s_addr.bigEndian
            let mask = UnsafeRawPointer(netmask).assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr.s_addr.bigEndian
            let prefix = mask.nonzeroBitCount
            // Reject a non-contiguous mask rather than inventing a CIDR.
            let expected: UInt32 = prefix == 0 ? 0 : UInt32.max << (32 - prefix)
            guard mask == expected else { continue }
            result.append(LocalInterface(name: name, address: IPv4(value: ip), prefix: prefix, mac: nil))
        }
        for index in result.indices { result[index].mac = hardware[result[index].name] }
        return result.sorted { ($0.name.hasPrefix("en") ? 0 : 1, $0.name) < ($1.name.hasPrefix("en") ? 0 : 1, $1.name) }
    }
}
