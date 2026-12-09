import Foundation
import XCTest
@testable import SleepGuardCore

final class AlarmSoundTests: XCTestCase {
    func testEightSoundsWithUniqueFilesAndTitles() {
        XCTAssertEqual(AlarmSound.allCases.count, 8)
        XCTAssertEqual(Set(AlarmSound.allCases.map(\.fileName)).count, 8)
        XCTAssertEqual(Set(AlarmSound.allCases.map(\.title)).count, 8)
        XCTAssertTrue(AlarmSound.allCases.allSatisfy { !$0.title.isEmpty })
    }

    func testFileNames() {
        XCTAssertEqual(AlarmSound.classic.fileName, "alarm")     // 原本的音檔，也是讀不到時的備援
        XCTAssertEqual(AlarmSound.birds.fileName, "alarm_birds")
        XCTAssertEqual(AlarmSound.siren.fileName, "alarm_siren")
        XCTAssertEqual(AlarmSound.fallback, .classic)
    }

    func testDefaultsAreClassic() {
        let s = AlarmSettings()
        XCTAssertEqual(s.urgentSound, .classic)
        XCTAssertEqual(s.warningSound, .classic)
    }

    func testSoundForLevel() {
        var s = AlarmSettings()
        s.urgentSound = .siren
        s.warningSound = .birds
        XCTAssertEqual(s.sound(for: .urgent), .siren)
        XCTAssertEqual(s.sound(for: .warning), .birds)
        XCTAssertEqual(s.sound(for: .reminder), .birds)
    }

    func testDecodePartialSound() throws {
        let s = try JSONDecoder().decode(AlarmSettings.self, from: Data(#"{"warningSound":"birds"}"#.utf8))
        XCTAssertEqual(s.warningSound, .birds)
        XCTAssertEqual(s.urgentSound, .classic)
    }

    /// 之後版本若移除某個聲音，舊設定不能讓整份設定讀取失敗。
    func testUnknownSoundFallsBack() throws {
        let s = try JSONDecoder().decode(AlarmSettings.self,
                                         from: Data(#"{"urgentSound":"dragon","spo2Low":88}"#.utf8))
        XCTAssertEqual(s.urgentSound, .classic)
        XCTAssertEqual(s.spo2Low, 88)
    }

    func testRoundTrip() throws {
        var s = AlarmSettings()
        s.urgentSound = .hilo
        s.warningSound = .marimba
        XCTAssertEqual(try JSONDecoder().decode(AlarmSettings.self, from: JSONEncoder().encode(s)), s)
    }
}
