import XCTest
@testable import NetScopeCore

final class TransmitPowerTests: XCTestCase {
    func testTPCPowerIsSignedAndZeroIsAReportedValue() {
        let values: [(UInt8, Int)] = [(20, 20), (0, 0), (251, -5), (127, 127), (128, -128)]
        for (encoded, expected) in values {
            let ie = InformationElements(Data([0, 2, 65, 80, 35, 2, encoded, 0]))
            XCTAssertEqual(ie.advertisedSSID, "AP")
            XCTAssertEqual(ie.apReportedTransmitPowerDBm, expected)
        }
        // The second byte is link margin in dB, never the TX power in dBm.
        XCTAssertEqual(InformationElements(Data([35, 2, 18, 42])).apReportedTransmitPowerDBm, 18)
    }

    func testMissingMalformedAndTruncatedReportsStayUnknown() {
        let invalid: [Data?] = [nil, Data(), Data([35, 0]), Data([35, 1, 20]),
                               Data([35, 2, 20]), Data([35, 3, 20, 0, 0])]
        for data in invalid { XCTAssertNil(InformationElements(data).apReportedTransmitPowerDBm) }
    }

    func testRegulatoryLimitsAndRSSIAreNotAPTransmitPower() {
        // Country triplet max power, Power Constraint and Transmit Power Envelope.
        let ie = InformationElements(Data([7, 6, 85, 83, 32, 36, 4, 30, 32, 1, 3, 195, 2, 0, 23]))
        XCTAssertEqual(ie.country, "US")
        XCTAssertNil(ie.apReportedTransmitPowerDBm)
        let connected = network(power: nil)
        XCTAssertTrue(connected.connected)
        XCTAssertEqual(connected.rssi, -45)
        XCTAssertNil(connected.apReportedTransmitPowerDBm)
    }

    func testPowerExportAndLegacyJSONRemainDistinctFromRSSI() throws {
        let ap = network(power: -5)
        let decoded = try JSONDecoder().decode(WiFiNetwork.self, from: JSONEncoder().encode(ap))
        XCTAssertEqual(decoded.apReportedTransmitPowerDBm, -5)
        var legacy = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ap)) as! [String: Any]
        legacy.removeValue(forKey: "apReportedTransmitPowerDBm")
        let old = try JSONDecoder().decode(WiFiNetwork.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertNil(old.apReportedTransmitPowerDBm)
        let csv = CSV.parse(String(decoding: Exporter.wifiCSV([ap, network(power: 0), old]), as: UTF8.self))
        let powerIndex = try XCTUnwrap(csv[0].firstIndex(of: "AP_reported_TX_dBm"))
        let sourceIndex = try XCTUnwrap(csv[0].firstIndex(of: "AP_TX_source"))
        XCTAssertEqual(csv[1][7], "-45")
        XCTAssertEqual(csv[1][powerIndex], "-5")
        XCTAssertEqual(csv[2][powerIndex], "0")
        XCTAssertEqual(csv[1][sourceIndex], "TPC Report")
        XCTAssertEqual(csv[3][powerIndex], "")
        XCTAssertEqual(csv[3][sourceIndex], "")
    }

    private func network(power: Int?) -> WiFiNetwork {
        WiFiNetwork(ssid: "AP", bssid: "00:11:22:33:44:55", band: .five, channel: 36,
                    rssi: -45, security: "WPA3", phy: "802.11ax", connected: true,
                    apReportedTransmitPowerDBm: power)
    }
}
