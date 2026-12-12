import XCTest
@testable import SleepGuardCore
import SleepGuardFakes

final class MonitorSessionTests: XCTestCase {
    func r(_ spo2: Int, state: UInt8 = 1) -> RingReading {
        RingReading(state: state, spo2: spo2, motion: 10, heartRate: 80, battery: 80)
    }

    func feed(_ s: inout MonitorSession, _ reading: RingReading, from a: Int, to b: Int) -> [MonitorAction] {
        var out: [MonitorAction] = []
        for t in a...b { out += s.ringReading(reading, at: TimeInterval(t)) }
        return out
    }

    func testLowSpO2ProducesSoundAndNotify() {
        var s = MonitorSession(settings: AlarmSettings())
        s.start(at: 0)
        let out = feed(&s, r(88), from: 100, to: 110)
        XCTAssertTrue(out.contains(.startAlarmSound(.urgent)))
        XCTAssertTrue(out.contains { if case .notify(let title, _) = $0 { return title == "血氧偏低" }; return false })
        XCTAssertEqual(s.snapshot.ringing, [.spo2Low])
        XCTAssertEqual(s.snapshot.lastReading?.spo2, 88)
        XCTAssertEqual(s.snapshot.lastReadingAt, 110)
    }

    func testAcknowledgeStopsSound() {
        var s = MonitorSession(settings: AlarmSettings())
        s.start(at: 0)
        _ = feed(&s, r(88), from: 100, to: 110)
        XCTAssertEqual(s.acknowledgeAll(at: 111), [.stopAlarmSound])
        XCTAssertTrue(s.snapshot.ringing.isEmpty)
        XCTAssertEqual(s.snapshot.active, [.spo2Low])
    }

    func testRecoveryChime() {
        var s = MonitorSession(settings: AlarmSettings())
        s.start(at: 0)
        _ = feed(&s, r(88), from: 100, to: 110)
        let out = feed(&s, r(97), from: 111, to: 121)
        XCTAssertTrue(out.contains(.playRecoveredChime))
        XCTAssertTrue(out.contains(.stopAlarmSound))
        XCTAssertTrue(out.contains { if case .notify(let title, _) = $0 { return title.contains("已恢復") }; return false })
    }

    func testStopClearsAlarmsAndRestartWarmsUp() {
        var s = MonitorSession(settings: AlarmSettings())
        s.start(at: 0)
        _ = feed(&s, r(80), from: 100, to: 110)
        XCTAssertEqual(s.stop(at: 111), [.stopAlarmSound])
        XCTAssertFalse(s.snapshot.isMonitoring)
        XCTAssertTrue(s.snapshot.ringing.isEmpty)
        XCTAssertTrue(s.snapshot.active.isEmpty)
        s.start(at: 200)
        XCTAssertFalse(feed(&s, r(80), from: 200, to: 259).contains(.startAlarmSound(.urgent)))
        XCTAssertTrue(feed(&s, r(80), from: 260, to: 260).contains(.startAlarmSound(.urgent)))
    }

    func testPlugErrorsShorterThanWindowDoNotAlarm() {
        var settings = AlarmSettings(); settings.plugEnabled = true
        var s = MonitorSession(settings: settings)
        s.start(at: 0)
        for t in 0...100 { _ = s.plugSample(watts: 20, at: TimeInterval(t)) }
        XCTAssertEqual(s.snapshot.therapy, .running)
        var out: [MonitorAction] = []
        for t in 101...159 { out += s.plugSample(watts: nil, at: TimeInterval(t)) }
        XCTAssertFalse(out.contains { if case .startAlarmSound = $0 { return true }; return false })
        out = s.plugSample(watts: nil, at: 161)
        XCTAssertTrue(out.contains(.startAlarmSound(.warning)))
        XCTAssertEqual(s.snapshot.therapy, .unreachable)
        XCTAssertNil(s.snapshot.watts)
    }

    func testHighestLevelWins() {
        var settings = AlarmSettings(); settings.plugEnabled = true
        var s = MonitorSession(settings: settings)
        s.start(at: 0)
        _ = feed(&s, r(0, state: 0), from: 100, to: 130)
        XCTAssertEqual(s.snapshot.ringing, [.ringOff])
        for t in 131...141 { _ = s.plugSample(watts: 20, at: TimeInterval(t)) }
        var out: [MonitorAction] = []
        for t in 142...170 { out += s.plugSample(watts: 0, at: TimeInterval(t)) }
        XCTAssertTrue(out.contains(.startAlarmSound(.urgent)))
        XCTAssertEqual(Set(s.snapshot.ringing), [.ringOff, .therapyStop])
    }

    func testInputsIgnoredWhenNotMonitoring() {
        var s = MonitorSession(settings: AlarmSettings())
        XCTAssertTrue(s.ringReading(r(70), at: 100).isEmpty)
        XCTAssertTrue(s.tick(at: 1000).isEmpty)
        XCTAssertNil(s.snapshot.lastReading)
        XCTAssertTrue(s.stop(at: 1001).isEmpty)
    }

