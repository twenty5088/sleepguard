import XCTest
@testable import SleepGuardCore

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
}
