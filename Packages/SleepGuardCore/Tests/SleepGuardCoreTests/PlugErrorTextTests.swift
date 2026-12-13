import XCTest
@testable import SleepGuardCore

/// 插座連不到時，監控頁要顯示看得懂的白話，不是 -1004 這種代碼。
final class PlugErrorTextTests: XCTestCase {
    func testNotOnHomeWifiCodesSayJoinHomeWifi() {
        // -1004 連不到主機、-1003 找不到主機、-1009 沒有網路、-1005 連線中斷
        for code in [-1004, -1003, -1009, -1005] {
            XCTAssertEqual(PlugErrorText.network(code: code), "讀不到插座：手機要連家裡 Wi‑Fi", "code \(code)")
        }
    }

    func testTimeoutMentionsWifiAndIP() {
        XCTAssertEqual(PlugErrorText.network(code: -1001), "讀不到插座（逾時）：請確認家裡 Wi‑Fi 與插座 IP")
    }

    func testOtherCodesStillReadable() {
        let s = PlugErrorText.network(code: -1200)
        XCTAssertTrue(s.hasPrefix("讀不到插座"), s)
        XCTAssertTrue(s.contains("-1200"), s)
        XCTAssertFalse(s.contains("網路錯誤："), s)
    }
}
