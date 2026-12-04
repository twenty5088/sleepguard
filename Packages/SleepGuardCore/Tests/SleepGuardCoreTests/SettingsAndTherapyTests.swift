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
        XCTAssertEqual(s.runWatts, 4.0); XCTAssertEqual(s.runSeconds, 10)
        XCTAssertEqual(s.stopWatts, 2.0); XCTAssertEqual(s.stopSeconds, 20)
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
}

final class TherapyDetectorTests: XCTestCase {
    func feed(_ d: inout TherapyDetector, _ w: Double?, from a: Int, to b: Int) -> TherapyState {
        var last = d.state
        for t in a...b { last = d.feed(watts: w, at: TimeInterval(t)) }
        return last
    }

    func testBecomesRunningAfterRunSeconds() {
        var d = TherapyDetector(settings: AlarmSettings())
        XCTAssertEqual(feed(&d, 5, from: 0, to: 9), .unknown)
        XCTAssertEqual(d.feed(watts: 5, at: 10), .running)
    }

    func testStopsAfterStopSeconds() {
        var d = TherapyDetector(settings: AlarmSettings())
        _ = feed(&d, 5, from: 0, to: 10)
        XCTAssertEqual(feed(&d, 1, from: 11, to: 30), .running)
        XCTAssertEqual(d.feed(watts: 1, at: 31), .stopped)
    }

    func testBriefDipStaysRunning() {
        var d = TherapyDetector(settings: AlarmSettings())
        _ = feed(&d, 5, from: 0, to: 10)
        _ = feed(&d, 1, from: 11, to: 15)
        XCTAssertEqual(feed(&d, 5, from: 16, to: 20), .running)
        XCTAssertEqual(feed(&d, 1, from: 21, to: 40), .running)
    }

    func testNeverRunningStaysUnknown() {
        var d = TherapyDetector(settings: AlarmSettings())
        XCTAssertEqual(feed(&d, 0, from: 0, to: 120), .unknown)
    }

    func testUnreachableAfterPlugLostSeconds() {
        var d = TherapyDetector(settings: AlarmSettings())
        _ = feed(&d, 5, from: 0, to: 10)
        XCTAssertEqual(feed(&d, nil, from: 11, to: 70), .running)
        XCTAssertEqual(d.feed(watts: nil, at: 71), .unreachable)
        XCTAssertEqual(d.feed(watts: 5, at: 72), .running)
    }

    func testRestartAfterStop() {
        var d = TherapyDetector(settings: AlarmSettings())
        _ = feed(&d, 5, from: 0, to: 10)
        _ = feed(&d, 0, from: 11, to: 31)
        XCTAssertEqual(d.state, .stopped)
        XCTAssertEqual(feed(&d, 5, from: 32, to: 41), .stopped)
        XCTAssertEqual(d.feed(watts: 5, at: 42), .running)
    }
}
