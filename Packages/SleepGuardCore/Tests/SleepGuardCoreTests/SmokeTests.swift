import XCTest
@testable import SleepGuardCore

final class SmokeTests: XCTestCase {
    func testVersion() {
        XCTAssertEqual(SleepGuardInfo.version, "1.0")
    }
}
