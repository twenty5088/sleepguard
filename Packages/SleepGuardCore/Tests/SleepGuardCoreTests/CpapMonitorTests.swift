import Foundation
import XCTest
@testable import SleepGuardCore

private func cs(_ p: Double?, leak: Double? = 0.1, rr: Double? = 14, tv: Double? = 0.45, mv: Double? = 6.3) -> CpapSample {
    CpapSample(maskPressure: p, leak: leak, respRate: rr, tidalVolume: tv, minuteVent: mv)
}

final class CpapDetectorTests: XCTestCase {
    func feed(_ d: inout CpapDetector, _ s: CpapSample, from a: Int, to b: Int, step: Int = 2) -> CpapState {
        var st = d.state
        for t in stride(from: a, through: b, by: step) { st = d.feed(s, at: Double(t)) }
        return st
    }

    func testRunningAfterTenSecondsOfPressure() {
        var d = CpapDetector(settings: AlarmSettings(), startedAt: 0)
        XCTAssertEqual(feed(&d, cs(8), from: 0, to: 8), .unknown)
        XCTAssertEqual(feed(&d, cs(8), from: 10, to: 10), .running)
    }

    func testLeakingAfterFifteenSecondsOfLargeLeak() {
        var d = CpapDetector(settings: AlarmSettings(), startedAt: 0)
        _ = feed(&d, cs(8), from: 0, to: 10)
        XCTAssertEqual(feed(&d, cs(8, leak: 1.5), from: 12, to: 26), .running)
        XCTAssertEqual(feed(&d, cs(8, leak: 1.5), from: 28, to: 28), .leaking)
        // 恢復要漏氣低於門檻 8 成、持續 10 秒（審查 I2：避免一呼一吸就宣告恢復）。
        XCTAssertEqual(feed(&d, cs(8, leak: 0.2), from: 30, to: 38), .leaking)
        XCTAssertEqual(feed(&d, cs(8, leak: 0.2), from: 40, to: 40), .running)
        // 漏氣沒有數值時維持原判斷。
        _ = feed(&d, cs(8, leak: 1.5), from: 42, to: 58)
        XCTAssertEqual(feed(&d, cs(8, leak: nil), from: 60, to: 60), .leaking)
    }

    /// 審查 I2：漏氣在門檻 8 成～門檻之間來回，不算恢復、也不重新計時。
    func testLeakRecoveryHasHysteresis() {
        var d = CpapDetector(settings: AlarmSettings(), startedAt: 0)
        _ = feed(&d, cs(8), from: 0, to: 10)
        XCTAssertEqual(feed(&d, cs(8, leak: 1.5), from: 12, to: 28), .leaking)
        for t in stride(from: 30, through: 90, by: 4) {
            XCTAssertEqual(d.feed(cs(8, leak: 0.9), at: Double(t)), .leaking)
            XCTAssertEqual(d.feed(cs(8, leak: 0.5), at: Double(t + 2)), .leaking)
        }
    }

    /// 審查 I3：資料中斷超過 10 秒後，各計時重來（兩筆零星漏氣不能湊成警報）。
    func testGapResetsTimers() {
        var d = CpapDetector(settings: AlarmSettings(), startedAt: 0)
        _ = feed(&d, cs(8), from: 0, to: 10)
        XCTAssertEqual(d.feed(cs(8, leak: 1.5), at: 12), .running)
        XCTAssertEqual(d.feed(cs(8, leak: 1.5), at: 40), .running)
        XCTAssertEqual(feed(&d, cs(8, leak: 1.5), from: 42, to: 54), .running)
        XCTAssertEqual(d.feed(cs(8, leak: 1.5), at: 56), .leaking)
        // 送氣判定也一樣：中斷後重新累積 10 秒。
        var e = CpapDetector(settings: AlarmSettings(), startedAt: 0)
        _ = e.feed(cs(8), at: 0)
        XCTAssertEqual(e.feed(cs(8), at: 30), .unknown)
        XCTAssertEqual(e.feed(cs(8), at: 40), .running)
    }

