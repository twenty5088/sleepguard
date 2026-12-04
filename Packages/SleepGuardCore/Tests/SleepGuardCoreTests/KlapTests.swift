import XCTest
@testable import SleepGuardCore

/// 測試向量：2026-12-04 用 python-kasa 0.10.2 的 KlapTransportV2／KlapEncryptionSession 離線產生（固定種子、假帳密）。
final class KlapTests: XCTestCase {
    static let email = "user@example.com"
    static let password = "correct horse"
    static let local: [UInt8] = Array(0..<16)
    static let remote: [UInt8] = Array(16..<32)
    static let auth = OxyIITests.hex("b117f522b0c3250db995447c37fe563ca79a0cd8eb892c80242eb746d7e3f7f5")
    static let msg1 = #"{"method":"get_energy_usage","request_time_milis":1733300000000,"terminal_uuid":"AAAAAAAAAAAAAAAAAAAAAA=="}"#
    static let payload1 = OxyIITests.hex("b1c3db9e9e6886690460ea7558aac5693a1619c52f0a2c3ccdf506671a51ee3d15c797cbfe5ea1b56f6eb39217316dc87c093bc21dca1c9f6d4e1950902ac5ad6e9c229c1e286de2c735cf6a8342067b9427c6b1302629b9b729c7511d467cb9dd41f4dfe0a018d9a9fbcdf3091bb14e644fd4cdd365d1675caf0e14f85f2581f6a1758b36a258abbf4c31f217b23b57")
    static let msg2 = #"{"method":"get_current_power"}"#
    static let payload2 = OxyIITests.hex("066da3c81a9caa91e9f6bc6c1dff23e16e675eb8ebcb5f9a5caa3c51ba32b0170c76e169c72e6c18f5c4cbe14102ef2c8f0026dd66970e3176e8fbcc3e1b063c")

    func testAuthHash() {
        XCTAssertEqual(Klap.authHash(email: Self.email, password: Self.password), Self.auth)
    }

    func testHandshake1Hash() {
        XCTAssertEqual(Klap.handshake1ServerHash(local: Self.local, remote: Self.remote, auth: Self.auth),
                       OxyIITests.hex("321f4f894582f402dab62bd377e633c2165beee750fe104558108505cf03ff95"))
    }

    func testHandshake2Payload() {
        XCTAssertEqual(Klap.handshake2Payload(local: Self.local, remote: Self.remote, auth: Self.auth),
                       OxyIITests.hex("16f72baca667900c460f179616b82d1b8df02dba55f06bc98b969cbced604352"))
    }

    func testStartSeq() {
        XCTAssertEqual(KlapSession(local: Self.local, remote: Self.remote, auth: Self.auth).seq, 1714446391)
    }

    func testEncryptMatchesKasa() throws {
        var s = KlapSession(local: Self.local, remote: Self.remote, auth: Self.auth)
        let r1 = try s.encrypt(Array(Self.msg1.utf8))
        XCTAssertEqual(r1.seq, 1714446392)
        XCTAssertEqual(r1.body, Self.payload1)
        let r2 = try s.encrypt(Array(Self.msg2.utf8))
        XCTAssertEqual(r2.seq, 1714446393)
        XCTAssertEqual(r2.body, Self.payload2)
    }

    func testDecryptRoundTrip() throws {
        let s = KlapSession(local: Self.local, remote: Self.remote, auth: Self.auth)
        XCTAssertEqual(try s.decrypt(Self.payload1, seq: 1714446392), Array(Self.msg1.utf8))
    }

    func testDecryptTooShortThrows() {
        let s = KlapSession(local: Self.local, remote: Self.remote, auth: Self.auth)
        XCTAssertThrowsError(try s.decrypt([UInt8](repeating: 0, count: 20), seq: 1))
    }

    func testSeqWraps() throws {
        var s = KlapSession(local: Self.local, remote: Self.remote, auth: Self.auth, seq: Int32.max)
        XCTAssertEqual(try s.encrypt([0x7B, 0x7D]).seq, Int32.min)
    }
}
