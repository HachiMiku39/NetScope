import XCTest
import Darwin
@testable import NetScopeCore

final class AddressTests: XCTestCase {
    func testCIDRNormalizationAndBoundaries() throws {
        let subnet = try IPv4Range("192.168.1.37/24")
        XCTAssertEqual(subnet.label, "192.168.1.0/24")
        XCTAssertEqual(subnet.count, 254)
        XCTAssertEqual(subnet.first.description, "192.168.1.1")
        XCTAssertEqual(subnet.last.description, "192.168.1.254")
        XCTAssertFalse(subnet.contains(try IPv4("192.168.1.255")))
        XCTAssertEqual(try IPv4Range("255.255.255.255/32").addresses.map(\.description), ["255.255.255.255"])
        XCTAssertEqual(try IPv4Range("255.255.255.255/31").addresses.map(\.description), ["255.255.255.254", "255.255.255.255"])
        XCTAssertEqual(try IPv4Range("10.0.0.0/30").count, 2)
        XCTAssertEqual(try IPv4Range("10.0.0.8-10.0.0.10").addresses.map(\.description), ["10.0.0.8", "10.0.0.9", "10.0.0.10"])
    }
    func testRejectInvalidAndHugeRanges() {
        for text in ["1.2.3.256", "1.2.3.", "1..2.3", "1.2.3.4/33", "1.2.3.4/-1", "1.2.3.4/", "1.2.3.4/1/2", "1.2.3.4-1.2.3.1", "1.2.3.4;touch", "localhost"] {
            XCTAssertThrowsError(try IPv4Range(text), text)
        }
        XCTAssertThrowsError(try IPv4Range("0.0.0.0/0")) { error in
            guard case ScanError.tooLarge(let count) = error else { return XCTFail("Expected limit error") }
            XCTAssertEqual(count, 4_294_967_294)
        }
        XCTAssertThrowsError(try IPv4Range("10.0.0.0/16"))
        XCTAssertEqual(try? IPv4Range("10.0.0.0/20").count, 4094)
    }
    func testSortNumerically() throws {
        XCTAssertEqual(try ["10.0.0.10", "10.0.0.2", "10.0.0.100"].map(IPv4.init).sorted().map(\.description), ["10.0.0.2", "10.0.0.10", "10.0.0.100"])
    }
}

final class WirelessParsingTests: XCTestCase {
    private func tlv(_ tag: UInt8, _ bytes: [UInt8]) -> [UInt8] { [tag, UInt8(bytes.count)] + bytes }
    private func wps(_ tag: UInt16, _ value: String) -> [UInt8] {
        let data = Array(value.utf8)
        return [UInt8(tag >> 8), UInt8(tag & 255), UInt8(data.count >> 8), UInt8(data.count & 255)] + data
    }
    func testCountryAndWPSFragments() {
        let attributes = wps(0x1021, "Example Vendor") + wps(0x1023, "Router") + wps(0x1024, "R1") + wps(0x1011, "Upstairs")
        let split = 11
        let data = Data(tlv(7, [67, 78, 32]) + tlv(221, [0, 80, 242, 4] + attributes.prefix(split)) + tlv(221, [0, 80, 242, 4] + attributes.dropFirst(split)))
        let ie = InformationElements(data)
        XCTAssertEqual(ie.country, "CN")
        XCTAssertEqual(ie.manufacturer, "Example Vendor")
        XCTAssertEqual(ie.model, "Router / R1")
        XCTAssertEqual(ie.deviceName, "Upstairs")
    }
    func testSixGHzWithOptionalFields() {
        // Parameters: VHT present, co-hosted BSS present, 6 GHz operation present.
        let body: [UInt8] = [36, 0, 0xC0, 2, 0, 0, 0, 1, 2, 3, 7, 37, 2, 39, 0, 0]
        let ie = InformationElements(Data(tlv(255, body)))
        XCTAssertEqual(ie.sixGHzPrimary, 37)
        XCTAssertEqual(ie.sixGHzWidth, 80)
        XCTAssertEqual(WiFiBand.from(raw: 0, heSixGHz: ie.sixGHzPrimary != nil), .six)
        XCTAssertEqual(WiFiBand.from(raw: 0), .unknown)
        XCTAssertEqual(WiFiBand.from(raw: 3), .six)
        XCTAssertEqual(WiFiBand.six.frequency(channel: 37), 6135)
        XCTAssertEqual(WiFiBand.six.frequency(channel: 2), 5935)
        XCTAssertEqual(WiFiBand.two.frequency(channel: 14), 2484)
        XCTAssertEqual(WiFiBand.five.frequency(channel: 149), 5745)
    }
    func testTruncationNeverReadsPastBuffer() {
        for length in 0..<18 {
            let data = Data([255, 16, 36, 0, 0xC0, 2, 0, 0, 0, 1, 2, 3, 7, 37, 2, 39, 0, 0].prefix(length))
            XCTAssertNil(InformationElements(data).sixGHzPrimary)
        }
        XCTAssertNil(InformationElements(Data([221, 8, 0, 80, 242, 4, 0x10, 0x21, 0, 40])).manufacturer)
    }
}

