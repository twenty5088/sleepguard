import XCTest
@testable import SleepGuardCore

final class AlarmEngineTests: XCTestCase {
    var engine = AlarmEngine(settings: AlarmSettings(), startedAt: 0)
    var events: [AlarmEvent] = []

    func r(_ spo2: Int, hr: Int = 80, state: UInt8 = 1, battery: Int = 80) -> RingReading {
        RingReading(state: state, spo2: spo2, motion: 10, heartRate: hr, battery: battery)
    }

    /// 每秒一筆讀值，from…to 含頭尾；收集所有事件。
    @discardableResult
    func feed(_ reading: RingReading, from a: Int, to b: Int) -> [AlarmEvent] {
        var out: [AlarmEvent] = []
        for t in a...b { out += engine.handle(.ring(reading), at: TimeInterval(t)) }
        events += out
        return out
    }

    func raised(_ e: [AlarmEvent]) -> [AlarmKind] {
        e.compactMap { if case .raised(let k, _) = $0 { return k } else { return nil } }
    }

    func testNoAlarmDuringWarmup() {
        XCTAssertTrue(feed(r(80), from: 0, to: 59).isEmpty)
    }

    func testSpo2LowAfter10s() {
        feed(r(97), from: 60, to: 99)
        XCTAssertTrue(raised(feed(r(89), from: 100, to: 109)).isEmpty)
        XCTAssertEqual(raised(feed(r(89), from: 110, to: 110)), [.spo2Low])
        XCTAssertTrue(engine.ringing.contains(.spo2Low))
        XCTAssertTrue(engine.active.contains(.spo2Low))
    }

    func testRaisedDetailMentionsValue() {
        feed(r(88), from: 100, to: 110)
        let detail = events.compactMap { if case .raised(.spo2Low, let d) = $0 { return d } else { return nil } }.first
        XCTAssertEqual(detail?.contains("88"), true)
    }

    func testSpo2CritAfter5s() {
        XCTAssertTrue(raised(feed(r(84), from: 100, to: 104)).isEmpty)
        XCTAssertEqual(raised(feed(r(84), from: 105, to: 105)), [.spo2Crit])
        XCTAssertEqual(raised(feed(r(84), from: 106, to: 110)), [.spo2Low])
    }

    func testHysteresis() {
        feed(r(88), from: 100, to: 110)
        XCTAssertTrue(engine.active.contains(.spo2Low))
        XCTAssertFalse(feed(r(91), from: 111, to: 130).contains(.recovered(.spo2Low)))
        XCTAssertFalse(feed(r(92), from: 131, to: 140).contains(.recovered(.spo2Low)))
        XCTAssertTrue(feed(r(92), from: 141, to: 141).contains(.recovered(.spo2Low)))
        XCTAssertFalse(engine.active.contains(.spo2Low))
        XCTAssertFalse(engine.ringing.contains(.spo2Low))
    }

    func testAcknowledgeThenRepeat() {
        feed(r(88), from: 100, to: 110)
        engine.acknowledge(.spo2Low, at: 111)
        XCTAssertFalse(engine.ringing.contains(.spo2Low))
        XCTAssertTrue(engine.active.contains(.spo2Low))
        XCTAssertFalse(feed(r(88), from: 111, to: 230).contains(.repeated(.spo2Low)))
        XCTAssertTrue(feed(r(88), from: 231, to: 231).contains(.repeated(.spo2Low)))
        XCTAssertTrue(engine.ringing.contains(.spo2Low))
    }

    func testWarningRepeatsAfter300s() {
        feed(r(0, state: 0), from: 100, to: 130)
        XCTAssertTrue(engine.active.contains(.ringOff))
        engine.acknowledge(.ringOff, at: 131)
        XCTAssertFalse(feed(r(0, state: 0), from: 131, to: 430).contains(.repeated(.ringOff)))
        XCTAssertTrue(feed(r(0, state: 0), from: 431, to: 431).contains(.repeated(.ringOff)))
    }

    func testInvalidSpO2NeverTriggersLow() {
        let out = feed(r(0), from: 100, to: 110) + feed(r(127), from: 111, to: 120) + feed(r(255), from: 121, to: 160)
        XCTAssertFalse(raised(out).contains(.spo2Low))
        XCTAssertFalse(raised(out).contains(.spo2Crit))
        XCTAssertEqual(raised(out), [.ringOff])
    }

