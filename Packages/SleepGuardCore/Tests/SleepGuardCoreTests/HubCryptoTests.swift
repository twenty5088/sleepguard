import Foundation
import XCTest
@testable import SleepGuardCore

final class HubCryptoTests: XCTestCase {
    /// 電腦端 hub_selftest.ps1 印出的跨語言向量（虛構密碼）。
    static let pcBox = "U0dIMQABAgMEBQYHCAkKCwwNDg+GlVv0MwGazaRZl1hfxD6htdFXDb1iOQdKi95hyDhCgqHoW2q5Ih5Q+fHGaIceG1kQmAC1Ab2lmqOlCbsR2da2"
    static let iv = (0..<16).map { UInt8($0) }

    private func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02x", $0) }.joined() }

    func testPbkdf2Vector() {
        XCTAssertEqual(hex(HubKeys.pbkdf2(password: Array("password".utf8), salt: Array("salt".utf8), iterations: 1, length: 32)),
                       "120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b")
        XCTAssertEqual(hex(HubKeys.pbkdf2(password: Array("password".utf8), salt: Array("salt".utf8), iterations: 2, length: 32)),
                       "ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43")
    }

    func testOpensPcVector() throws {
        let data = try HubCrypto.open(Self.pcBox, keys: HubKeys(password: "test-pass"))
        XCTAssertEqual(String(decoding: data, as: UTF8.self), #"{"v":1,"now":1.5}"#)
    }

    func testSealMatchesPcVector() throws {
        let box = try HubCrypto.seal(Data(#"{"v":1,"now":1.5}"#.utf8), keys: HubKeys(password: "test-pass"), iv: Self.iv)
        XCTAssertEqual(box, Self.pcBox)
    }

    func testTamperIsAuth() {
        var raw = Array(Data(base64Encoded: Self.pcBox)!)
        raw[25] ^= 1
        XCTAssertThrowsError(try HubCrypto.open(Data(raw).base64EncodedString(), keys: HubKeys(password: "test-pass"))) {
            XCTAssertEqual($0 as? HubError, .auth)
        }
    }

    func testGarbageIsFormat() {
        XCTAssertThrowsError(try HubCrypto.open("abc", keys: HubKeys(password: "test-pass"))) {
            XCTAssertEqual($0 as? HubError, .format)
        }
    }

    func testRandomIvRoundTrip() throws {
        let k = HubKeys(password: "test-pass")
        let a = try HubCrypto.seal(Data("太太".utf8), keys: k)
        let b = try HubCrypto.seal(Data("太太".utf8), keys: k)
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(String(decoding: try HubCrypto.open(a, keys: k), as: UTF8.self), "太太")
    }
}
