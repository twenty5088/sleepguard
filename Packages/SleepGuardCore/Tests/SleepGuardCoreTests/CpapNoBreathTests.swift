import Foundation
import XCTest
@testable import SleepGuardCore

/// 2026-12-17：鼻枕離開鼻孔、面罩仍在臉上 → 呼吸器照常送氣（壓力不掉、漏氣不高），但呼吸次數變 0。
/// 規則：送氣中、呼吸次數 < cpapRrLow（預設 6 次/分）連續 cpapRrLowSeconds（預設 60 秒）＝量不到呼吸；
/// 呼吸次數 ≥ cpapRrLow + 2 連續 10 秒才恢復。
private func cs(_ p: Double?, leak: Double? = 0.0, rr: Double? = 14) -> CpapSample {
    CpapSample(maskPressure: p, leak: leak, respRate: rr, tidalVolume: rr == 0 ? 0 : 0.34, minuteVent: rr == 0 ? 0.2 : 4.8)
}

final class CpapNoBreathDetectorTests: XCTestCase {
    func feed(_ d: inout CpapDetector, _ s: CpapSample, from a: Int, to b: Int) -> Bool {
        for t in stride(from: a, through: b, by: 2) { _ = d.feed(s, at: Double(t)) }
        return d.noBreath
    }

    func running() -> CpapDetector {
        var d = CpapDetector(settings: AlarmSettings(), startedAt: 0)
        _ = feed(&d, cs(6), from: 0, to: 10)
        XCTAssertEqual(d.state, .running)
        return d
    }

    func testDefaults() {
        let s = AlarmSettings()
        XCTAssertEqual(s.cpapRrLow, 6)
        XCTAssertEqual(s.cpapRrLowSeconds, 60)
    }

    func testRaisedAfterSixtySecondsOfZeroBreaths() {
        var d = running()
        XCTAssertFalse(feed(&d, cs(5.4, rr: 0), from: 12, to: 70))   // 58 秒
        XCTAssertTrue(feed(&d, cs(5.4, rr: 0), from: 72, to: 72))    // 60 秒
        XCTAssertEqual(d.state, .running)                            // 送氣狀態不變（不是停止、不是漏氣）
    }

    func testRecoveryNeedsEightBreathsForTenSeconds() {
        var d = running()
        XCTAssertTrue(feed(&d, cs(5.4, rr: 0), from: 12, to: 72))
        // 6～8 之間：不算恢復（遲滯）。
        XCTAssertTrue(feed(&d, cs(6, rr: 7), from: 74, to: 120))
        XCTAssertTrue(feed(&d, cs(6, rr: 14), from: 122, to: 130))  // 8 秒
        XCTAssertFalse(feed(&d, cs(6, rr: 14), from: 132, to: 132)) // 10 秒
    }

    func testNormalBreathingInterruptsTheCount() {
        var d = running()
        XCTAssertFalse(feed(&d, cs(5.4, rr: 0), from: 12, to: 60))
        XCTAssertFalse(feed(&d, cs(6, rr: 14), from: 62, to: 62))
        XCTAssertFalse(feed(&d, cs(5.4, rr: 0), from: 64, to: 120))  // 重新起算，56 秒
        XCTAssertTrue(feed(&d, cs(5.4, rr: 0), from: 122, to: 124))
    }

    func testNotRaisedBeforeRunningOrWhenStopped() {
        var d = CpapDetector(settings: AlarmSettings(), startedAt: 0)
        XCTAssertFalse(feed(&d, cs(1, rr: 0), from: 0, to: 200))     // 沒在送氣
        var e = running()
        XCTAssertFalse(feed(&e, cs(nil, leak: nil, rr: 0), from: 12, to: 200))
        XCTAssertEqual(e.state, .stopped)
    }

    func testStopClearsNoBreath() {
        var d = running()
        XCTAssertTrue(feed(&d, cs(5.4, rr: 0), from: 12, to: 72))
        XCTAssertFalse(feed(&d, cs(nil, leak: nil, rr: nil), from: 74, to: 100))
        XCTAssertEqual(d.state, .stopped)
    }

    /// 呼吸次數沒有數值：不累積也不歸零。
    func testMissingRateHoldsTimer() {
        var d = running()
        XCTAssertFalse(feed(&d, cs(5.4, rr: 0), from: 12, to: 40))
        XCTAssertFalse(feed(&d, cs(5.4, rr: nil), from: 42, to: 50))
        XCTAssertTrue(feed(&d, cs(5.4, rr: 0), from: 52, to: 72))
    }