    func testRingOffAfter30sAndRecover() {
        XCTAssertTrue(raised(feed(r(0, state: 0), from: 100, to: 129)).isEmpty)
        XCTAssertEqual(raised(feed(r(0, state: 0), from: 130, to: 130)), [.ringOff])
        XCTAssertFalse(feed(r(97), from: 131, to: 135).contains(.recovered(.ringOff)))
        XCTAssertTrue(feed(r(97), from: 136, to: 136).contains(.recovered(.ringOff)))
    }

    func testTimeGapUsesLastReadingTime() {
        feed(r(88), from: 100, to: 104)
        let out = engine.tick(at: 400)
        XCTAssertEqual(raised(out), [.ringLost])
        XCTAssertFalse(engine.active.contains(.spo2Low))
        // 恢復連線後的第一筆低值不能延用斷線前的計時。
        XCTAssertTrue(raised(feed(r(88), from: 401, to: 401)).isEmpty)
        XCTAssertTrue(events.contains(.recovered(.ringLost)))
    }

    func testRingLostAfter30sWithoutReadings() {
        feed(r(97), from: 60, to: 100)
        XCTAssertTrue(raised(engine.tick(at: 129)).isEmpty)
        XCTAssertEqual(raised(engine.tick(at: 130)), [.ringLost])
        XCTAssertTrue(raised(engine.tick(at: 131)).isEmpty, "不重複 raise")
    }

    func testRingNeverConnectedAlarmsAfterWarmup() {
        XCTAssertTrue(raised(engine.tick(at: 59)).isEmpty)
        XCTAssertEqual(raised(engine.tick(at: 60)), [.ringLost])
    }

    func testDisconnectedInputDoesNotRaiseByItself() {
        feed(r(97), from: 60, to: 100)
        XCTAssertTrue(engine.handle(.ringDisconnected, at: 101).isEmpty)
        XCTAssertEqual(raised(engine.tick(at: 130)), [.ringLost])
    }

    func testHeartRateLow() {
        XCTAssertTrue(raised(feed(r(97, hr: 45), from: 100, to: 114)).isEmpty)
        XCTAssertEqual(raised(feed(r(97, hr: 45), from: 115, to: 115)), [.hrAbnormal])
        XCTAssertFalse(feed(r(97, hr: 54), from: 116, to: 140).contains(.recovered(.hrAbnormal)))
        XCTAssertFalse(feed(r(97, hr: 55), from: 141, to: 150).contains(.recovered(.hrAbnormal)))
        XCTAssertTrue(feed(r(97, hr: 55), from: 151, to: 151).contains(.recovered(.hrAbnormal)))
    }

    func testHeartRateHigh() {
        XCTAssertEqual(raised(feed(r(97, hr: 151), from: 100, to: 115)), [.hrAbnormal])
        XCTAssertFalse(feed(r(97, hr: 146), from: 116, to: 140).contains(.recovered(.hrAbnormal)))
    }

    func testTherapyStop() {
        var s = AlarmSettings(); s.plugEnabled = true; s.ringEnabled = false
        engine = AlarmEngine(settings: s, startedAt: 0)
        _ = engine.handle(.therapy(.running, watts: 20), at: 70)
        XCTAssertEqual(raised(engine.handle(.therapy(.stopped, watts: 0.5), at: 100)), [.therapyStop])
        XCTAssertTrue(engine.ringing.contains(.therapyStop))
        XCTAssertTrue(engine.handle(.therapy(.running, watts: 20), at: 200).contains(.recovered(.therapyStop)))
    }

    func testTherapyStopDuringWarmupRaisesAfterWarmup() {
        var s = AlarmSettings(); s.plugEnabled = true; s.ringEnabled = false
        engine = AlarmEngine(settings: s, startedAt: 0)
        XCTAssertTrue(engine.handle(.therapy(.stopped, watts: 0), at: 30).isEmpty)
        XCTAssertEqual(raised(engine.tick(at: 60)), [.therapyStop])
    }

    func testTherapyNotStarted() {
        var s = AlarmSettings(); s.plugEnabled = true; s.ringEnabled = false
        engine = AlarmEngine(settings: s, startedAt: 0)
        _ = engine.handle(.therapy(.unknown, watts: 0.3), at: 100)
        XCTAssertTrue(raised(engine.tick(at: 599)).isEmpty)
        XCTAssertEqual(raised(engine.tick(at: 600)), [.therapyNotStarted])
        XCTAssertTrue(engine.handle(.therapy(.running, watts: 20), at: 610).contains(.recovered(.therapyNotStarted)))
        XCTAssertTrue(raised(engine.tick(at: 2000)).isEmpty)
    }