    /// 審查 C1：送氣中突然完全沒資料（停機後機器不再傳、或連線斷掉）30 秒，算停止治療。
    func testSilenceWhileRunningCountsAsStopped() {
        var d = CpapDetector(settings: AlarmSettings(), startedAt: 0)
        _ = feed(&d, cs(8), from: 0, to: 20)
        XCTAssertEqual(d.check(at: 49), .running)
        XCTAssertEqual(d.check(at: 50), .stopped)
        XCTAssertEqual(d.check(at: 80), .unreachable)
        // 資料回來：維持停止，直到重新送氣 10 秒。
        XCTAssertEqual(d.feed(cs(8), at: 82), .stopped)
        XCTAssertEqual(feed(&d, cs(8), from: 84, to: 92), .running)
        // 還沒開始送氣時沒資料：不算停止（只會斷線）。
        var e = CpapDetector(settings: AlarmSettings(), startedAt: 0)
        XCTAssertEqual(e.check(at: 59), .unknown)
    }

    /// 審查 M7：極端或非數值不能讓 App 當掉，一律當作沒有數值。
    func testExtremeValuesBecomeNil() {
        let s = CpapStream.samples(fromParams: ["data": [["_MKF": [3.4e38]], ["_LKF": [-1e300]], ["_RR2": [14]]]])
        XCTAssertEqual(s.count, 1)
        XCTAssertNil(s[0].sample.maskPressure)
        XCTAssertNil(s[0].sample.leak)
        XCTAssertEqual(s[0].sample.respRate, 14)
        XCTAssertNil(As11Message.parse(Array(#"{"jsonrpc":"2.0","id":1e300,"result":{}}"#.utf8)).flatMap { m -> Int? in
            if case .response(let id, _, _) = m { return id } else { return nil }
        })
    }

    func testLeakBeforeRunningIsIgnored() {
        var d = CpapDetector(settings: AlarmSettings(), startedAt: 0)
        XCTAssertEqual(feed(&d, cs(1, leak: 2.0), from: 0, to: 40), .unknown)
    }

    func testStoppedAfterPressureDropsOrGoesNull() {
        var d = CpapDetector(settings: AlarmSettings(), startedAt: 0)
        _ = feed(&d, cs(8), from: 0, to: 10)
        XCTAssertEqual(feed(&d, cs(nil, leak: nil, rr: nil, tv: nil, mv: nil), from: 12, to: 26), .running)
        XCTAssertEqual(feed(&d, cs(nil, leak: nil, rr: nil, tv: nil, mv: nil), from: 28, to: 28), .stopped)
        // 重新送氣。
        XCTAssertEqual(feed(&d, cs(8), from: 30, to: 40), .running)
        // 2～3 cmH2O 之間：不算停止也不重新計時（遲滯）。
        XCTAssertEqual(feed(&d, cs(2.5), from: 42, to: 80), .running)
    }

    func testUnreachableWithoutDataThenRecovers() {
        var d = CpapDetector(settings: AlarmSettings(), startedAt: 0)
        XCTAssertEqual(d.check(at: 59), .unknown)
        XCTAssertEqual(d.check(at: 60), .unreachable)
        XCTAssertEqual(d.feed(cs(8), at: 61), .unknown)
        _ = feed(&d, cs(8), from: 63, to: 71)
        XCTAssertEqual(d.check(at: 100), .running)
        XCTAssertEqual(d.check(at: 131), .unreachable)
        // 送氣中斷線 60 秒：先判定停止（審查 C1），資料回來後重新送氣 10 秒才算送氣中。
        XCTAssertEqual(d.feed(cs(8), at: 132), .stopped)
        XCTAssertEqual(feed(&d, cs(8), from: 134, to: 142), .running)
    }
}

final class CpapAlarmTests: XCTestCase {
    func settings() -> AlarmSettings {
        var s = AlarmSettings()
        s.ringEnabled = false
        s.cpapEnabled = true
        return s
    }

    func run(_ m: inout MonitorSession, _ s: CpapSample, from a: Int, to b: Int) -> [MonitorAction] {
        var out: [MonitorAction] = []
        for t in stride(from: a, through: b, by: 2) {
            out += m.cpapSample(s, at: Double(t))
            out += m.tick(at: Double(t))
        }
        return out
    }

    func titles(_ a: [MonitorAction]) -> [String] {
        a.compactMap { if case .notify(let t, _) = $0 { return t }; return nil }
    }

