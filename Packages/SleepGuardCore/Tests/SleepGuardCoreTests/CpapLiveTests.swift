import Foundation
import XCTest
@testable import SleepGuardCore

/// 呼吸器即時數據頁：欄位格式、更新時間文字、最近 10 分鐘歷史。
final class CpapLiveTests: XCTestCase {
    let full = CpapSample(maskPressure: 8.24, inspPressure: 10, expPressure: 6, leak: 0.2, respRate: 15.6,
                          tidalVolume: 0.45, minuteVent: 6.66, ieRatio: 1.83, snore: 0, flowLimitation: 0.12, inspTime: 1.4)

    func value(_ fields: [CpapLiveField], _ id: String) -> String? { fields.first { $0.id == id }?.value }

    func testFieldsOrderAndFormat() {
        let f = CpapLive.fields(full)
        XCTAssertEqual(f.map(\.id), ["maskPressure", "leak", "respRate", "tidalVolume", "minuteVent",
                                     "pressures", "inspTime", "ieRatio", "snore", "flowLimitation"])
        XCTAssertEqual(value(f, "maskPressure"), "8.2 cmH₂O")
        XCTAssertEqual(value(f, "leak"), "12 L/min")
        XCTAssertEqual(value(f, "respRate"), "16 次/分")
        XCTAssertEqual(value(f, "tidalVolume"), "450 mL")
        XCTAssertEqual(value(f, "minuteVent"), "6.7 L/min")
        XCTAssertEqual(value(f, "pressures"), "10.0／6.0 cmH₂O")
        XCTAssertEqual(value(f, "inspTime"), "1.4 秒")
        XCTAssertEqual(value(f, "ieRatio"), "1.8")
        XCTAssertEqual(value(f, "snore"), "0.0")
        XCTAssertEqual(value(f, "flowLimitation"), "0.1")
        XCTAssertEqual(f.first?.title, "面罩壓力")
    }

    func testFieldsShowDashForMissing() {
        let f = CpapLive.fields(CpapSample(maskPressure: 8, inspPressure: 10))
        XCTAssertEqual(value(f, "leak"), "—")
        XCTAssertEqual(value(f, "pressures"), "10.0／— cmH₂O")
        XCTAssertEqual(CpapLive.fields(nil).count, 10)
        XCTAssertTrue(CpapLive.fields(nil).allSatisfy { $0.value == "—" })
    }

    func testAgeText() {
        XCTAssertEqual(CpapLive.ageText(lastAt: 100, now: 102, monitoring: true), "2 秒前")
        XCTAssertEqual(CpapLive.ageText(lastAt: 100, now: 115, monitoring: true), "已斷線 15 秒")
        XCTAssertEqual(CpapLive.ageText(lastAt: nil, now: 115, monitoring: true), "還沒收到數據")
        XCTAssertEqual(CpapLive.ageText(lastAt: 100, now: 102, monitoring: false), "未監控")
        XCTAssertTrue(CpapLive.isStale(lastAt: 100, now: 110))
        XCTAssertFalse(CpapLive.isStale(lastAt: 100, now: 109))
    }

    func testHistoryKeepsTenMinutes() {
        var h = CpapHistory()
        h.append(CpapSample(leak: 0.1), at: 0)
        h.append(CpapSample(maskPressure: 8), at: 300)
        h.append(CpapSample(leak: 0.3), at: 700)
        XCTAssertEqual(h.points.map(\.time), [300, 700])
        // 沒有漏氣值的那筆不進折線；漏氣換成 L/min。
        let leak = h.series(\.leak, scale: 60)
        XCTAssertEqual(leak.map(\.time), [700])
        XCTAssertEqual(leak.first?.value ?? 0, 18, accuracy: 0.001)
    }
}
