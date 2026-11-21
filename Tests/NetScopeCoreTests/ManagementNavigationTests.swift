import XCTest
@testable import NetScopeCore

final class ManagementNavigationTests: XCTestCase {
    func testPageUpdatesPreserveUnsubmittedAddress() {
        var field = ManagementAddressField("http://router-a.local")
        field.edit("http://router-b.local")
        field.pageChanged(to: "http://router-a.local/login")
        XCTAssertEqual(field.text, "http://router-b.local")

        field.submit("http://router-b.local/")
        field.pageChanged(to: "https://router-b.local/home")
        XCTAssertEqual(field.text, "https://router-b.local/home")
    }

    func testLateEventsAreIgnoredBeforeReplacementStarts() async {
        await MainActor.run {
            let state = ManagementNavigation<NSObject>()
            let old = NSObject()
            let replacement = NSObject()
            state.requested(old)
            state.requested(replacement)

            XCTAssertFalse(state.started(old))
            XCTAssertFalse(state.committed(old))
            XCTAssertFalse(state.finished(old))
            XCTAssertTrue(state.awaitingCommit)

            XCTAssertTrue(state.started(replacement))
            XCTAssertTrue(state.committed(replacement))
            XCTAssertFalse(state.awaitingCommit)
            XCTAssertTrue(state.finished(replacement))
        }
    }

    func testStoppedNavigationCannotRestartFromItsCallbacks() async {
        await MainActor.run {
            let state = ManagementNavigation<NSObject>()
            let stopped = NSObject()
            let followedLink = NSObject()
            XCTAssertTrue(state.started(stopped))
            state.invalidate()
            XCTAssertFalse(state.finished(stopped))
            XCTAssertFalse(state.started(stopped))

            XCTAssertTrue(state.started(followedLink))
            XCTAssertTrue(state.committed(followedLink))
            XCTAssertFalse(state.finished(stopped))
            XCTAssertTrue(state.finished(followedLink))
        }
    }
}
