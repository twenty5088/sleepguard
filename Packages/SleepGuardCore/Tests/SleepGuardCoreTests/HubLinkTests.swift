import XCTest
@testable import SleepGuardCore

/// 單台呼吸器改「家裡電腦」連線、與連不到電腦時的警報文字（設計 2026-12-13-pc-hub）。
final class HubLinkTests: XCTestCase {
    func testSetLink() {
        var ms = CpapMachines()
        _ = ms.upsert(id: "A", bleName: "ResMed 100001")
        ms.setLink("A", to: .hub)
        XCTAssertEqual(ms.machine("A")?.link, .hub)
        ms.setLink("A", to: .phone)
        XCTAssertEqual(ms.machine("A")?.link, .phone)
        ms.setLink("missing", to: .hub)
        XCTAssertEqual(ms.list.count, 1)
    }

    /// 電腦那台連不到：通知與警報畫面寫「連不到家裡電腦」，不是「藍牙斷線」。
    func testRenamedLostTitle() {
        var s = MonitorSession(settings: AlarmSettings().cpapSession, label: "兒子",
                               renamed: [.cpapLost: "連不到家裡電腦"])
        s.start(at: 0)
        var out: [MonitorAction] = []
        for t in 1...120 { out += s.tick(at: Double(t)) }
        let titles = out.compactMap { a -> String? in if case .notify(let t, _) = a { return t } else { return nil } }
        XCTAssertTrue(titles.contains("兒子：連不到家裡電腦"), "\(titles)")
        XCTAssertTrue(s.snapshot.ringing.contains(.cpapLost))
        XCTAssertEqual(s.displayTitle(.cpapLost), "連不到家裡電腦")
        XCTAssertEqual(s.displayTitle(.cpapStopped), AlarmKind.cpapStopped.title)
    }
}
