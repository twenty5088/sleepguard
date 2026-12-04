import Foundation
import XCTest
@testable import SleepGuardCore

final class TapoMessagesTests: XCTestCase {
    func testRequestJSON() throws {
        let bytes = TapoMessages.request(.getEnergyUsage, timeMillis: 1733300000000, terminalUUID: "abc==")
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(bytes)) as? [String: Any])
        XCTAssertEqual(obj["method"] as? String, "get_energy_usage")
        XCTAssertEqual((obj["request_time_milis"] as? NSNumber)?.int64Value, 1733300000000)
        XCTAssertEqual(obj["terminal_uuid"] as? String, "abc==")
        XCTAssertNil(obj["params"])
    }

    func testWhitelistIsReadOnly() {
        XCTAssertEqual(Set(TapoMethod.allCases.map(\.rawValue)),
                       ["get_energy_usage", "get_current_power", "get_device_info"])
    }

    func testEnergyUsageMilliwatts() throws {
        let json = Array(#"{"error_code":0,"result":{"current_power":12345,"today_energy":3}}"#.utf8)
        XCTAssertEqual(try TapoMessages.parsePowerWatts(json, method: .getEnergyUsage), 12.345, accuracy: 0.0001)
    }

    func testCurrentPowerWatts() throws {
        let json = Array(#"{"error_code":0,"result":{"current_power":12}}"#.utf8)
        XCTAssertEqual(try TapoMessages.parsePowerWatts(json, method: .getCurrentPower), 12.0, accuracy: 0.0001)
    }

    func testDeviceError() {
        let json = Array(#"{"error_code":-1012}"#.utf8)
        XCTAssertThrowsError(try TapoMessages.parsePowerWatts(json, method: .getEnergyUsage)) {
            XCTAssertEqual($0 as? TapoError, .deviceError(code: -1012))
        }
    }

    func testMissingPower() {
        let json = Array(#"{"error_code":0,"result":{"today_energy":3}}"#.utf8)
        XCTAssertThrowsError(try TapoMessages.parsePowerWatts(json, method: .getEnergyUsage)) {
            XCTAssertEqual($0 as? TapoError, .missingPower)
        }
    }

    func testBadJSON() {
        XCTAssertThrowsError(try TapoMessages.parsePowerWatts(Array("not json".utf8), method: .getEnergyUsage)) {
            XCTAssertEqual($0 as? TapoError, .badJSON)
        }
    }

    func testAuthFailedEquatable() {
        XCTAssertEqual(TapoError.authFailed, TapoError.authFailed)
        XCTAssertNotEqual(TapoError.authFailed, TapoError.badJSON)
    }
}
