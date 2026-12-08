import XCTest
@testable import NetScopeCore

final class WiFiPermissionTests: XCTestCase {
    func testForegroundIsRequiredToRequest() {
        XCTAssertEqual(WiFiPermissionGate.decision(authorization: .notDetermined, servicesEnabled: true, appActive: false, requestInProgress: false), .activateApp)
        XCTAssertEqual(WiFiPermissionGate.decision(authorization: .notDetermined, servicesEnabled: true, appActive: true, requestInProgress: false), .requestAuthorization)
    }
    func testRepeatedScanDoesNotRequestAgain() {
        for active in [true, false] {
            XCTAssertEqual(WiFiPermissionGate.decision(authorization: .notDetermined, servicesEnabled: true, appActive: active, requestInProgress: true), .wait)
        }
    }
    func testGrantedPermissionScansWithoutLocationFix() {
        XCTAssertEqual(WiFiPermissionGate.decision(authorization: .authorized, servicesEnabled: true, appActive: true, requestInProgress: true), .scan)
    }
    func testDeniedAndRestrictedCannotBeReprompted() {
        for state in [LocationAuthorization.denied, .restricted] {
            XCTAssertEqual(WiFiPermissionGate.decision(authorization: state, servicesEnabled: true, appActive: true, requestInProgress: false), .openSettings)
        }
    }
    func testGlobalServicesSwitchTakesPrecedence() {
        for state in [LocationAuthorization.authorized, .notDetermined, .denied, .restricted, .unknown] {
            XCTAssertEqual(WiFiPermissionGate.decision(authorization: state, servicesEnabled: false, appActive: true, requestInProgress: false), .servicesDisabled)
        }
    }
    func testUnknownPermissionNeverStartsScan() {
        XCTAssertEqual(WiFiPermissionGate.decision(authorization: .unknown, servicesEnabled: true, appActive: true, requestInProgress: false), .unsupported)
    }

    func testStopWhileAuthorizationIsPendingLeavesNoScanToResume() {
        var request = WiFiPermissionGate.Request(.automaticScan)
        request.add(.manualScan)
        request.phase = .prompting
        request.cancelScans()
        XCTAssertFalse(request.wantsScan)
        XCTAssertFalse(request.isNeeded)
    }

    func testDisablingAutomaticRefreshPreservesManualRequest() {
        var automatic = WiFiPermissionGate.Request(.automaticScan)
        automatic.cancelAutomaticScan()
        XCTAssertFalse(automatic.isNeeded)

        var mixed = WiFiPermissionGate.Request(.automaticScan)
        mixed.add(.manualScan)
        mixed.add(.permissionOnly)
        mixed.cancelAutomaticScan()
        XCTAssertTrue(mixed.wantsScan)
        XCTAssertTrue(mixed.wantsManualScan)
        XCTAssertFalse(mixed.wantsAutomaticScan)
        mixed.cancelScans()
        XCTAssertFalse(mixed.wantsScan)
        XCTAssertTrue(mixed.isNeeded, "The separate request to grant access remains active")
        XCTAssertNotEqual(mixed.id, WiFiPermissionGate.Request(.manualScan).id)
    }

    func testRefreshCadenceOnlyAppliesToVisibleForegroundWirelessPage() {
        let interval = WiFiRefreshInterval.balanced
        XCTAssertEqual(WiFiRefreshInterval.allCases.map(\.rawValue), [10, 30, 60])
        XCTAssertEqual(interval.whileVisible(enabled: true, onWirelessPage: true, appActive: true,
                                            windowVisible: true, demo: false), .balanced)
        XCTAssertNil(interval.whileVisible(enabled: false, onWirelessPage: true, appActive: true,
                                          windowVisible: true, demo: false))
        XCTAssertNil(interval.whileVisible(enabled: true, onWirelessPage: false, appActive: true,
                                          windowVisible: true, demo: false))
        XCTAssertNil(interval.whileVisible(enabled: true, onWirelessPage: true, appActive: false,
                                          windowVisible: true, demo: false))
        XCTAssertNil(interval.whileVisible(enabled: true, onWirelessPage: true, appActive: true,
                                          windowVisible: false, demo: false))
        XCTAssertNil(interval.whileVisible(enabled: true, onWirelessPage: true, appActive: true,
                                          windowVisible: true, demo: true))
    }

    func testScanCompletionRequiresCurrentPermissionEvenIfTheDriverSucceeded() {
        XCTAssertEqual(WiFiPermissionGate.completion(cancelled: false, authorization: .authorized, servicesEnabled: true), .publish)
        XCTAssertEqual(WiFiPermissionGate.completion(cancelled: false, authorization: .denied, servicesEnabled: true), .permissionLost)
        XCTAssertEqual(WiFiPermissionGate.completion(cancelled: false, authorization: .authorized, servicesEnabled: false), .permissionLost)
        XCTAssertEqual(WiFiPermissionGate.completion(cancelled: true, authorization: .authorized, servicesEnabled: true), .stopped)
        XCTAssertEqual(WiFiPermissionGate.completion(cancelled: true, authorization: .restricted, servicesEnabled: true), .permissionLost)
    }
}
