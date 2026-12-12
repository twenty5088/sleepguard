import Foundation
import XCTest
@testable import SleepGuardCore

private func hex(_ s: String) -> [UInt8] { As11Hex.decode(s)! }

final class CpapBigUIntTests: XCTestCase {
    func testHexRoundTripAndPadding() {
        let v = BigUInt(bigEndian: hex("00000102"))
        XCTAssertEqual(v, BigUInt(258))
        XCTAssertEqual(v.bigEndian(), [1, 2])
        XCTAssertEqual(v.bigEndian(padTo: 4), [0, 0, 1, 2])
        XCTAssertTrue(BigUInt(0).isZero)
        XCTAssertEqual(As11Hex.encode([0xAB, 0x01]), "AB01")
        XCTAssertNil(As11Hex.decode("ZZ"))
    }

    func testArithmetic() {
        let a = BigUInt(bigEndian: hex("FFFFFFFFFFFFFFFFFFFF"))
        let one = BigUInt(1)
        XCTAssertEqual((a + one).bigEndian(), hex("0100000000000000000000"))
        XCTAssertEqual((a + one - one), a)
        XCTAssertEqual((BigUInt(0xFFFF_FFFF) * BigUInt(0xFFFF_FFFF)).bigEndian(), hex("FFFFFFFE00000001"))
        XCTAssertTrue(BigUInt(5) < BigUInt(bigEndian: hex("0100000000")))
    }

    func testModPowAndMulModMatchPython() {
        let m = Montgomery(modulus: As11SRP.modulus)
        let r = m.modPow(BigUInt(bigEndian: hex(CpapVectors.modPowBase)), BigUInt(bigEndian: hex(CpapVectors.modPowExp)))
        XCTAssertEqual(As11Hex.encode(r.bigEndian(padTo: 256)), CpapVectors.modPowResult)
        let p = m.mulMod(BigUInt(bigEndian: hex(CpapVectors.mulModA)), BigUInt(bigEndian: hex(CpapVectors.mulModB)))
        XCTAssertEqual(As11Hex.encode(p.bigEndian(padTo: 256)), CpapVectors.mulModResult)
        XCTAssertEqual(m.modPow(BigUInt(2), BigUInt(10)), BigUInt(1024))
        XCTAssertEqual(m.modPow(BigUInt(7), BigUInt(0)), BigUInt(1))
    }
}

final class CpapSRPTests: XCTestCase {
    func testPairingMathMatchesPython() throws {
        let client = As11SRP.Client(privateKey: hex(CpapVectors.srpPrivate))
        XCTAssertEqual(As11Hex.encode(client.publicKey), CpapVectors.srpA)
        let r = try client.process(serverPublicKey: hex(CpapVectors.srpServerPk), salt: hex(CpapVectors.srpSalt),
                                   passkey: CpapVectors.srpPasskey)
        XCTAssertEqual(As11Hex.encode(r.K), CpapVectors.srpK)
        XCTAssertEqual(As11Hex.encode(r.M1), CpapVectors.srpM1)
        XCTAssertEqual(As11Hex.encode(r.M2), CpapVectors.srpM2)
    }

    func testWrongPasskeyGivesDifferentProof() throws {
        let client = As11SRP.Client(privateKey: hex(CpapVectors.srpPrivate))
        let r = try client.process(serverPublicKey: hex(CpapVectors.srpServerPk), salt: hex(CpapVectors.srpSalt), passkey: "0000")
        XCTAssertNotEqual(As11Hex.encode(r.M1), CpapVectors.srpM1)
    }

    func testRejectsZeroServerKey() {
        let client = As11SRP.Client(privateKey: hex(CpapVectors.srpPrivate))
        XCTAssertThrowsError(try client.process(serverPublicKey: [0], salt: [1], passkey: "1234"))
        XCTAssertThrowsError(try client.process(serverPublicKey: As11SRP.modulus.bigEndian(padTo: 256), salt: [1], passkey: "1234"))
    }

    func testRandomClientKeyIs256Bytes() {
        XCTAssertEqual(As11SRP.Client().publicKey.count, 256)
    }
}

final class CpapFigTests: XCTestCase {
    func testCrc32() {
        XCTAssertEqual(Fig.crc32(Array("123456789".utf8)), 0xCBF4_3926)
    }

