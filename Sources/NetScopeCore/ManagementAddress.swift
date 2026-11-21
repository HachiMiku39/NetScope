import Foundation

struct IPv4DefaultRoute: Equatable, Sendable {
    let gateway: String
    let interface: String

    init?(output: String) {
        guard let gateway = ManagementAddress.gateway(fromRoute: output),
              let interface = ManagementAddress.routeField("interface", in: output) else { return nil }
        self.gateway = gateway
        self.interface = interface
    }
}

public enum ManagementAddress {
    public static func webURL(_ text: String) throws -> URL {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = input.contains("://") ? input : "http://" + input
        guard let url = URL(string: candidate), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
              !input.contains(where: { $0.isWhitespace || $0.isNewline }),
              url.port.map({ (1...65535).contains($0) }) ?? true else {
            throw ScanError.unavailable("请输入 HTTP / HTTPS 管理地址，例如 http://192.168.1.1。")
        }
        return url
    }
    public static func host(_ text: String) throws -> String {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 253,
              value.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 58].contains($0) }),
              !value.hasPrefix("-") else { throw ScanError.unavailable("请输入有效的 IP 地址或主机名。") }
        return value
    }
    public static func sshURL(host: String, port: UInt16, user: String) throws -> URL {
        let host = try Self.host(host)
        guard !user.isEmpty, user.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 95, 46].contains($0) }), !user.hasPrefix("-") else {
            throw ScanError.unavailable("请输入有效的 SSH 用户名。")
        }
        var parts = URLComponents(); parts.scheme = "ssh"; parts.host = host; parts.user = user; parts.port = Int(port)
        guard let url = parts.url else { throw ScanError.unavailable("无法生成 SSH 地址。") }
        return url
    }
    public static func gateway(fromRoute output: String) -> String? {
        routeField("gateway", in: output).flatMap { try? IPv4($0).description }
    }

    static func routeField(_ name: String, in output: String) -> String? {
        let prefix = name + ":"
        for line in output.split(whereSeparator: \.isNewline) {
            let value = line.trimmingCharacters(in: .whitespaces)
            guard value.hasPrefix(prefix) else { continue }
            let field = value.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            if !field.isEmpty { return field }
        }
        return nil
    }

    private static func readDefaultRoute() async -> IPv4DefaultRoute? {
        let result = await ProcessRunner.run("/sbin/route", ["-n", "get", "-inet", "default"], timeout: 2)
        guard result.status == 0, !result.timedOut, !Task.isCancelled else { return nil }
        return IPv4DefaultRoute(output: result.output)
    }

    public static func currentGatewayIP() async -> String? {
        await readDefaultRoute()?.gateway
    }

    public static func currentWiFiGateway(for bssid: String, on interface: String) async -> String? {
        await verifiedWiFiGateway(for: bssid, on: interface,
            connectedBSSID: { await WiFiScanner.connectedBSSID(on: interface) }, route: { await readDefaultRoute() })
    }

    /// A route from Ethernet or a VPN is not an address for the selected Wi-Fi AP.
    static func verifiedWiFiGateway(for bssid: String, on interface: String,
        connectedBSSID: () async -> String?, route: () async -> IPv4DefaultRoute?) async -> String? {
        guard let expected = MACMappings.unicastMAC(bssid), !Task.isCancelled,
              await connectedBSSID().flatMap(MACMappings.unicastMAC) == expected,
              let current = await route(), current.interface == interface,
              await connectedBSSID().flatMap(MACMappings.unicastMAC) == expected,
              !Task.isCancelled else { return nil }
        return current.gateway
    }
}
