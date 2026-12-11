import XCTest
@testable import SleepGuardCore

/// App 在監控中被 iOS 關掉或當掉：下次開啟時提示，並在紀錄檔尾端標記中斷點。
final class MonitorInterruptionTests: XCTestCase {
    private let tz = 28800

    func testNoticeWithLastSave() {
        let start = NightLog.parseISO("2026-12-10T21:35:10+08:00")!
        let last = NightLog.parseISO("2026-12-11T02:28:40+08:00")!
        XCTAssertEqual(MonitorInterruption.notice(startedAt: start, lastSavedAt: last, tzOffsetSeconds: tz),
                       "上次監控意外中斷：12/10 21:35 開始，最後紀錄到 12/11 02:28，之後沒有紀錄、也不會響警報。")
    }

    func testNoticeWithoutRecord() {
        XCTAssertEqual(MonitorInterruption.notice(startedAt: nil, lastSavedAt: nil, tzOffsetSeconds: tz),
                       "上次監控意外中斷，沒有留下紀錄。")
    }

    func testCsvLineMarksInterruptionAtLastSave() {
        let last = NightLog.parseISO("2026-12-11T02:28:40+08:00")!
        XCTAssertEqual(MonitorInterruption.csvLine(at: last, tzOffsetSeconds: tz),
                       "2026-12-11T02:28:40+08:00,,,,,,interrupted\n")
    }
}
