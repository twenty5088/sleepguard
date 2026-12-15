import XCTest
@testable import SleepGuardCore

/// 手機連線的呼吸器：把呼吸器自己的報告（AHI）寫進上傳的紀錄檔，電腦日報才讀得到（Kevin 2026-12-16）。
/// 數值皆為虛構。
final class MorningReportTests: XCTestCase {
    private let report = CpapReport(result: ["_OUD": 438, "_PIN": 1.2, "_ASC": 0.4, "_HSC": 0.8,
                                             "_CSC": 0.3, "_OSC": 0.1, "_LK9": 0.32])!

    func testCsvNoteUsesMachineKeys() {
        XCTAssertEqual(report.csvNote, "report:_OUD=438;_PIN=1.2;_ASC=0.4;_HSC=0.8;_CSC=0.3;_OSC=0.1;_LK9=0.32")
    }

    func testCsvNoteSkipsMissingValues() {
        let r = CpapReport(result: ["_OUD": 44, "_PIN": 0])!
        XCTAssertEqual(r.csvNote, "report:_OUD=44;_PIN=0")
    }

    func testLogWritesReportRowOnceWhileUnchanged() {
        var log = NightLog(startedAt: 0, tzOffsetSeconds: 28800)
        log.append(report: report, at: 10)
        log.append(report: report, at: 610)
        XCTAssertEqual(log.csv(), "time,spo2,hr,motion,state,watts,event\n"
                       + "1970-01-01T08:00:10+08:00,,,,,,report:_OUD=438;_PIN=1.2;_ASC=0.4;_HSC=0.8;_CSC=0.3;_OSC=0.1;_LK9=0.32\n")
        let changed = CpapReport(result: ["_OUD": 439, "_PIN": 1.2])!
        log.append(report: changed, at: 1210)
        XCTAssertTrue(log.csv().hasSuffix("1970-01-01T08:20:10+08:00,,,,,,report:_OUD=439;_PIN=1.2\n"))
    }

    func testSessionRecordsReportAndChartIgnoresIt() {
        var s = MonitorSession(settings: AlarmSettings())
        s.start(at: 0, tzOffsetSeconds: 28800)
        s.cpapReport(report, at: 5)
        XCTAssertTrue(s.log.csv().contains(",report:_OUD=438;"))
        let chart = NightChart.parse(csv: s.log.csv(), settings: AlarmSettings())
        XCTAssertTrue(chart.alarms.isEmpty)
    }

    // MARK: 早上補讀：確認呼吸器已停止送氣，才採用讀到的報告

    func testReaderAcceptsReportWhenMachineIsIdle() {
        var m = MorningReportReader()
        XCTAssertNil(m.report(report))
        XCTAssertEqual(m.sample(CpapSample(maskPressure: 0)), .accept(report))
    }

    func testReaderAcceptsReportArrivingAfterIdleSample() {
        var m = MorningReportReader()
        XCTAssertNil(m.sample(CpapSample(maskPressure: 0.3)))
        XCTAssertEqual(m.report(report), .accept(report))
    }

    func testReaderGivesUpWhileStillInTherapy() {
        var m = MorningReportReader()
        XCTAssertNil(m.report(report))
        XCTAssertEqual(m.sample(CpapSample(maskPressure: 6.4)), .therapyRunning)
    }

    func testReaderIgnoresSampleWithoutPressure() {
        var m = MorningReportReader()
        XCTAssertNil(m.report(report))
        XCTAssertNil(m.sample(CpapSample()))
    }

    // MARK: 早上補讀：要補哪一晚的檔

    func testTargetIsLatestNightOfThatMachineWithin18Hours() {
        let nights = [(name: "20261214-2135-abcd1234", endedAt: 30_000.0),
                      (name: "20261215-0619-abcd1234", endedAt: 31_000.0),
                      (name: "20261215-0619", endedAt: 31_000.0),
                      (name: "20261215-0619-ffff0000", endedAt: 31_000.0)]
        XCTAssertEqual(MorningReport.target(nights: nights, tag: "abcd1234", done: [], now: 31_000 + 3 * 3600),
                       "20261215-0619-abcd1234")
    }

    func testNoTargetWhenAlreadyDoneOrTooOld() {
        let nights = [(name: "20261215-0619-abcd1234", endedAt: 31_000.0)]
        XCTAssertNil(MorningReport.target(nights: nights, tag: "abcd1234", done: ["20261215-0619-abcd1234"], now: 32_000))
        XCTAssertNil(MorningReport.target(nights: nights, tag: "abcd1234", done: [], now: 31_000 + 19 * 3600))
        XCTAssertNil(MorningReport.target(nights: [], tag: "abcd1234", done: [], now: 32_000))
    }

    func testCsvLineForAppendingToSavedFile() {
        XCTAssertEqual(MorningReport.csvLine(report, at: 0, tzOffsetSeconds: 28800),
                       "1970-01-01T08:00:00+08:00,,,,,,report:_OUD=438;_PIN=1.2;_ASC=0.4;_HSC=0.8;_CSC=0.3;_OSC=0.1;_LK9=0.32\n")
    }
}