    func testRingConnectedFlag() {
        var s = MonitorSession(settings: AlarmSettings())
        s.start(at: 0)
        XCTAssertFalse(s.snapshot.ringConnected)
        _ = s.ringReading(r(97), at: 1)
        XCTAssertTrue(s.snapshot.ringConnected)
        _ = s.ringDisconnected(at: 2)
        XCTAssertFalse(s.snapshot.ringConnected)
    }

    func testReminderOnlyNotifies() {
        var s = MonitorSession(settings: AlarmSettings())
        s.start(at: 0)
        let out = s.phoneBattery(level: 0.1, charging: false, at: 100)
        XCTAssertEqual(out.count, 1)
        guard case .notify = out.first else { return XCTFail("應只有通知") }
    }

    func testFakeScenariosDriveExpectedAlarms() {
        var settings = AlarmSettings(); settings.plugEnabled = true; settings.cpapEnabled = true
        func run(_ scenario: [FakeStep]) -> Set<AlarmKind> {
            var s = MonitorSession(settings: settings)
            s.start(at: 0)
            var raised = Set<AlarmKind>()
            var i = 0
            for t in 0...FakeScenario.duration {
                while i < scenario.count, scenario[i].time <= TimeInterval(t) {
                    switch scenario[i].input {
                    case .ring(let reading): _ = s.ringReading(reading, at: scenario[i].time)
                    case .ringLost: _ = s.ringDisconnected(at: scenario[i].time)
                    case .watts(let w): _ = s.plugSample(watts: w, at: scenario[i].time)
                    case .cpap(let c): _ = s.cpapSample(c, at: scenario[i].time)
                    }
                    i += 1
                }
                _ = s.tick(at: TimeInterval(t))
                raised.formUnion(s.snapshot.active)
            }
            return raised
        }
        XCTAssertEqual(run(FakeScenario.normalNight), [])
        XCTAssertTrue(run(FakeScenario.lowSpO2).contains(.spo2Low))
        XCTAssertTrue(run(FakeScenario.maskOff).contains(.therapyStop))
        let leak = run(FakeScenario.cpapLeak)
        XCTAssertTrue(leak.contains(.cpapMaskOff))
        XCTAssertFalse(leak.contains(.cpapStopped))
        XCTAssertTrue(run(FakeScenario.cpapStop).contains(.cpapStopped))
    }
}

final class NightLogTests: XCTestCase {
    func testIsoString() {
        XCTAssertEqual(NightLog.isoString(0, tzOffsetSeconds: 28800), "1970-01-01T08:00:00+08:00")
        XCTAssertEqual(NightLog.isoString(1733300000, tzOffsetSeconds: 28800), "2024-12-04T16:13:20+08:00")
        XCTAssertEqual(NightLog.isoString(1735689599, tzOffsetSeconds: 28800), "2025-01-01T07:59:59+08:00")
    }

    func testCsvHeaderAndRows() {
        var log = NightLog(startedAt: 0, tzOffsetSeconds: 28800)
        log.append(reading: RingReading(state: 1, spo2: 97, motion: 12, heartRate: 81, battery: 70), at: 1)
        log.append(watts: 18.5, at: 2)
        log.append(event: .raised(.spo2Low, detail: "SpO2 88%"), at: 3)
        let lines = log.csv().split(separator: "\n").map(String.init)
        XCTAssertEqual(lines[0], "time,spo2,hr,motion,state,watts,event")
        XCTAssertEqual(lines[1], "1970-01-01T08:00:01+08:00,97,81,12,1,,")
        XCTAssertEqual(lines[2], "1970-01-01T08:00:02+08:00,,,,,18.5,")
        XCTAssertEqual(lines[3], "1970-01-01T08:00:03+08:00,,,,,,raised:spo2Low SpO2 88%")
    }

    func testMinSpO2IgnoresInvalid() {
        var log = NightLog(startedAt: 0)
        log.append(reading: RingReading(state: 1, spo2: 95, motion: 0, heartRate: 80, battery: 70), at: 1)
        log.append(reading: RingReading(state: 1, spo2: 0, motion: 0, heartRate: 0, battery: 70), at: 2)
        log.append(reading: RingReading(state: 0, spo2: 60, motion: 0, heartRate: 0, battery: 70), at: 3)
        log.append(reading: RingReading(state: 1, spo2: 91, motion: 0, heartRate: 80, battery: 70), at: 4)
        XCTAssertEqual(log.minSpO2, 91)
    }

    func testEventsAreKept() {
        var log = NightLog(startedAt: 0)
        log.append(event: .raised(.ringOff, detail: ""), at: 10)
        log.append(event: .recovered(.ringOff), at: 20)
        XCTAssertEqual(log.events.count, 2)
        XCTAssertEqual(log.events.first?.time, 10)
    }
}
