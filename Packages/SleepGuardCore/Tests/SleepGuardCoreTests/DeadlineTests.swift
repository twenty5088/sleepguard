import Foundation
import XCTest
@testable import SleepGuardCore

/// 寫檔逾時：Google Drive 檔案提供者卡住時，上傳要在時限內回報失敗，不能一直卡著。
final class DeadlineTests: XCTestCase {
    func testReturnsValueWhenFast() async {
        let v = await Deadline.race(seconds: 2, fallback: -1) { 7 }
        XCTAssertEqual(v, 7)
    }

    func testReturnsFallbackWhenSlow() async {
        let start = Date()
        let v = await Deadline.race(seconds: 0.2, fallback: -1) {
            try? await Task.sleep(for: .seconds(3))
            return 7
        }
        XCTAssertEqual(v, -1)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.5)
    }

    /// 真正卡住的情況：同步阻塞（像 NSFileCoordinator 等不到檔案提供者），不理會取消。
    func testDoesNotWaitForBlockedWork() async {
        let start = Date()
        let v = await Deadline.race(seconds: 0.2, fallback: "逾時") {
            await Task.detached { Thread.sleep(forTimeInterval: 3); return "完成" }.value
        }
        XCTAssertEqual(v, "逾時")
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.5)
    }
}