    func testKindsLevelsAndTitles() {
        XCTAssertEqual(AlarmKind.cpapMaskOff.level, .urgent)
        XCTAssertEqual(AlarmKind.cpapStopped.level, .urgent)
        XCTAssertEqual(AlarmKind.cpapLost.level, .warning)
        XCTAssertEqual(AlarmKind.cpapMaskOff.title, "面罩大量漏氣（可能拔面罩）")
        XCTAssertEqual(AlarmKind.cpapStopped.title, "呼吸器停止治療（可能拔面罩）")
        XCTAssertEqual(AlarmKind.cpapLost.title, "呼吸器藍牙斷線")
    }

    func testMaskLeakRaisesUrgentAlarmAfterWarmup() {
        var m = MonitorSession(settings: settings())
        m.start(at: 0)
        _ = run(&m, cs(8), from: 0, to: 70)
        XCTAssertEqual(m.snapshot.cpap, .running)
        XCTAssertEqual(m.snapshot.lastCpap?.maskPressure, 8)
        let out = run(&m, cs(8, leak: 1.6), from: 72, to: 90)
        XCTAssertTrue(titles(out).contains("面罩大量漏氣（可能拔面罩）"))
        XCTAssertTrue(out.contains(.startAlarmSound(.urgent)))
        XCTAssertEqual(m.snapshot.ringing, [.cpapMaskOff])
        let back = run(&m, cs(8, leak: 0.2), from: 92, to: 104)
        XCTAssertTrue(titles(back).contains("已恢復：面罩大量漏氣（可能拔面罩）"))
    }

    func testTherapyStopRaisesUrgentAlarm() {
        var m = MonitorSession(settings: settings())
        m.start(at: 0)
        _ = run(&m, cs(8), from: 0, to: 70)
        let out = run(&m, cs(0.4, leak: nil), from: 72, to: 90)
        XCTAssertTrue(titles(out).contains("呼吸器停止治療（可能拔面罩）"))
        XCTAssertEqual(m.snapshot.cpap, .stopped)
    }

    func testLostBluetoothRaisesWarningAndNotStartedUsesCpap() {
        var s = settings()
        s.therapyNotStartedSeconds = 120
        var m = MonitorSession(settings: s)
        m.start(at: 0)
        var out: [MonitorAction] = []
        for t in 0...130 { out += m.tick(at: Double(t)) }
        XCTAssertTrue(titles(out).contains("呼吸器藍牙斷線"))
        XCTAssertTrue(titles(out).contains("呼吸器尚未開始送氣"))
        XCTAssertEqual(m.snapshot.cpap, .unreachable)
        let back = run(&m, cs(8), from: 132, to: 144)
        XCTAssertTrue(titles(back).contains("已恢復：呼吸器藍牙斷線"))
        XCTAssertTrue(titles(back).contains("已恢復：呼吸器尚未開始送氣"))
    }

    /// 審查 C1：送氣中資料完全中斷，要發緊急「停止治療」警報，不能只有斷線的一般警報。
    func testSilenceDuringTherapyRaisesUrgentStop() {
        var m = MonitorSession(settings: settings())
        m.start(at: 0)
        _ = run(&m, cs(8), from: 0, to: 70)
        var out: [MonitorAction] = []
        for t in 71...110 { out += m.tick(at: Double(t)) }
        XCTAssertTrue(titles(out).contains("呼吸器停止治療（可能拔面罩）"))
        XCTAssertTrue(out.contains(.startAlarmSound(.urgent)))
    }

    func testCpapIgnoredWhenDisabled() {
        var s = settings()
        s.cpapEnabled = false
        var m = MonitorSession(settings: s)
        m.start(at: 0)
        XCTAssertTrue(run(&m, cs(8, leak: 3), from: 0, to: 200).isEmpty)
        XCTAssertEqual(m.snapshot.cpap, .unknown)
    }

