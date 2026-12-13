import Foundation
import XCTest
@testable import SleepGuardCore

/// iPhone 有時只看到「ResMed Device」（藍牙名稱沒有序號數字），
/// 這時要能手動指定「這台是電腦上的哪一台」。
final class HubTagTests: XCTestCase {
    private func machines() -> CpapMachines {
        var m = CpapMachines()
        m.upsert(id: "AAAA1111-0000-0000-0000-000000000001", bleName: "ResMed Device")
        m.upsert(id: "BBBB2222-0000-0000-0000-000000000002", bleName: "ResMed 100001")
        return m
    }

    func testHubKeyDefaultsToTag() {
        let m = machines()
        XCTAssertEqual(m.list[1].hubKey, "100001")
        XCTAssertNil(m.list[0].hubTag)
        XCTAssertEqual(m.list[0].hubKey, m.list[0].tag)
    }

    func testSetHubTagOverridesKey() {
        var m = machines()
        m.setHubTag(m.list[0].id, to: " 222222 ")
        XCTAssertEqual(m.list[0].hubTag, "222222")
        XCTAssertEqual(m.list[0].hubKey, "222222")
        // 檔名用的 tag 不變（手機自己的紀錄照舊）
        XCTAssertEqual(m.list[0].tag, machines().list[0].tag)
    }

    func testEmptyHubTagClears() {
        var m = machines()
        m.setHubTag(m.list[0].id, to: "222222")
        m.setHubTag(m.list[0].id, to: "  ")
        XCTAssertNil(m.list[0].hubTag)
        m.setHubTag(m.list[0].id, to: nil)
        XCTAssertNil(m.list[0].hubTag)
    }

    func testHubTagSurvivesSaveAndOldDataHasNone() throws {
        var m = machines()
        m.setHubTag(m.list[0].id, to: "222222")
        let back = try JSONDecoder().decode(CpapMachines.self, from: JSONEncoder().encode(m))
        XCTAssertEqual(back.list[0].hubTag, "222222")

        let old = #"{"list":[{"id":"X1","name":"甲","bleName":"ResMed Device","alarms":false,"upload":false,"link":"hub"}]}"#
        let o = try JSONDecoder().decode(CpapMachines.self, from: Data(old.utf8))
        XCTAssertNil(o.list[0].hubTag)
        XCTAssertEqual(o.list[0].link, .hub)
    }
}
