import Foundation
import Network

public struct TCPResult: Sendable {
    public var responded: Bool
    public var open: Bool
}

private final class TCPAttempt: @unchecked Sendable {
    // All events for an attempt still run serially. Reuse a small set of
    // queues so a subnet scan does not create one queue per address and port.
    private static let queues = (0..<4).map { DispatchQueue(label: "netscope.tcp.\($0)") }
    private let queue: DispatchQueue
    private var callback: CheckedContinuation<TCPResult, Never>?
    private var connection: NWConnection?
    private var timer: DispatchWorkItem?
    private var cancelled = false
    init(port: UInt16) {
        queue = Self.queues[Int(port) % Self.queues.count]
    }
    func start(ip: String, port: UInt16, timeout: Double, callback: CheckedContinuation<TCPResult, Never>) {
        queue.async { [self] in
            self.callback = callback
            guard !cancelled, let endpoint = NWEndpoint.Port(rawValue: port) else {
                finish(TCPResult(responded: false, open: false)); return
            }
            let c = NWConnection(host: NWEndpoint.Host(ip), port: endpoint, using: .tcp)
            connection = c
            c.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready: self.finish(TCPResult(responded: true, open: true))
                case .failed(let error):
                    let refused: Bool
                    if case .posix(.ECONNREFUSED) = error { refused = true } else { refused = false }
                    self.finish(TCPResult(responded: refused, open: false))
                case .waiting(let error):
                    // Network.framework may retry a refused connection in .waiting
                    // instead of transitioning to .failed. A TCP RST is still a response.
                    if case .posix(.ECONNREFUSED) = error { self.finish(TCPResult(responded: true, open: false)) }
                case .cancelled: self.finish(TCPResult(responded: false, open: false))
                default: break
                }
            }
            let timer = DispatchWorkItem { [weak self] in self?.finish(TCPResult(responded: false, open: false)) }
            self.timer = timer
            queue.asyncAfter(deadline: .now() + timeout, execute: timer)
            c.start(queue: queue)
        }
    }
    func cancel() { queue.async { [self] in cancelled = true; finish(TCPResult(responded: false, open: false)) } }
    private func finish(_ result: TCPResult) {
        guard let callback else { return }
        self.callback = nil
        timer?.cancel(); timer = nil
        connection?.stateUpdateHandler = nil
        connection?.cancel(); connection = nil
        callback.resume(returning: result)
    }
}

public enum TCPProbe {
    public static func probe(ip: String, port: UInt16, timeout: Double = 0.7) async -> TCPResult {
        let attempt = TCPAttempt(port: port)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { attempt.start(ip: ip, port: port, timeout: timeout, callback: $0) }
        } onCancel: { attempt.cancel() }
    }
}

public struct LANScanSummary: Sendable {
    public var devices: [LANDevice]
    public var completed: Int
    public var cancelled: Bool
    public var warnings: [String]
}