    func testEncodeMatchesPython() {
        XCTAssertEqual(As11Hex.encode(Fig.encode(vcid: As11Vcid.encTx, payload: Array("{\"id\":1}".utf8))), CpapVectors.figFrame)
    }

    func testAssemblerHandlesSplitsNoiseAndBackToBack() {
        let a = Fig.encode(vcid: 0x0392, payload: Array("{\"a\":1}".utf8))
        let b = Fig.encode(vcid: 0x0396, payload: [1, 2, 3])
        var asm = FigAssembler()
        let stream = [0x00, 0xBE, 0x11] + a + b
        XCTAssertEqual(asm.feed(Array(stream[0..<10])), [])
        let out = asm.feed(Array(stream[10...]))
        XCTAssertEqual(out, [FigPacket(vcid: 0x0392, payload: Array("{\"a\":1}".utf8)), FigPacket(vcid: 0x0396, payload: [1, 2, 3])])
    }

    func testAssemblerDropsCorruptPackets() {
        var badPayload = Fig.encode(vcid: 0x0392, payload: [9, 9, 9])
        badPayload[badPayload.count - 1] ^= 0xFF
        var badHeader = Fig.encode(vcid: 0x0392, payload: [7])
        badHeader[5] ^= 0xFF
        let good = Fig.encode(vcid: 0x0396, payload: [5])
        var asm = FigAssembler()
        XCTAssertEqual(asm.feed(badPayload + badHeader + good), [FigPacket(vcid: 0x0396, payload: [5])])
    }
}

final class CpapCipherTests: XCTestCase {
    let json = Array("{\"jsonrpc\":\"1.0\",\"method\":\"Get\",\"id\":7,\"params\":[\"_MOP\"]}".utf8)

    func testEncryptMatchesPython() throws {
        let iv = (0..<16).map { UInt8($0) }
        XCTAssertEqual(As11Hex.encode(try As11Cipher.encrypt(json, key: hex(CpapVectors.aesKey), iv: iv)), CpapVectors.aesCipher)
    }

    func testDecryptRoundTrip() throws {
        XCTAssertEqual(try As11Cipher.decrypt(hex(CpapVectors.aesCipher), key: hex(CpapVectors.aesKey)), json)
        let key = Array(repeating: UInt8(3), count: 32)
        let short = Array("{}".utf8)
        XCTAssertEqual(try As11Cipher.decrypt(try As11Cipher.encrypt(short, key: key), key: key), short)
    }

    func testDecryptRejectsBadLengths() throws {
        let key = hex(CpapVectors.aesKey)
        XCTAssertThrowsError(try As11Cipher.decrypt(Array(repeating: 0, count: 20), key: key))
        // 解密後長度欄位比內容長：用錯的金鑰解出來的亂碼幾乎一定如此。
        XCTAssertThrowsError(try As11Cipher.decrypt(hex(CpapVectors.aesCipher), key: Array(repeating: 1, count: 32)))
    }

    func testSessionKeyAndIntegrityResponse() {
        XCTAssertEqual(As11Hex.encode(As11Cipher.sessionKey(masterKey: hex(CpapVectors.sessK), nonce: hex(CpapVectors.sessNonce))),
                       CpapVectors.sessKey)
        XCTAssertEqual(As11Hex.encode(As11Cipher.integrityResponse(masterKey: hex(CpapVectors.sessK),
                                                                   challenge: hex(CpapVectors.sessChallenge))),
                       CpapVectors.sessResponse)
    }
}

final class CpapRpcTests: XCTestCase {
    func obj(_ b: [UInt8]) -> [String: Any] { try! JSONSerialization.jsonObject(with: Data(b)) as! [String: Any] }

    func testRequestUsesWhitelistVersions() throws {
        let get = obj(try As11Rpc.request("Get", id: 3, params: ["_MOP"]))
        XCTAssertEqual(get["jsonrpc"] as? String, "1.0")
        XCTAssertEqual(get["method"] as? String, "Get")
        XCTAssertEqual(get["id"] as? Int, 3)
        XCTAssertEqual(get["params"] as? [String], ["_MOP"])
        let rs = obj(try As11Rpc.request("RequestSession", id: 4, params: ["clientId": "abc"]))
        XCTAssertEqual(rs["jsonrpc"] as? String, "2.0")
        XCTAssertNil(obj(try As11Rpc.request("GetVersion", id: 5))["params"])
        XCTAssertFalse(As11Method.startStream.isPlaintext)
        XCTAssertTrue(As11Method.requestSession.isPlaintext)
    }