    func testOldSettingsJSONGetsCpapDefaults() throws {
        let s = try JSONDecoder().decode(AlarmSettings.self, from: Data("{\"ringEnabled\":true}".utf8))
        XCTAssertFalse(s.cpapEnabled)
        XCTAssertEqual(s.cpapRunPressure, 3)
        XCTAssertEqual(s.cpapStopPressure, 2)
        XCTAssertEqual(s.cpapLeakHigh, 1.0)
        XCTAssertEqual(s.cpapLeakSeconds, 15)
        XCTAssertEqual(s.cpapStopSeconds, 15)
        XCTAssertEqual(s.cpapRunSeconds, 10)
        XCTAssertEqual(s.cpapLostSeconds, 60)
        var t = AlarmSettings()
        t.cpapEnabled = true
        t.cpapLeakHigh = 0.7
        XCTAssertEqual(try JSONDecoder().decode(AlarmSettings.self, from: JSONEncoder().encode(t)), t)
    }
}

final class CpapLogTests: XCTestCase {
    func testCsvUnchangedWithoutCpap() {
        var log = NightLog(startedAt: 0, tzOffsetSeconds: 28800)
        log.append(watts: 18.5, at: 2)
        XCTAssertEqual(log.csv(), "time,spo2,hr,motion,state,watts,event\n1970-01-01T08:00:02+08:00,,,,,18.5,\n")
    }

    func testCsvAddsCpapColumns() {
        var log = NightLog(startedAt: 0, tzOffsetSeconds: 28800)
        log.append(watts: 18.5, at: 2)
        log.append(cpap: cs(8.46, leak: 0.125, rr: 14, tv: 0.452, mv: nil), at: 4)
        let lines = log.csv().split(separator: "\n").map(String.init)
        XCTAssertEqual(lines[0], "time,spo2,hr,motion,state,watts,event,pressure,leak,rr,tv,mv")
        XCTAssertEqual(lines[1], "1970-01-01T08:00:02+08:00,,,,,18.5,")
        XCTAssertEqual(lines[2], "1970-01-01T08:00:04+08:00,,,,,,,8.46,0.125,14,0.452,")
    }

    func csvNight() -> String {
        var log = NightLog(startedAt: 0, tzOffsetSeconds: 28800)
        // 0–598 秒送氣（漏氣 0.1→0.3），600–700 秒停機，中間一次面罩漏氣警報。
        for t in stride(from: 0, to: 600, by: 2) {
            log.append(cpap: cs(8, leak: t < 300 ? 0.1 : 0.3, rr: t < 300 ? 12 : 16, tv: 0.5, mv: 6), at: Double(t))
        }
        log.append(event: .raised(.cpapMaskOff, detail: ""), at: 400)
        for t in stride(from: 600, through: 700, by: 2) { log.append(cpap: cs(0, leak: nil, rr: nil, tv: nil, mv: nil), at: Double(t)) }
        return log.csv()
    }

    func testChartHasLeakAndRespRateAndTherapyFromPressure() {
        let c = NightChart.parse(csv: csvNight(), settings: AlarmSettings())
        XCTAssertEqual(c.leak.first?.value, 0.1)
        XCTAssertEqual(c.leak.last?.value, 0.3)
        XCTAssertEqual(c.leak.count, 20)
        XCTAssertEqual(c.respRate.first?.value, 12)
        XCTAssertEqual(c.respRate.last?.value, 16)
        XCTAssertEqual(c.therapy(at: 100), .running)
        XCTAssertEqual(c.therapy(at: 650), .stopped)
        XCTAssertEqual(c.alarms.map(\.kind), [.cpapMaskOff])
    }

    func testNightSummary() throws {
        let s = try XCTUnwrap(NightChart.parse(csv: csvNight(), settings: AlarmSettings()).cpapSummary)
        XCTAssertEqual(s.usageSeconds, 600, accuracy: 2)
        XCTAssertEqual(s.maskOffAlarms, 1)
        XCTAssertEqual(s.stopAlarms, 0)
        XCTAssertEqual(try XCTUnwrap(s.leakMedian), 0.3, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(s.leak95), 0.3, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(s.respRateMean), 14, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(s.tidalVolumeML), 500, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(s.minuteVentMean), 6, accuracy: 0.01)
    }

    func testNoSummaryWithoutCpap() {
        var log = NightLog(startedAt: 0)
        log.append(watts: 18, at: 1)
        log.append(watts: 18, at: 2)
        XCTAssertNil(NightChart.parse(csv: log.csv(), settings: AlarmSettings()).cpapSummary)
    }
}