public enum LANScanner {
    public static let defaultPorts: [UInt16] = [22, 23, 80, 443, 445, 548, 3389, 8080]
    public static func parseLatency(_ output: String) -> Double? {
        guard let range = output.range(of: #"time[=<]([0-9]+(?:\.[0-9]+)?)"#, options: .regularExpression) else { return nil }
        return Double(output[range].dropFirst(5))
    }
    public static func parseARP(_ text: String) -> [String: String] {
        (try? MACMappings(text: text).addresses) ?? [:]
    }
    private static func neighbors() async -> (addresses: [String: String], warning: String?) {
        let result = await ProcessRunner.run("/usr/sbin/arp", ["-an"], timeout: 2)
        guard result.status == 0, !result.timedOut else {
            return ([:], "Could not read the ARP table. Import MAC mappings to fill unavailable fields.")
        }
        return (parseARP(result.output), nil)
    }
    private static func enrich(_ original: LANDevice, neighbors: [String: String], local: [String: String]) -> LANDevice {
        var device = original
        if let mac = local[device.ip] { device.mac = mac; device.macSource = "Local interface" }
        else if let mac = neighbors[device.ip] { device.mac = mac; device.macSource = "ARP table" }
        return device
    }
    private static func probe(_ ip: IPv4, ports: [UInt16], resolveNames: Bool) async -> (LANDevice?, String?) {
        let address = ip.description
        let ping = await ProcessRunner.run("/sbin/ping", ["-n", "-c", "1", "-W", "700", address], timeout: 1.1)
        if Task.isCancelled { return (nil, nil) }
        var open: [UInt16] = []
        var tcpResponded = false
        if !ports.isEmpty {
            await withTaskGroup(of: (UInt16, TCPResult).self) { group in
                for port in ports { group.addTask { (port, await TCPProbe.probe(ip: address, port: port)) } }
                for await (port, result) in group {
                    tcpResponded = tcpResponded || result.responded
                    if result.open { open.append(port) }
                }
            }
        }
        let warning = ping.output.contains("Operation not permitted") || ping.output.contains("Permission denied") ? "系统限制了 ICMP 探测；仍使用 TCP 响应发现设备。请检查本地网络权限。" : nil
        guard !Task.isCancelled, ping.status == 0 || tcpResponded else { return (nil, warning) }
        var hostname: String?
        if resolveNames {
            let dns = await ProcessRunner.run("/usr/bin/dscacheutil", ["-q", "host", "-a", "ip_address", address], timeout: 0.8)
            hostname = dns.output.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("name: ") }).map { String($0.dropFirst(6)) }
        }
        var evidence: [String] = []
        if ping.status == 0 { evidence.append("ICMP") }
        if tcpResponded { evidence.append("TCP") }
        return (LANDevice(ip: address, hostname: hostname, latency: ping.status == 0 ? parseLatency(ping.output) : nil,
                          openPorts: open.sorted(), evidence: evidence), warning)
    }
    public static func scan(range: IPv4Range, ports: [UInt16] = defaultPorts, resolveNames: Bool = true,
                            concurrency: Int = 32,
                            progress: @escaping @Sendable (Int, Int, LANDevice?) async -> Void) async -> LANScanSummary {
        var devices: [LANDevice] = [], completed = 0
        var warnings = Set<String>()
        let addresses = range.addresses
        let local = Dictionary(LocalInterface.all().compactMap { interface in interface.mac.map { (interface.address.description, $0) } }, uniquingKeysWith: { first, _ in first })
        let automaticMACRestricted = NetworkTopologyAccess.automaticMACRestricted
        if automaticMACRestricted { warnings.insert(NetworkTopologyAccess.restrictionMessage) }
        var snapshot: [String: String] = [:]
        var nextRefreshAt: TimeInterval = 0
        await withTaskGroup(of: (LANDevice?, String?).self) { group in
            var index = 0
            let workers = max(1, min(64, concurrency))
            for _ in 0..<min(workers, addresses.count) {
                if Task.isCancelled { break }
                let ip = addresses[index]; index += 1
                group.addTask { await probe(ip, ports: ports, resolveNames: resolveNames) }
            }
            for await (device, warning) in group {
                if Task.isCancelled { group.cancelAll(); continue }
                completed += 1
                if let device, !automaticMACRestricted, local[device.ip] == nil, snapshot[device.ip] == nil,
                   ProcessInfo.processInfo.systemUptime >= nextRefreshAt {
                    let update = await neighbors()
                    snapshot = update.addresses
                    nextRefreshAt = ProcessInfo.processInfo.systemUptime + 0.5
                    if let warning = update.warning { warnings.insert(warning) }
                }
                let device = device.map { enrich($0, neighbors: snapshot, local: local) }
                if let device { devices.append(device) }
                if let warning { warnings.insert(warning) }
                await progress(completed, range.count, device)
                if index < addresses.count, !Task.isCancelled {
                    let ip = addresses[index]; index += 1
                    group.addTask { await probe(ip, ports: ports, resolveNames: resolveNames) }
                }
            }
        }
        if !automaticMACRestricted, devices.contains(where: { local[$0.ip] == nil }) {
            // Stopping cancels probes, but still completes a bounded read-only cache lookup.
            let final = await Task.detached(priority: .utility) { await neighbors() }.value
            if let warning = final.warning { warnings.insert(warning) }
            let resolved = snapshot.merging(final.addresses, uniquingKeysWith: { _, latest in latest })
            devices = devices.map { enrich($0, neighbors: resolved, local: local) }
        }
        devices.sort { (try? IPv4($0.ip)) ?? IPv4(value: 0) < (try? IPv4($1.ip)) ?? IPv4(value: 0) }
        return LANScanSummary(devices: devices, completed: completed, cancelled: Task.isCancelled, warnings: warnings.sorted())
    }
}