    func testRejectsAnythingOutsideWhitelist() {
        for m in ["EnterStandby", "EnterTherapy", "Set", "EraseData", "DiscardPairKey", "ResetDevice", "StartSpool", "EnterMaskFit", "get"] {
            XCTAssertThrowsError(try As11Rpc.request(m, id: 1)) { XCTAssertEqual($0 as? As11Error, .notAllowed(m)) }
        }
    }

    func testParseResponseErrorAndNotification() {
        guard case .response(let id, let result, let error)? = As11Message.parse(Array("{\"jsonrpc\":\"2.0\",\"id\":9,\"result\":{\"salt\":\"AB\"}}".utf8)) else {
            return XCTFail("not a response")
        }
        XCTAssertEqual(id, 9)
        XCTAssertEqual(result?["salt"] as? String, "AB")
        XCTAssertNil(error)
        guard case .response(_, _, let err)? = As11Message.parse(Array("{\"id\":2,\"error\":{\"code\":-1,\"message\":\"no\"}}".utf8)) else {
            return XCTFail("not an error response")
        }
        XCTAssertNotNil(err)
        guard case .notification(let m, _)? = As11Message.parse(Array("{\"jsonrpc\":\"2.0\",\"method\":\"HeartBeat\"}".utf8)) else {
            return XCTFail("not a notification")
        }
        XCTAssertEqual(m, "HeartBeat")
        XCTAssertNil(As11Message.parse(Array("garbage".utf8)))
    }

    func testParseAcceptsLengthPrefixedJSON() {
        let body = Array("{\"id\":1,\"result\":{}}".utf8)
        let framed = [UInt8(body.count), 0] + body + [0, 0]
        guard case .response(let id, _, _)? = As11Message.parse(framed) else { return XCTFail() }
        XCTAssertEqual(id, 1)
    }
}

final class CpapStreamTests: XCTestCase {
    func params(_ json: String) -> [String: Any] {
        try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
    }

    func testStartParams() {
        let p = CpapStream.startParams()
        XCTAssertEqual(p["dataIds"] as? [String], ["_MKF", "_MKI", "_MKE", "_LKF", "_RR2", "_TD2", "_MV2", "_IE2", "_SNI", "_FFL", "_INT"])
        XCTAssertEqual(p["sampleIntervalMs"] as? Int, 2000)
        XCTAssertEqual(p["reportIntervalMs"] as? Int, 2000)
    }

    func testShortAndLongNamesMapToFields() {
        let s = CpapStream.samples(fromParams: params("""
        {"data":[{"MaskPressure-TwoSecond":[8.5]},{"Leak":[0.12]},{"_RR2":[14]},{"_TD2":[0.45]},{"_MV2":[6.3]},
                 {"InspiratoryPressure-TwoSecond":[10]},{"ExpiratoryPressure-TwoSecond":[6]},{"SnoreIndex":[0]},
                 {"FlowLimitation":[0.1]},{"InspiratoryDuration":[1.2]},{"_IE2":[0.5]}],
         "intervalMs":2000,"startTime":"x","streamId":1}
        """))
        XCTAssertEqual(s.count, 1)
        XCTAssertEqual(s[0].ageSeconds, 0)
        XCTAssertEqual(s[0].sample, CpapSample(maskPressure: 8.5, inspPressure: 10, expPressure: 6, leak: 0.12, respRate: 14,
                                               tidalVolume: 0.45, minuteVent: 6.3, ieRatio: 0.5, snore: 0,
                                               flowLimitation: 0.1, inspTime: 1.2))
    }

    func testNullsAndMultipleSamples() {
        let s = CpapStream.samples(fromParams: params("""
        {"data":[{"_MKF":[null, 9.0]},{"_LKF":[0.5]}],"intervalMs":2000}
        """))
        XCTAssertEqual(s.count, 2)
        XCTAssertEqual(s[0].ageSeconds, 2)
        XCTAssertNil(s[0].sample.maskPressure)
        XCTAssertEqual(s[0].sample.leak, 0.5)
        XCTAssertEqual(s[1].ageSeconds, 0)
        XCTAssertEqual(s[1].sample.maskPressure, 9.0)
        XCTAssertNil(s[1].sample.leak)
        XCTAssertTrue(CpapStream.samples(fromParams: [:]).isEmpty)
    }
}
