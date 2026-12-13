import XCTest
@testable import SleepGuardCore

/// 手機藍牙連呼吸器：「連線中」容易被看成「已連上」，要寫成「嘗試連線中」；
/// 等太久（呼吸器正被家裡電腦或別支手機連著）要說清楚連不上。
final class CpapConnectTextTests: XCTestCase {
    func testTryingTextIsNotConnected() {
        XCTAssertEqual(CpapConnectText.trying, "嘗試連線中…")
    }

    func testShortWaitKeepsTrying() {
        XCTAssertNil(CpapConnectText.afterWaiting(seconds: 0))
        XCTAssertNil(CpapConnectText.afterWaiting(seconds: 29.9))
    }

    func testLongWaitSaysWhy() {
        let s = "連不上：呼吸器可能正被家裡電腦或其他手機連著"
        XCTAssertEqual(CpapConnectText.afterWaiting(seconds: 30), s)
        XCTAssertEqual(CpapConnectText.afterWaiting(seconds: 600), s)
    }
}
