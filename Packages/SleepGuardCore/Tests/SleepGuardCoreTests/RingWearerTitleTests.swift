import XCTest
@testable import SleepGuardCore

/// 今晚誰戴戒指：戒指的警報標題寫出配戴者（設計 2026-12-13-pc-hub）。
final class RingWearerTitleTests: XCTestCase {
    func testRingAlarmTitles() {
        let t = RingWearer.kevin.ringAlarmTitles
        XCTAssertEqual(t[.spo2Low], "血氧戒指（Kevin）：血氧偏低")
        XCTAssertEqual(t[.ringLost], "血氧戒指（Kevin）：戒指斷線")
        XCTAssertNil(t[.therapyStop], "插座的警報不掛配戴者")
        XCTAssertNil(t[.cpapLost])
    }

    func testSessionRenamedCanChangeBeforeStart() {
        var s = MonitorSession(settings: AlarmSettings().mainSession)
        s.renamed = RingWearer.wife.ringAlarmTitles
        XCTAssertEqual(s.displayTitle(.spo2Crit), "血氧戒指（太太）：血氧過低")
        XCTAssertEqual(s.displayTitle(.plugLost), AlarmKind.plugLost.title)
    }
}
