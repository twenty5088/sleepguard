import Foundation
import XCTest
@testable import SleepGuardCore

/// 呼吸器連線方式、血氧戒指配戴者與分人門檻。
final class HubSettingsTests: XCTestCase {
    func testOldMachineDecodesAsPhone() throws {
        let json = Data(#"{"id":"A","name":"Kevin","bleName":"ResMed 100001","alarms":true,"upload":false}"#.utf8)
        let m = try JSONDecoder().decode(CpapMachine.self, from: json)
        XCTAssertEqual(m.link, .phone)
        var hub = m
        hub.link = .hub
        let back = try JSONDecoder().decode(CpapMachine.self, from: JSONEncoder().encode(hub))
        XCTAssertEqual(back.link, .hub)
        XCTAssertEqual(back, hub)
    }

    func testWearerNames() {
        XCTAssertEqual(RingWearer.allCases.map(\.displayName), ["兒子", "Kevin", "太太"])
    }

    func testOldSettingsCopyThresholdsToEveryone() throws {
        let s = try JSONDecoder().decode(AlarmSettings.self, from: Data(#"{"spo2Crit":83,"spo2Low":91}"#.utf8))
        XCTAssertEqual(s.ringWearer, .son)
        for w in RingWearer.allCases {
            XCTAssertEqual(s.thresholds[w], SpO2Thresholds(low: 91, lowSeconds: 10, crit: 83, critSeconds: 5))
        }
    }

    func testDefaults() {
        let s = AlarmSettings()
        XCTAssertEqual(s.thresholds[.wife], SpO2Thresholds(low: 90, lowSeconds: 10, crit: 85, critSeconds: 5))
    }

    func testRingSessionUsesWearer() {
        var s = AlarmSettings()
        s.thresholds[.kevin] = SpO2Thresholds(low: 88, lowSeconds: 20, crit: 80, critSeconds: 8)
        s.ringWearer = .kevin
        XCTAssertEqual(s.ringSession().spo2Crit, 80)
        XCTAssertEqual(s.ringSession().spo2Low, 88)
        XCTAssertEqual(s.ringSession().spo2LowSeconds, 20)
        XCTAssertEqual(s.ringSession().spo2CritSeconds, 8)
        XCTAssertEqual(s.mainSession.spo2Crit, 80)
        XCTAssertFalse(s.mainSession.cpapEnabled)
        s.ringWearer = .son
        XCTAssertEqual(s.ringSession().spo2Crit, 85)
    }

    func testSettingsRoundTrip() throws {
        var s = AlarmSettings()
        s.ringWearer = .wife
        s.thresholds[.wife] = SpO2Thresholds(low: 92, lowSeconds: 10, crit: 86, critSeconds: 5)
        let back = try JSONDecoder().decode(AlarmSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back, s)
    }
}
