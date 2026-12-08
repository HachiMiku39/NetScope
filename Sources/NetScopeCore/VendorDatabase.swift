import Foundation

public struct VendorDatabase: Sendable {
    private var entries: [String: String] = [:]
    public var count: Int { entries.count }
    public init() {}
    public mutating func load(csv: String) throws {
        let invalidHeader = ScanError.unavailable("文件不是 IEEE OUI CSV：需要 Assignment 和 Organization Name 列。")
        var columns: (prefix: Int, vendor: Int)?
        var added = 0
        try CSV.forEachRow(in: csv) { row in
            guard let columns else {
                guard let prefix = row.firstIndex(where: { $0.caseInsensitiveCompare("Assignment") == .orderedSame }),
                      let vendor = row.firstIndex(where: { $0.caseInsensitiveCompare("Organization Name") == .orderedSame }) else {
                    throw invalidHeader
                }
                columns = (prefix, vendor)
                return
            }
            guard row.count > max(columns.prefix, columns.vendor) else { return }
            let prefix = row[columns.prefix].uppercased().trimmingCharacters(in: .whitespaces)
            let vendor = row[columns.vendor].trimmingCharacters(in: .whitespacesAndNewlines)
            guard [6, 7, 9].contains(prefix.count), prefix.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) }), !vendor.isEmpty else { return }
            entries[prefix] = vendor; added += 1
        }
        guard columns != nil else { throw invalidHeader }
        guard added > 0 else { throw ScanError.unavailable("CSV 中没有有效的 OUI 条目。") }
    }
    public static func normalizedMAC(_ text: String) -> String? {
        let compact = text.uppercased().replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "-", with: "")
        guard compact.count == 12, compact.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) }) else { return nil }
        return compact
    }
    public func vendor(for mac: String?) -> String? {
        guard let mac, let compact = Self.normalizedMAC(mac), let byte = UInt8(compact.prefix(2), radix: 16) else { return nil }
        if byte & 1 != 0 { return "组播地址" }
        if byte & 2 != 0 { return "本地管理 / 随机 MAC" }
        for length in [9, 7, 6] { if let name = entries[String(compact.prefix(length))] { return name } }
        return nil
    }
    public static let registries: [(name: String, url: URL)] = [
        ("oui", URL(string: "https://standards-oui.ieee.org/oui/oui.csv")!),
        ("mam", URL(string: "https://standards-oui.ieee.org/oui28/mam.csv")!),
        ("oui36", URL(string: "https://standards-oui.ieee.org/oui36/oui36.csv")!)
    ]
}
