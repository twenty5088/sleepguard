import XCTest
@testable import SleepGuardCore

final class SmokeTests: XCTestCase {
    func testVersion() {
        XCTAssertEqual(SleepGuardCore.version, "1.0")
    }
}
