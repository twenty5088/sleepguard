import Foundation
import XCTest
@testable import SleepGuardCore

final class SettingsTests: XCTestCase {
    func testDefaultsMatchSpec() {
        let s = AlarmSettings()
        XCTAssertTrue(s.ringEnabled)
        XCTAssertFalse(s.plugEnabled)
        XCTAssertEqual(s.warmupSeconds, 60)
        XCTAssertEqual(s.spo2Low, 90); XCTAssertEqual(s.spo2LowSeconds, 10)
        XCTAssertEqual(s.spo2Crit, 85); XCTAssertEqual(s.spo2CritSeconds, 5)
        XCTAssertEqual(s.spo2RecoverMargin, 2); XCTAssertEqual(s.recoverSeconds, 10)
        XCTAssertEqual(s.hrLow, 50); XCTAssertEqual(s.hrHigh, 150); XCTAssertEqual(s.hrSeconds, 15); XCTAssertEqual(s.hrRecoverMargin, 5)
        XCTAssertEqual(s.ringOffSeconds, 30); XCTAssertEqual(s.ringWornRecoverSeconds, 5); XCTAssertEqual(s.ringLostSeconds, 30)
        XCTAssertEqual(s.plugLostSeconds, 60); XCTAssertEqual(s.therapyNotStartedSeconds, 600)
        // 2026-12-09 實測 AirCurve 11 + P110M：待機 2.5–3.6 W，送氣 18–70 W（剛啟動 6.7 W）。
        XCTAssertEqual(s.runWatts, 10.0); XCTAssertEqual(s.runSeconds, 10)
        XCTAssertEqual(s.stopWatts, 5.0); XCTAssertEqual(s.stopSeconds, 20)
        XCTAssertEqual(s.plugPollSeconds, 5)
        XCTAssertEqual(s.repeatUrgentSeconds, 120); XCTAssertEqual(s.repeatWarningSeconds, 300)
        XCTAssertEqual(s.phoneBatteryLow, 0.30); XCTAssertEqual(s.ringBatteryLow, 15)
        XCTAssertEqual(s.logRetentionNights, 30)
    }

    func testDecodeEmptyGivesDefaults() throws {
        XCTAssertEqual(try JSONDecoder().decode(AlarmSettings.self, from: Data("{}".utf8)), AlarmSettings())
    }

