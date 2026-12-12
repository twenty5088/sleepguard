import Foundation
import XCTest
@testable import SleepGuardCore

final class CpapMachinesTests: XCTestCase {
    let a = "64028FB8-0000-0000-0000-000000000001"
    let b = "3C2EF5F7-0000-0000-0000-000000000002"
    let c = "AAAAAAAA-0000-0000-0000-000000000003"
    let d = "BBBBBBBB-0000-0000-0000-000000000004"

    func testFirstMachineAlarmsAndUploads() {
        var m = CpapMachines()
        XCTAssertTrue(m.upsert(id: a, bleName: "ResMed 791518"))
        XCTAssertTrue(m.upsert(id: b, bleName: "ResMed 989519"))
        XCTAssertEqual(m.list.count, 2)
        XCTAssertEqual(m.list[0].name, "ResMed 791518")
        XCTAssertTrue(m.list[0].alarms)
        XCTAssertTrue(m.list[0].upload)
        XCTAssertFalse(m.list[1].alarms)
        XCTAssertFalse(m.list[1].upload)
        XCTAssertEqual(m.alarmMachines.map(\.id), [a])
    }

    func testUpsertSameIdKeepsNameAndFlags() {
        var m = CpapMachines()
        _ = m.upsert(id: a, bleName: "ResMed 791518")
        _ = m.upsert(id: b, bleName: "ResMed 989519")
        m.rename(b, to: "  太太  ")
        m.setUpload(b, on: true)
        XCTAssertTrue(m.upsert(id: b, bleName: "ResMed 989519x"))
        XCTAssertEqual(m.list.count, 2)
        XCTAssertEqual(m.list[1].name, "太太")
        XCTAssertEqual(m.list[1].bleName, "ResMed 989519x")
        XCTAssertTrue(m.list[1].upload)
        XCTAssertFalse(m.list[1].alarms)
        // 空白名稱不接受，維持原名。
        m.rename(b, to: "   ")
        XCTAssertEqual(m.list[1].name, "太太")
    }

    func testAlarmsNotExclusive() {
        var m = CpapMachines()
        _ = m.upsert(id: a, bleName: "ResMed 791518")
        _ = m.upsert(id: b, bleName: "ResMed 989519")
        m.setAlarms(b, on: true)
        XCTAssertTrue(m.list[0].alarms, "打開另一台不會關掉原本那台")
        XCTAssertEqual(m.alarmMachines.map(\.id), [a, b])
        m.setAlarms(a, on: false)
        XCTAssertEqual(m.alarmMachines.map(\.id), [b])
        XCTAssertEqual(m.list[0].mutedKinds, AlarmKind.cpapKinds)
        XCTAssertEqual(m.list[1].mutedKinds, [])
    }

    func testLegacyMachineDecodesSoundsFromSettings() throws {
        let old = #"{"list":[{"id":"x","name":"兒子","bleName":"ResMed 1","alarms":true,"upload":true}]}"#
        let m = try JSONDecoder().decode(CpapMachines.self, from: Data(old.utf8))
        var s = AlarmSettings(); s.urgentSound = .birds; s.warningSound = .bell
        XCTAssertNil(m.list[0].urgentSound)
        XCTAssertEqual(m.list[0].alarm(defaults: s), SourceAlarm(alarms: true, urgentSound: .birds, warningSound: .bell))
    }

    func testMachineSoundsOverride() throws {
        var m = CpapMachines()
        _ = m.upsert(id: a, bleName: "ResMed 1")
        m.setSounds(a, urgent: .siren, warning: .marimba)
        XCTAssertEqual(m.list[0].alarm(defaults: AlarmSettings()).urgentSound, .siren)
        XCTAssertEqual(m.list[0].alarm(defaults: AlarmSettings()).warningSound, .marimba)
        let back = try JSONDecoder().decode(CpapMachines.self, from: JSONEncoder().encode(m))
        XCTAssertEqual(back, m)
    }

    func testMaxThree() {
        var m = CpapMachines()
        XCTAssertTrue(m.upsert(id: a, bleName: "ResMed 1"))
        XCTAssertTrue(m.upsert(id: b, bleName: "ResMed 2"))
        XCTAssertTrue(m.upsert(id: c, bleName: "ResMed 3"))
        XCTAssertFalse(m.upsert(id: d, bleName: "ResMed 4"))
        XCTAssertEqual(m.list.count, CpapMachines.maxCount)
        // 已在清單中的仍可更新。
        XCTAssertTrue(m.upsert(id: c, bleName: "ResMed 33"))
    }

    func testRemove() {
        var m = CpapMachines()
        _ = m.upsert(id: a, bleName: "ResMed 1")
        _ = m.upsert(id: b, bleName: "ResMed 2")
        m.remove(a)
        XCTAssertEqual(m.list.map(\.id), [b])
        XCTAssertTrue(m.alarmMachines.isEmpty, "刪掉警報機器後不會自動把警報轉給別台")
    }

    func testCodableRoundTrip() throws {
        var m = CpapMachines()
        _ = m.upsert(id: a, bleName: "ResMed 791518")
        m.rename(a, to: "兒子")
        let back = try JSONDecoder().decode(CpapMachines.self, from: JSONEncoder().encode(m))
        XCTAssertEqual(back, m)
        let old = #"{"list":[{"id":"x","name":"兒子","bleName":"ResMed 1","alarms":true}]}"#
        let decoded = try JSONDecoder().decode(CpapMachines.self, from: Data(old.utf8))
        XCTAssertEqual(decoded.list.first?.upload, false)
        XCTAssertEqual(decoded.list.first?.alarms, true)
    }

    func testTag() {
        XCTAssertEqual(CpapMachine(id: a, name: "Kevin", bleName: "ResMed 791518").tag, "791518")
        XCTAssertEqual(CpapMachine(id: b, name: "太太", bleName: "ResMed").tag, "3c2ef5f7")
        XCTAssertEqual(CpapMachine(id: c, name: "x", bleName: "ResMed 12345678901234").tag, "345678901234")
    }

    func testNightFileName() {
        XCTAssertEqual(NightFileName.extra(base: "20261212-2200", tag: "791518"), "20261212-2200-791518")
        XCTAssertFalse(NightFileName.isExtra("20261212-2200"))
        XCTAssertTrue(NightFileName.isExtra("20261212-2200-791518"))
        XCTAssertEqual(NightFileName.base(of: "20261212-2200-791518"), "20261212-2200")
        XCTAssertEqual(NightFileName.base(of: "20261212-2200"), "20261212-2200")
    }
}
