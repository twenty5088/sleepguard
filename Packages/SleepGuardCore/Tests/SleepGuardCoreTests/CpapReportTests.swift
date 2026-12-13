import XCTest
@testable import SleepGuardCore

/// 呼吸器前一晚報告（虛構數值）。
final class CpapReportTests: XCTestCase {
    private let full: [String: Any] = ["_OUD": 372, "_PIN": 2.4, "_ASC": 1.1, "_HSC": 1.3,
                                       "_CSC": 0.6, "_OSC": 0.5, "_LK9": 0.12]

    func testKeysAreReadOnlyShortTags() {
        XCTAssertEqual(CpapReport.keys, ["_OUD", "_PIN", "_ASC", "_HSC", "_CSC", "_OSC", "_LK9"])
    }

    func testParsesMachineValues() throws {
        let r = try XCTUnwrap(CpapReport(result: full))
        XCTAssertEqual(r.usageMinutes, 372)
        XCTAssertEqual(r.ahi, 2.4)
        XCTAssertEqual(r.fields.map(\.id), ["usage", "ahi", "apneaHypopnea", "obstructiveCentral", "leak95"])
        XCTAssertEqual(r.fields.map(\.value), ["6 小時 12 分", "2.4", "1.1／1.3", "0.6／0.5", "7 L/min"])
        XCTAssertEqual(r.fields[1].title, "每小時呼吸事件（AHI）")
    }

    func testMissingValuesShowDash() throws {
        XCTAssertNil(CpapReport(result: [:]))
        XCTAssertNil(CpapReport(result: ["_LK9": 0.1]))
        let r = try XCTUnwrap(CpapReport(result: ["_OUD": 44]))
        XCTAssertEqual(r.fields.map(\.value), ["0 小時 44 分", "—", "—／—", "—／—", "—"])
        let a = try XCTUnwrap(CpapReport(result: ["_PIN": 0, "_ASC": 0.0]))
        XCTAssertEqual(a.fields.map(\.value), ["—", "0.0", "0.0／—", "—／—", "—"])
    }

    func testCodableRoundTrip() throws {
        let r = try XCTUnwrap(CpapReport(result: full))
        let back = try JSONDecoder().decode(CpapReport.self, from: JSONEncoder().encode(r))
        XCTAssertEqual(back, r)
    }

    func testReadText() {
        XCTAssertEqual(CpapReport.readText(readAt: 1000, now: 1030), "剛剛讀取")
        XCTAssertEqual(CpapReport.readText(readAt: 1000, now: 1000 + 5 * 60), "5 分鐘前讀取")
        XCTAssertEqual(CpapReport.readText(readAt: 1000, now: 1000 + 3 * 3600 + 100), "3 小時前讀取")
        XCTAssertEqual(CpapReport.readText(readAt: 1000, now: 1000 + 50 * 3600), "2 天前讀取")
    }
}