final class VendorAndExportTests: XCTestCase {
    func testLongestPrefixAndRandomMAC() throws {
        var db = VendorDatabase()
        try db.load(csv: "Registry,Assignment,Organization Name,Organization Address\r\nMA-L,001122,Parent,x\r\nMA-M,0011223,Medium,x\r\nMA-S,001122334,\"Small, Incorporated\",x\r\n")
        XCTAssertEqual(db.vendor(for: "00:11:22:33:44:55"), "Small, Incorporated")
        XCTAssertEqual(db.vendor(for: "00:11:22:35:44:55"), "Medium")
        XCTAssertEqual(db.vendor(for: "00:11:22:45:44:55"), "Parent")
        XCTAssertEqual(db.vendor(for: "02:11:22:33:44:55"), "本地管理 / 随机 MAC")
        XCTAssertEqual(db.vendor(for: "01:11:22:33:44:55"), "组播地址")
        XCTAssertNil(db.vendor(for: "bad"))
        XCTAssertThrowsError(try db.load(csv: "Assignment,Organization Name\nZZZZZZ,Invalid\n"))
        XCTAssertEqual(db.count, 3)
    }
    func testCSVRoundTripAndSpreadsheetFormulaProtection() {
        let rows = [["name", "value"], ["comma, quote\"", "line one\nline two"], ["中文", "-42"]]
        XCTAssertEqual(CSV.parse(CSV.encode(rows)), rows)
        let protected = CSV.parse(CSV.encode([["=HYPERLINK(\"x\")", "\t+cmd", "-cmd", "@cmd", "-65", "safe"]]))[0]
        XCTAssertTrue(protected[0].hasPrefix("'=")); XCTAssertTrue(protected[1].hasPrefix("'\t+"))
        XCTAssertEqual(protected[2], "'-cmd"); XCTAssertEqual(protected[3], "'@cmd")
        XCTAssertEqual(protected[4], "-65")
    }
    func testExportsKeepMissingValuesMissing() throws {
        let network = WiFiNetwork(ssid: "=danger", bssid: nil, band: .six, channel: 37, rssi: -54, security: "WPA3", phy: "802.11ax")
        let csv = CSV.parse(String(data: Exporter.wifiCSV([network]), encoding: .utf8)!)
        XCTAssertEqual(csv[1][0], "'=danger")
        XCTAssertEqual(csv[1][1], ""); XCTAssertEqual(csv[1][8], "")
        let json = try JSONSerialization.jsonObject(with: Exporter.json([network])) as! [[String: Any]]
        XCTAssertEqual(json[0]["band"] as? String, "6 GHz")
        XCTAssertNil(json[0]["noise"])
    }
    func testARPAndLatencyParsing() {
        let arp = "? (192.168.1.2) at a:b:c:d:e:f on en0 ifscope [ethernet]\n? (192.168.1.3) at (incomplete) on en0 ifscope [ethernet]\n"
        XCTAssertEqual(LANScanner.parseARP(arp), ["192.168.1.2": "0A:0B:0C:0D:0E:0F"])
        XCTAssertEqual(LANScanner.parseLatency("64 bytes: time=1.235 ms"), 1.235)
        XCTAssertEqual(LANScanner.parseLatency("64 bytes: time<1 ms"), 1)
        XCTAssertNil(LANScanner.parseLatency("timeout"))
    }
}

final class AsyncProbeTests: XCTestCase {
    func testProcessTimeoutAndCancellation() async {
        let now = Date()
        let expired = await ProcessRunner.run("/bin/sleep", ["5"], timeout: 0.05)
        XCTAssertTrue(expired.timedOut)
        XCTAssertLessThan(Date().timeIntervalSince(now), 2)
        let task = Task { await ProcessRunner.run("/bin/sleep", ["5"], timeout: 10) }
        task.cancel()
        let cancelled = await task.value
        XCTAssertNotEqual(cancelled.status, 0)
        let output = await ProcessRunner.run("/usr/bin/printf", ["%s", "safe;$(literal)"])
        XCTAssertEqual(output.status, 0); XCTAssertEqual(output.output, "safe;$(literal)")
    }
    private func listeningSocket() throws -> (Int32, UInt16) {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); address.sin_family = UInt8(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0, listen(descriptor, 16) == 0 else { close(descriptor); throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &size) } }
        return (descriptor, address.sin_port.bigEndian)
    }
    func testOpenAndRefusedTCPAreDistinct() async throws {
        let (fd, port) = try listeningSocket()
        let open = await TCPProbe.probe(ip: "127.0.0.1", port: port)
        close(fd)
        XCTAssertTrue(open.responded); XCTAssertTrue(open.open)
        let closed = await TCPProbe.probe(ip: "127.0.0.1", port: port)
        XCTAssertTrue(closed.responded); XCTAssertFalse(closed.open)
    }
    func testConcurrentOpenProbesShareAQueueWithoutLosingResults() async throws {
        let (fd, port) = try listeningSocket()
        defer { close(fd) }
        let results = await withTaskGroup(of: TCPResult.self) { group in
            for _ in 0..<8 {
                group.addTask { await TCPProbe.probe(ip: "127.0.0.1", port: port, timeout: 2) }
            }
            return await group.reduce(into: []) { results, result in results.append(result) }
        }
        XCTAssertEqual(results.count, 8)
        XCTAssertTrue(results.allSatisfy { $0.responded && $0.open })
    }
    func testFullLoopbackScanAndProgress() async throws {
        let (fd, port) = try listeningSocket()
        defer { close(fd) }
        actor Updates {
            var counts: [Int] = []
            func record(_ n: Int) { counts.append(n) }
        }
        let updates = Updates()
        let summary = await LANScanner.scan(range: try IPv4Range("127.0.0.1/32"), ports: [port], resolveNames: false) { count, _, _ in await updates.record(count) }
        XCTAssertEqual(summary.completed, 1)
        XCTAssertEqual(summary.devices.count, 1)
        XCTAssertEqual(summary.devices.first?.openPorts, [port])
        XCTAssertFalse(summary.cancelled)
        let counts = await updates.counts
        XCTAssertEqual(counts, [1])
    }
}
