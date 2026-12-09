import XCTest
@testable import SleepGuardCore
import SleepGuardFakes

final class NightChartTests: XCTestCase {
    let s: Double = 1_765_000_000
    typealias P = NightChart.SpO2Point

    func reading(_ spo2: Int, state: UInt8 = 1) -> RingReading {
        RingReading(state: state, spo2: spo2, motion: 0, heartRate: 80, battery: 80)
    }

    func log(_ build: (inout NightLog) -> Void) -> String {
        var l = NightLog(startedAt: s, tzOffsetSeconds: 28800)
        build(&l)
        return l.csv()
    }

    func parse(_ csv: String) -> NightChart { NightChart.parse(csv: csv, settings: AlarmSettings()) }

    // MARK: 時間解析

    func testParseIsoRoundTrip() {
        for t in [0.0, 1733300000, 1735689599] {
            for tz in [28800, -18000, 0] {
                let text = NightLog.isoString(t, tzOffsetSeconds: tz)
                XCTAssertEqual(NightLog.parseISO(Substring(text)), t, text)
            }
        }
        XCTAssertNil(NightLog.parseISO("garbage"))
        XCTAssertNil(NightLog.parseISO("2026-12-10T23:00:00"))
    }

    // MARK: 血氧降採樣

    func testEmptyCsv() {
        for csv in ["", "time,spo2,hr,motion,state,watts,event\n"] {
            let c = parse(csv)
            XCTAssertEqual(c.spo2, [])
            XCTAssertEqual(c.therapy, [])
            XCTAssertEqual(c.alarms, [])
            XCTAssertNil(c.start)
        }
    }

    func testBucketsTakeMinimum() {
        let csv = log { l in
            for i in 0..<60 {
                let v = i == 12 ? 86 : (i == 40 ? 91 : 97)
                l.append(reading: reading(v), at: s + Double(i))
            }
        }
        XCTAssertEqual(parse(csv).spo2, [P(time: s, spo2: 86, segment: 0), P(time: s + 30, spo2: 91, segment: 0)])
    }

    func testInvalidAndGapsBreakLine() {
        let csv = log { l in
            for i in 0..<30 { l.append(reading: reading(95), at: s + Double(i)) }
            for i in 30..<90 { l.append(reading: reading(60, state: 0), at: s + Double(i)) }
            for i in 90..<120 { l.append(reading: reading(0), at: s + Double(i)) }
            for i in 120..<150 { l.append(reading: reading(93), at: s + Double(i)) }
        }
        XCTAssertEqual(parse(csv).spo2, [P(time: s, spo2: 95, segment: 0), P(time: s + 120, spo2: 93, segment: 1)])
    }

    func testSkipsBrokenLines() {
        let good = log { l in
            for i in 0..<60 { l.append(reading: reading(i < 30 ? 96 : 92), at: s + Double(i)) }
        }
        var lines = good.split(separator: "\n").map(String.init)
        lines.insert("oops", at: 5)
        lines.insert("2026-13-xx,95,80,1,1,,", at: 10)
        lines.insert("1970-01-01T08:00:05+08:00,95", at: 20)
        let broken = lines.joined(separator: "\n") + "\n"
        XCTAssertEqual(parse(broken), parse(good))
        XCTAssertEqual(parse(good).spo2.count, 2)
    }

    // MARK: 送氣區段

    typealias Span = NightChart.TherapySpan

    func wattsCsv(_ samples: [(Double, Double)]) -> String {
        log { l in for (dt, w) in samples { l.append(watts: w, at: s + dt) } }
    }

    func testTherapySpans() {
        let csv = wattsCsv([(0, 15), (5, 15), (10, 15), (15, 3), (20, 3), (25, 15)])
        XCTAssertEqual(parse(csv).therapy, [Span(start: s, end: s + 15, state: .running),
                                             Span(start: s + 15, end: s + 25, state: .stopped)])
    }

