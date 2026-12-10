import XCTest
@testable import SleepGuardCore

/// 戒指每秒被問十幾次、每秒只更新一次：同一秒內完全相同的讀值只寫一列（2026-12-11 實測一列重複 8～17 次）。
final class NightLogDedupeTests: XCTestCase {
    let s: Double = 1_765_000_000
    let r = RingReading(state: 1, spo2: 97, motion: 2, heartRate: 70, battery: 80)

    func testSameSecondIdenticalReadingLoggedOnce() {
        var log = NightLog(startedAt: s)
        for dt in [0.1, 0.5, 0.9] { log.append(reading: r, at: s + dt) }
        log.append(reading: r, at: s + 1.2)                       // 下一秒 → 保留
        let r2 = RingReading(state: 1, spo2: 96, motion: 2, heartRate: 70, battery: 80)
        log.append(reading: r2, at: s + 1.4)                      // 值不同 → 保留
        log.append(reading: r, at: s + 1.6)                       // 和上一筆（r2）不同 → 保留
        XCTAssertEqual(log.rows.count, 4)
    }

    func testWattsRowBetweenDoesNotDefeatDedupe() {
        var log = NightLog(startedAt: s)
        log.append(reading: r, at: s + 0.1)
        log.append(watts: 18, at: s + 0.2)
        log.append(reading: r, at: s + 0.3)
        XCTAssertEqual(log.rows.count, 2)
    }

    func testBatteryOnlyChangeIsStillDuplicate() {
        var log = NightLog(startedAt: s)
        log.append(reading: r, at: s + 0.1)
        log.append(reading: RingReading(state: 1, spo2: 97, motion: 2, heartRate: 70, battery: 79), at: s + 0.2)
        XCTAssertEqual(log.rows.count, 1)
    }
}
