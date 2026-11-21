import Foundation
import XCTest
@testable import NetScopeCore

final class ProcessRunnerTests: XCTestCase {
    func testTimeoutReturnsPartialOutputWhenDescendantKeepsPipeOpen() async {
        let start = ContinuousClock.now
        let result = await ProcessRunner.run(
            "/bin/sh", ["-c", "/bin/sleep 3 & printf 'partial\\n'"], timeout: 0.4)

        XCTAssertLessThan(start.duration(to: .now), .seconds(2))
        XCTAssertTrue(result.timedOut)
        XCTAssertNotEqual(result.status, 0)
        XCTAssertEqual(result.output, "partial\n")
    }

    func testCancellationReturnsPartialOutputWhenDescendantKeepsPipeOpen() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let marker = directory.appendingPathComponent("started").path

        let command = Task {
            await ProcessRunner.run("/bin/sh", ["-c",
                "/bin/sleep 3 & printf 'partial\\n'; printf ready > \"$1\"", "fixture", marker], timeout: 8)
        }
        defer { command.cancel() }
        let sutStartedBy = ContinuousClock.now + .seconds(2)
        while !FileManager.default.fileExists(atPath: marker), ContinuousClock.now < sutStartedBy {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker))

        let cancelledAt = ContinuousClock.now
        command.cancel()
        let result = await command.value

        XCTAssertLessThan(cancelledAt.duration(to: .now), .seconds(2))
        XCTAssertFalse(result.timedOut)
        XCTAssertNotEqual(result.status, 0)
        XCTAssertEqual(result.output, "partial\n")
    }
}