    func testDecodePartialKeepsOthers() throws {
        let s = try JSONDecoder().decode(AlarmSettings.self, from: Data(#"{"spo2Low":88,"plugEnabled":true}"#.utf8))
        XCTAssertEqual(s.spo2Low, 88)
        XCTAssertTrue(s.plugEnabled)
        XCTAssertEqual(s.spo2Crit, 85)
    }

    func testRoundTrip() throws {
        var s = AlarmSettings()
        s.hrHigh = 140
        s.stopWatts = 1.5
        XCTAssertEqual(try JSONDecoder().decode(AlarmSettings.self, from: JSONEncoder().encode(s)), s)
    }

    /// v7 存下的舊預設 4 W / 2 W 在實機上偵測不到拔面罩（待機就有 3 W），讀取時要換成新預設。
    func testOldPowerDefaultsAreMigrated() throws {
        let s = try JSONDecoder().decode(AlarmSettings.self,
                                         from: Data(#"{"runWatts":4,"stopWatts":2,"plugEnabled":true}"#.utf8))
        XCTAssertEqual(s.runWatts, 10.0)
        XCTAssertEqual(s.stopWatts, 5.0)
        XCTAssertTrue(s.plugEnabled)
    }

    func testCustomPowerThresholdsAreKept() throws {
        let s = try JSONDecoder().decode(AlarmSettings.self, from: Data(#"{"runWatts":6,"stopWatts":2}"#.utf8))
        XCTAssertEqual(s.runWatts, 6.0)
        XCTAssertEqual(s.stopWatts, 2.0)
    }
}

final class TherapyCalibrationTests: XCTestCase {
    func testMeasuredRunningSamples() throws {
        // 實測送氣中（已過啟動）的讀值
        let s = try XCTUnwrap(TherapyCalibration.suggest(runningSamples: [25.2, 26.4, 50.9, 27.3, 64.3, 27.2]))
        XCTAssertEqual(s.stopWatts, 5.0)
        XCTAssertEqual(s.runWatts, 12.6)
    }

    func testLowRunningKeepsGapAboveStop() throws {
        let s = try XCTUnwrap(TherapyCalibration.suggest(runningSamples: [6.0, 7.0]))
        XCTAssertEqual(s.stopWatts, 5.0)
        XCTAssertEqual(s.runWatts, 7.0)
    }

    func testHighRunningScales() throws {
        let s = try XCTUnwrap(TherapyCalibration.suggest(runningSamples: [80, 90]))
        XCTAssertEqual(s.stopWatts, 16.0)
        XCTAssertEqual(s.runWatts, 40.0)
    }

    func testEmptyGivesNil() {
        XCTAssertNil(TherapyCalibration.suggest(runningSamples: []))
    }
}

final class TherapyDetectorTests: XCTestCase {
    static let running = 25.0   // 實測送氣中最低約 25 W
    static let standby = 3.0    // 實測待機 2.5–3.6 W

    func feed(_ d: inout TherapyDetector, _ w: Double?, from a: Int, to b: Int) -> TherapyState {
        var last = d.state
        for t in a...b { last = d.feed(watts: w, at: TimeInterval(t)) }
        return last
    }

    func testBecomesRunningAfterRunSeconds() {
        var d = TherapyDetector(settings: AlarmSettings())
        XCTAssertEqual(feed(&d, Self.running, from: 0, to: 9), .unknown)
        XCTAssertEqual(d.feed(watts: Self.running, at: 10), .running)
    }

    func testStopsAfterStopSeconds() {
        var d = TherapyDetector(settings: AlarmSettings())
        _ = feed(&d, Self.running, from: 0, to: 10)
        XCTAssertEqual(feed(&d, Self.standby, from: 11, to: 30), .running)
        XCTAssertEqual(d.feed(watts: Self.standby, at: 31), .stopped)
    }

    func testBriefDipStaysRunning() {
        var d = TherapyDetector(settings: AlarmSettings())
        _ = feed(&d, Self.running, from: 0, to: 10)
        _ = feed(&d, Self.standby, from: 11, to: 15)
        XCTAssertEqual(feed(&d, Self.running, from: 16, to: 20), .running)
        XCTAssertEqual(feed(&d, Self.standby, from: 21, to: 40), .running)
    }

    func testStandbyNeverCountsAsRunning() {
        var d = TherapyDetector(settings: AlarmSettings())
        XCTAssertEqual(feed(&d, 3.6, from: 0, to: 120), .unknown)
    }

    /// 2026-12-09 實測序列（每 3 秒一筆）：待機 → 按開始鍵送氣。
    func testMeasuredStartTrace() {
        var d = TherapyDetector(settings: AlarmSettings())
        let trace = [2.9, 2.7, 3.1, 2.9, 6.7, 7.7, 18.3, 25.2, 26.4, 26.0, 28.2, 29.6, 38.2, 50.9, 27.3, 53.4]
        var states: [TherapyState] = []
        for (i, w) in trace.enumerated() { states.append(d.feed(watts: w, at: TimeInterval(i * 3))) }
        XCTAssertEqual(states.prefix(6).filter { $0 == .running }.count, 0)
        XCTAssertEqual(states.last, .running)
    }

    func testUnreachableAfterPlugLostSeconds() {
        var d = TherapyDetector(settings: AlarmSettings())
        _ = feed(&d, Self.running, from: 0, to: 10)
        XCTAssertEqual(feed(&d, nil, from: 11, to: 70), .running)
        XCTAssertEqual(d.feed(watts: nil, at: 71), .unreachable)
        XCTAssertEqual(d.feed(watts: Self.running, at: 72), .running)
    }

    func testRestartAfterStop() {
        var d = TherapyDetector(settings: AlarmSettings())
        _ = feed(&d, Self.running, from: 0, to: 10)
        _ = feed(&d, Self.standby, from: 11, to: 31)
        XCTAssertEqual(d.state, .stopped)
        XCTAssertEqual(feed(&d, Self.running, from: 32, to: 41), .stopped)
        XCTAssertEqual(d.feed(watts: Self.running, at: 42), .running)
    }
}
