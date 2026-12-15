import XCTest
@testable import SleepGuardCore

/// 上傳的紀錄檔要寫「今晚誰戴血氧戒指」，電腦的日報才知道血氧是誰的（Kevin 2026-12-15）。
final class RingWearerLogTests: XCTestCase {
    func testCsvFirstRowNamesRingWearer() {
        var log = NightLog(startedAt: 0, tzOffsetSeconds: 28800)
        log.ringWearer = "太太"
        log.append(watts: 18.5, at: 2)
        XCTAssertEqual(log.csv(), "time,spo2,hr,motion,state,watts,event\n"
                       + "1970-01-01T08:00:00+08:00,,,,,,ringWearer:太太\n"
                       + "1970-01-01T08:00:02+08:00,,,,,18.5,\n")
    }

    func testNoWearerRowWhenRingOff() {
        var log = NightLog(startedAt: 0, tzOffsetSeconds: 28800)
        log.append(watts: 18.5, at: 2)
        XCTAssertFalse(log.csv().contains("ringWearer"))
    }

    func testSessionStartCarriesWearerIntoLog() {
        var s = MonitorSession(settings: AlarmSettings())
        s.start(at: 100, tzOffsetSeconds: 28800, ringWearer: "Kevin")
        XCTAssertEqual(s.log.ringWearer, "Kevin")
        s.start(at: 200, tzOffsetSeconds: 28800)
        XCTAssertNil(s.log.ringWearer)
    }

    func testWearerRowDoesNotBecomeChartEvent() {
        var log = NightLog(startedAt: 0, tzOffsetSeconds: 28800)
        log.ringWearer = "太太"
        log.append(reading: RingReading(state: 1, spo2: 97, motion: 0, heartRate: 70, battery: 80), at: 1)
        let chart = NightChart.parse(csv: log.csv(), settings: AlarmSettings())
        XCTAssertTrue(chart.alarms.isEmpty)
        XCTAssertEqual(chart.spo2.count, 1)
    }
}
