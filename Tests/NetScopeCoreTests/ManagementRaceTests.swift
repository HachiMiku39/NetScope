import XCTest
@testable import NetScopeCore

final class ManagementRaceTests: XCTestCase {
    private let ap = "00:11:22:33:44:55"

    func testGatewayMatchesConnectedAPAndWiFiInterface() async {
        let current = IPv4DefaultRoute(output: " gateway: 192.168.0.1\n interface: en1\n")
        let accepted = await ManagementAddress.verifiedWiFiGateway(for: ap, on: "en1", connectedBSSID: { self.ap }, route: { current })
        let wrongInterface = await ManagementAddress.verifiedWiFiGateway(for: ap, on: "en0", connectedBSSID: { self.ap }, route: { current })
        let unavailable = await ManagementAddress.verifiedWiFiGateway(for: ap, on: "en1", connectedBSSID: { nil }, route: { current })
        XCTAssertEqual(accepted, "192.168.0.1")
        XCTAssertNil(wrongInterface)
        XCTAssertNil(unavailable)
    }

    func testGatewayIsDiscardedWhenAPRoamsDuringLookup() async {
        var currentAP = ap
        let selectedAP = currentAP
        let gateway = await ManagementAddress.verifiedWiFiGateway(for: selectedAP, on: "en1", connectedBSSID: { currentAP }, route: {
            currentAP = "00:11:22:33:44:66"
            return IPv4DefaultRoute(output: " gateway: 192.168.0.1\n interface: en1\n")
        })
        XCTAssertNil(gateway)
    }

    func testConfirmationSurvivesEnrichmentButDoesNotFollowReusedIP() {
        var confirmations = APConfirmations()
        let early = LANDevice(ip: "192.168.1.1")
        let enriched = LANDevice(ip: early.ip, mac: ap)
        confirmations.toggle(early)
        confirmations.reconcile([enriched])
        XCTAssertTrue(confirmations.contains(enriched))

        confirmations.beginScan()
        let moved = LANDevice(ip: "192.168.1.2", mac: ap.lowercased())
        let replacement = LANDevice(ip: early.ip, mac: "00:11:22:33:44:66")
        XCTAssertTrue(confirmations.contains(moved))
        XCTAssertFalse(confirmations.contains(replacement))
        confirmations.toggle(moved)
        XCTAssertFalse(confirmations.contains(enriched))
    }

    func testUnresolvedConfirmationExpiresWithScan() {
        var confirmations = APConfirmations()
        let unresolved = LANDevice(ip: "192.168.1.1")
        confirmations.toggle(unresolved)
        XCTAssertTrue(confirmations.contains(unresolved))
        confirmations.beginScan()
        XCTAssertFalse(confirmations.contains(unresolved))
    }
}