    func testPlugDisabledIgnoresTherapy() {
        XCTAssertTrue(engine.handle(.therapy(.stopped, watts: 0), at: 100).isEmpty)
        XCTAssertTrue(engine.handle(.therapy(.unreachable, watts: nil), at: 101).isEmpty)
        XCTAssertFalse(raised(engine.tick(at: 1000)).contains(.therapyNotStarted))
    }

    func testPlugLost() {
        var s = AlarmSettings(); s.plugEnabled = true; s.ringEnabled = false
        engine = AlarmEngine(settings: s, startedAt: 0)
        _ = engine.handle(.therapy(.running, watts: 20), at: 70)
        XCTAssertEqual(raised(engine.handle(.therapy(.unreachable, watts: nil), at: 100)), [.plugLost])
        XCTAssertTrue(engine.handle(.therapy(.running, watts: 20), at: 110).contains(.recovered(.plugLost)))
    }

    func testRemindersDoNotRing() {
        XCTAssertEqual(raised(engine.handle(.phoneBattery(level: 0.2, charging: false), at: 100)), [.phoneBattery])
        XCTAssertFalse(engine.ringing.contains(.phoneBattery))
        XCTAssertTrue(engine.handle(.phoneBattery(level: 0.2, charging: true), at: 110).contains(.recovered(.phoneBattery)))
        XCTAssertEqual(raised(feed(r(97, battery: 10), from: 120, to: 120)), [.ringBattery])
        XCTAssertFalse(engine.ringing.contains(.ringBattery))
    }

    func testChargingPhoneNoReminder() {
        XCTAssertTrue(engine.handle(.phoneBattery(level: 0.1, charging: true), at: 100).isEmpty)
    }

    func testRingDisabled() {
        var s = AlarmSettings(); s.ringEnabled = false
        engine = AlarmEngine(settings: s, startedAt: 0)
        XCTAssertTrue(feed(r(70, state: 1), from: 100, to: 200).isEmpty)
        XCTAssertTrue(engine.tick(at: 1000).isEmpty)
    }

    func testAcknowledgeInactiveIsNoop() {
        engine.acknowledge(.spo2Low, at: 100)
        XCTAssertTrue(raised(feed(r(88), from: 100, to: 110)).contains(.spo2Low))
        XCTAssertTrue(engine.ringing.contains(.spo2Low))
    }

    func testLevelsAndTitles() {
        XCTAssertEqual(AlarmKind.spo2Low.level, .urgent)
        XCTAssertEqual(AlarmKind.spo2Crit.level, .urgent)
        XCTAssertEqual(AlarmKind.therapyStop.level, .urgent)
        for k in [AlarmKind.hrAbnormal, .ringOff, .ringLost, .therapyNotStarted, .plugLost] { XCTAssertEqual(k.level, .warning) }
        for k in [AlarmKind.phoneBattery, .ringBattery] { XCTAssertEqual(k.level, .reminder) }
        XCTAssertTrue(AlarmLevel.urgent > .warning && AlarmLevel.warning > .reminder)
        XCTAssertEqual(AlarmKind.therapyStop.title, "呼吸器停止送氣（可能拔面罩）")
        XCTAssertEqual(AlarmKind.spo2Low.title, "血氧偏低")
        XCTAssertTrue(AlarmKind.allCases.allSatisfy { !$0.title.isEmpty })
    }

    /// 審查 C1：低血氧中夾雜偶發無效讀值（手指移動），持續時間不能被歸零。
    func testIntermittentInvalidDoesNotResetLowTimer() {
        var out: [AlarmEvent] = []
        var t = 100
        for _ in 0..<6 {
            for _ in 0..<4 { out += engine.handle(.ring(r(82)), at: TimeInterval(t)); t += 1 }
            out += engine.handle(.ring(r(255)), at: TimeInterval(t)); t += 1
        }
        XCTAssertTrue(raised(out).contains(.spo2Crit))
        XCTAssertTrue(raised(out).contains(.spo2Low))
    }

    /// 長時間無效（例如手指離開戒指 60 秒）後的第一筆低值，不能沿用很久以前的計時立刻觸發。
    func testLongInvalidStretchResetsTimer() {
        feed(r(88), from: 100, to: 105)
        feed(r(255), from: 106, to: 170)
        XCTAssertFalse(raised(feed(r(88), from: 171, to: 171)).contains(.spo2Low))
    }
}
