import XCTest
@testable import NetScopeCore

final class MACMappingTests: XCTestCase {
    func testMacOSAndWindowsARPAndIncompleteRows() throws {
        let mac = try MACMappings(text: "? (192.168.1.1) at 58:4b:bc:0:a:b on en13 ifscope [ethernet]\n? (192.168.1.2) at (incomplete) on en13\n")
        XCTAssertEqual(mac.addresses, ["192.168.1.1": "58:4B:BC:00:0A:0B"])
        let windows = try MACMappings(text: "Interface: 192.168.1.7 --- 0x13\n  Internet Address Physical Address Type\n 192.168.1.1 58-4b-bc-00-0a-0b dynamic\n 224.0.0.251 01-00-5e-00-00-fb static\n")
        XCTAssertEqual(windows.addresses, mac.addresses)
    }
    func testCSVWhitespaceBOMAndInvalidAddresses() throws {
        let mappings = try MACMappings(text: "\u{feff}MAC Address,IP Address,Vendor\r\n\"a0:36:bc:76:b7:28\",\" 192.168.1.65 \",Fake vendor\r\n00:00:00:00:00:00,192.168.1.2,zero\r\n02:00:00:00:00:00,192.168.1.3,redacted\r\nff:ff:ff:ff:ff:ff,192.168.1.4,broadcast\r\n00:11:22:33:44:55,999.1.2.3,invalid\r\n")
        XCTAssertEqual(mappings.addresses, ["192.168.1.65": "A0:36:BC:76:B7:28"])
        XCTAssertNil(MACMappings.unicastMAC("0:1:2:3:4:gg"))
        XCTAssertNil(MACMappings.unicastMAC("0:1:2:3:4:555"))
        XCTAssertEqual(MACMappings.unicastMAC("021122334455"), "02:11:22:33:44:55")
    }
    func testConflictingIPMappingsAreRejected() throws {
        XCTAssertThrowsError(try MACMappings(text: "IP,MAC\n192.168.1.1,00:11:22:33:44:55\n192.168.1.1,00:11:22:33:44:66\n"))
        XCTAssertEqual(try MACMappings(text: "IP,MAC\n192.168.1.1,00:11:22:33:44:55\n192.168.1.1,00:11:22:33:44:55\n").addresses.count, 1)
        XCTAssertThrowsError(try MACMappings(text: "not a mapping"))
        XCTAssertThrowsError(try MACMappings(text: String(repeating: "x", count: 8_000_001)))
    }
    func testImportOnlyEnrichesRespondingDevicesAndPreservesEvidence() throws {
        let maps = try MACMappings(text: "IP,MAC,Vendor\n192.168.1.1,00:11:22:33:44:55,Untrusted\n192.168.1.99,00:11:22:33:44:99,Untrusted\n")
        let devices = [LANDevice(ip: "192.168.1.1", vendor: "Old", latency: 1, openPorts: [80], evidence: ["TCP"]), LANDevice(ip: "192.168.1.2")]
        let applied = maps.applying(to: devices)
        XCTAssertEqual(applied.matched, 1)
        XCTAssertEqual(applied.devices.count, 2)
        XCTAssertEqual(applied.devices[0].mac, "00:11:22:33:44:55")
        XCTAssertNil(applied.devices[0].vendor)
        XCTAssertEqual(applied.devices[0].macSource, "Imported mapping")
        XCTAssertEqual(applied.devices[0].evidence, ["TCP"])
        XCTAssertEqual(applied.devices[0].openPorts, [80])
        XCTAssertNil(applied.devices[1].mac)
        var db = VendorDatabase(); try db.load(csv: "Assignment,Organization Name\n001122,Verified OUI vendor\n")
        XCTAssertEqual(db.vendor(for: applied.devices[0].mac), "Verified OUI vendor")
    }
    func testSourceExportAndLegacyJSON() throws {
        let device = LANDevice(ip: "192.168.1.1", mac: "00:11:22:33:44:55", macSource: "Imported mapping")
        let rows = CSV.parse(String(decoding: Exporter.lanCSV([device]), as: UTF8.self))
        XCTAssertEqual(rows[0][8], "MAC_source"); XCTAssertEqual(rows[1][8], "Imported mapping")
        let data = try JSONEncoder().encode(device)
        XCTAssertEqual(try JSONDecoder().decode(LANDevice.self, from: data).macSource, "Imported mapping")
        var legacy = try JSONSerialization.jsonObject(with: data) as! [String: Any]; legacy.removeValue(forKey: "macSource")
        XCTAssertNil(try JSONDecoder().decode(LANDevice.self, from: JSONSerialization.data(withJSONObject: legacy)).macSource)
    }
    func testLargeProcessOutputIsDrainedBeforeExit() async {
        let result = await ProcessRunner.run("/usr/bin/head", ["-c", "262144", "/dev/zero"], timeout: 5)
        XCTAssertEqual(result.status, 0); XCTAssertFalse(result.timedOut)
        XCTAssertEqual(result.output.utf8.count, 262144)
        let fail = await ProcessRunner.run("/nonexistent/netscope-command", [], timeout: 0.1)
        XCTAssertNotEqual(fail.status, 0)
    }
}