    func testGapResetsTimer() {
        var d = running()
        XCTAssertFalse(feed(&d, cs(5.4, rr: 0), from: 12, to: 60))
        // 中斷 20 秒（> 10 秒）：從 80 秒重新起算，到 138 秒（58 秒）仍不算，140 秒才算。
        XCTAssertFalse(feed(&d, cs(5.4, rr: 0), from: 80, to: 138))
        XCTAssertTrue(feed(&d, cs(5.4, rr: 0), from: 140, to: 140))
    }

    func testCustomThreshold() {
        var s = AlarmSettings()
        s.cpapRrLow = 4
        s.cpapRrLowSeconds = 30
        var d = CpapDetector(settings: s, startedAt: 0)
        _ = feed(&d, cs(6), from: 0, to: 10)
        XCTAssertFalse(feed(&d, cs(6, rr: 5), from: 12, to: 100))    // 5 ≥ 4，不算
        XCTAssertTrue(feed(&d, cs(6, rr: 3), from: 102, to: 132))
    }

    func testOldSettingsGetDefaults() throws {
        let old = #"{"cpapEnabled":true,"cpapLeakHigh":1.0}"#.data(using: .utf8)!
        let s = try JSONDecoder().decode(AlarmSettings.self, from: old)
        XCTAssertEqual(s.cpapRrLow, 6)
        XCTAssertEqual(s.cpapRrLowSeconds, 60)
        var t = AlarmSettings(); t.cpapRrLow = 5; t.cpapRrLowSeconds = 90
        let back = try JSONDecoder().decode(AlarmSettings.self, from: JSONEncoder().encode(t))
        XCTAssertEqual(back.cpapRrLow, 5)
        XCTAssertEqual(back.cpapRrLowSeconds, 90)
    }
}

final class CpapNoBreathAlarmTests: XCTestCase {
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

    func testKindIsUrgentCpapAlarm() {
        XCTAssertEqual(AlarmKind.cpapNoBreath.level, .urgent)
        XCTAssertEqual(AlarmKind.cpapNoBreath.title, "送氣中但量不到呼吸（面罩可能移位）")
        XCTAssertTrue(AlarmKind.cpapKinds.contains(.cpapNoBreath))
    }

    func testRingsUrgentAndRecovers() {
        var m = MonitorSession(settings: settings(), label: "兒子")
        m.start(at: 0)
        _ = run(&m, cs(6), from: 0, to: 120)
        let before = run(&m, cs(5.4, rr: 0), from: 122, to: 178)
        XCTAssertFalse(titles(before).contains { $0.contains("量不到呼吸") })
        let raised = run(&m, cs(5.4, rr: 0), from: 180, to: 184)
        XCTAssertTrue(titles(raised).contains("兒子：送氣中但量不到呼吸（面罩可能移位）"))
        XCTAssertTrue(raised.contains(.startAlarmSound(.urgent)))
        XCTAssertEqual(m.snapshot.ringing, [.cpapNoBreath])
        XCTAssertFalse(m.snapshot.active.contains(.cpapMaskOff))
        XCTAssertFalse(m.snapshot.active.contains(.cpapStopped))
        let back = run(&m, cs(6, rr: 14), from: 186, to: 200)
        XCTAssertTrue(titles(back).contains { $0.hasPrefix("已恢復") && $0.contains("量不到呼吸") })
        XCTAssertTrue(m.snapshot.active.isEmpty)
        XCTAssertTrue(m.log.csv().contains("cpapNoBreath"))
    }

    func testMutedOnlyLogs() {
        var m = MonitorSession(settings: settings(), muted: AlarmKind.cpapKinds)
        m.start(at: 0)
        _ = run(&m, cs(6), from: 0, to: 120)
        let out = run(&m, cs(5.4, rr: 0), from: 122, to: 200)
        XCTAssertTrue(titles(out).isEmpty)
        XCTAssertFalse(out.contains(.startAlarmSound(.urgent)))
        XCTAssertTrue(m.snapshot.active.contains(.cpapNoBreath))
        XCTAssertTrue(m.log.csv().contains("cpapNoBreath"))
    }
}