    func testTherapyHysteresis() {
        let csv = wattsCsv([(0, 7), (5, 7), (10, 15), (15, 7), (20, 3), (25, 7)])
        XCTAssertEqual(parse(csv).therapy, [Span(start: s, end: s + 10, state: .stopped),
                                             Span(start: s + 10, end: s + 20, state: .running),
                                             Span(start: s + 20, end: s + 25, state: .stopped)])
    }

    func testTherapyGapIsNoData() {
        let csv = wattsCsv([(0, 15), (5, 15), (100, 15), (105, 15)])
        XCTAssertEqual(parse(csv).therapy, [Span(start: s, end: s + 5, state: .running),
                                             Span(start: s + 5, end: s + 100, state: .noData),
                                             Span(start: s + 100, end: s + 105, state: .running)])
    }

    // MARK: 警報標記

    func testAlarmsOnlyRaisedNonReminder() {
        var csv = log { l in
            l.append(event: .raised(.spo2Crit, detail: "SpO2 84%"), at: s + 10)
            l.append(event: .repeated(.spo2Crit), at: s + 20)
            l.append(event: .recovered(.spo2Crit), at: s + 30)
            l.append(event: .raised(.therapyStop, detail: ""), at: s + 40)
            l.append(event: .raised(.phoneBattery, detail: ""), at: s + 50)
            l.append(note: "acknowledged", at: s + 60)
        }
        csv += NightLog.isoString(s + 70, tzOffsetSeconds: 28800) + ",,,,,,raised:unknownKind\n"
        XCTAssertEqual(parse(csv).alarms, [NightChart.AlarmMark(time: s + 10, kind: .spo2Crit),
                                            NightChart.AlarmMark(time: s + 40, kind: .therapyStop)])
    }

    // MARK: 審查修正（拖曳讀值、孤立點、只有插座）

    func gappedCsv() -> String {
        log { l in
            for i in 0..<60 { l.append(reading: reading(95), at: s + Double(i)) }        // 兩個桶：不是孤立點
            for i in 120..<150 { l.append(reading: reading(84), at: s + Double(i)) }   // 前後都沒讀值的孤立下探
            for i in 210..<270 { l.append(reading: reading(93), at: s + Double(i)) }
            for (dt, w) in [(0.0, 15.0), (5, 15), (100, 15), (105, 15)] { l.append(watts: w, at: s + dt) }
        }
    }

    func testSpO2AtOnlyWithinMeasuredBucket() {
        let c = parse(gappedCsv())
        XCTAssertEqual(c.spo2(at: s + 10), 95)
        XCTAssertNil(c.spo2(at: s + 70))       // 沒讀值的時段不能借用附近的值
        XCTAssertEqual(c.spo2(at: s + 125), 84)
        XCTAssertNil(c.spo2(at: s - 1))
    }

    func testTherapyAt() {
        let c = parse(gappedCsv())
        XCTAssertEqual(c.therapy(at: s + 2), .running)
        XCTAssertEqual(c.therapy(at: s + 50), .noData)
        XCTAssertEqual(c.therapy(at: s + 500), .noData)
    }

    func testIsolatedPointsAreReported() {
        XCTAssertEqual(parse(gappedCsv()).isolatedPoints, [P(time: s + 120, spo2: 84, segment: 1)])
    }

    func testFakeNightWithoutRingHasTherapyButNoSpO2() {
        let c = parse(FakeNight.make(startedAt: s, ring: false).csv())
        XCTAssertEqual(c.spo2, [])
        XCTAssertTrue(c.therapy.contains { $0.state == .stopped })
        XCTAssertTrue(c.alarms.contains { $0.kind == .therapyStop })
        XCTAssertNotNil(c.start)
    }

    func testFakeNightHasDipStopAndAlarms() {
        let c = parse(FakeNight.make(startedAt: s).csv())
        XCTAssertLessThanOrEqual(c.spo2.map(\.spo2).min() ?? 100, 85)
        XCTAssertTrue(c.therapy.contains { $0.state == .running })
        XCTAssertTrue(c.therapy.contains { $0.state == .stopped })
        XCTAssertTrue(c.alarms.contains { $0.kind == .spo2Crit })
    }
}
