import Foundation
import XCTest
@testable import SleepGuardCore

/// 模擬一台 Air11 呼吸器（SRP 伺服端＋RequestSession＋StartStream），驗證 As11Link 的完整握手。
private struct FakeMachine {
    let passkey: String
    var knownClient: As11Credentials?
    var rejectProof = false
    var badServerProof = false
    var rejectSession = false
    var rejectStream = false
    /// Get 的回答：nil＝回錯誤（模擬某韌體沒有這些變數）。
    var getValues: [String: Any]? = ["_OUD": 372, "_PIN": 2.4, "_ASC": 1.1, "_HSC": 1.3,
                                     "_CSC": 0.6, "_OSC": 0.5, "_LK9": 0.12]
    private(set) var getParams: [String] = []
    private(set) var methods: [String] = []
    private(set) var plaintextMethods: [String] = []

    private let salt = [UInt8](repeating: 0x07, count: 16)
    private let b = BigUInt(bigEndian: [UInt8](repeating: 0x33, count: 32))
    private let nonce = [UInt8](repeating: 0x5A, count: 16)
    private let challenge = [UInt8](repeating: 0xC3, count: 32)
    private var A: [UInt8] = []
    private var B: [UInt8] = []
    private var v = BigUInt(0)
    private var sessionKey: [UInt8]?
    private var assembler = FigAssembler()

    init(passkey: String, knownClient: As11Credentials? = nil) {
        self.passkey = passkey
        self.knownClient = knownClient
    }

    /// 收下 App 送出的封包，回傳機器要送回的位元組（多個封包串在一起）。
    mutating func handle(_ frames: [[UInt8]]) -> [UInt8] {
        var reply: [UInt8] = []
        for f in frames {
            for p in assembler.feed(f) {
                let encrypted = p.vcid == As11Vcid.encTx
                guard let plain = encrypted ? sessionKey.flatMap({ try? As11Cipher.decrypt(p.payload, key: $0) }) : p.payload,
                      let o = (try? JSONSerialization.jsonObject(with: Data(plain))) as? [String: Any],
                      let method = o["method"] as? String, let id = (o["id"] as? NSNumber)?.intValue else { continue }
                methods.append(method)
                if !encrypted { plaintextMethods.append(method) }
                if method == "Get" {
                    getParams = o["params"] as? [String] ?? []
                    if let v = getValues {
                        reply += self.encrypted(["jsonrpc": "1.0", "id": id, "result": v])
                    } else {
                        reply += self.encrypted(["jsonrpc": "1.0", "id": id,
                                            "error": ["code": -11001, "message": "InvalidObject"]])
                    }
                    continue
                }
                reply += respond(method, id: id, params: o["params"] as? [String: Any] ?? [:])
            }
        }
        return reply
    }

    private func str(_ p: [String: Any], _ k: String) -> [UInt8] { As11Hex.decode(p[k] as? String ?? "") ?? [] }

    private mutating func respond(_ method: String, id: Int, params: [String: Any]) -> [UInt8] {
        let N = As11SRP.modulus
        let mont = As11SRP.mont
        switch method {
        case "StartKeyExchange":
            A = str(params, "clientPk")
            let x = BigUInt(bigEndian: As11SRP.sha(salt, As11SRP.sha(Array(passkey.utf8))))
            v = mont.modPow(As11SRP.g, x)
            let k = BigUInt(bigEndian: As11SRP.sha(As11SRP.pad(N), As11SRP.pad(As11SRP.g)))
            var sum = mont.mulMod(k, v) + mont.modPow(As11SRP.g, b)
            if !(sum < N) { sum = sum - N }
            B = As11SRP.pad(sum)
            return plain(id, result: ["serverPk": As11Hex.encode(B), "salt": As11Hex.encode(salt)])
        case "ConfirmKeyExchange":
            let u = BigUInt(bigEndian: As11SRP.sha(A, B))
            let S = mont.modPow(mont.mulMod(BigUInt(bigEndian: A), mont.modPow(v, u)), b)
            let K = As11SRP.sha(As11SRP.pad(S))
            let hx = zip(As11SRP.sha(As11SRP.pad(N)), As11SRP.sha(As11SRP.pad(As11SRP.g))).map { $0 ^ $1 }
            let m1 = As11SRP.sha(hx, salt, A, B, K)
            guard !rejectProof, str(params, "clientConfirmation") == m1 else {
                return plain(id, error: ["code": -32001, "message": "Invalid confirmation"])
            }
            var m2 = As11SRP.sha(A, m1, K)
            if badServerProof { m2[0] ^= 1 }
            knownClient = As11Credentials(clientId: "client-1", key: K)
            sessionKey = As11Cipher.sessionKey(masterKey: K, nonce: nonce)
            return plain(id, result: ["serverConfirmation": As11Hex.encode(m2), "clientId": "client-1",
                                      "nonce": As11Hex.encode(nonce)])
        case "RequestSession":
            guard !rejectSession, let c = knownClient, params["clientId"] as? String == c.clientId else {
                return plain(id, error: ["code": -32002, "message": "Unknown client"])
            }
            return plain(id, result: ["challenge": As11Hex.encode(challenge), "nonce": As11Hex.encode(nonce)])
        case "CheckSessionIntegrity":
            guard let c = knownClient,
                  str(params, "response") == As11Cipher.integrityResponse(masterKey: c.key, challenge: challenge) else {
                return plain(id, error: ["code": -32003, "message": "Integrity check failed"])
            }
            sessionKey = As11Cipher.sessionKey(masterKey: c.key, nonce: nonce)
            return plain(id, result: [:])
        case "StartStream":
            if rejectStream {
                return encrypted(["jsonrpc": "1.0", "id": id, "error": ["code": -32000, "message": "Busy"]])
            }
            let stream: [String: Any] = ["jsonrpc": "1.0", "method": "StreamData",
                                         "params": ["data": [["_MKF": [8.0, 8.5]], ["_LKF": [0.1, 0.2]]],
                                                    "intervalMs": 2000, "startTime": "2026-12-12T00:00:00Z"]]
            let beat: [String: Any] = ["jsonrpc": "1.0", "method": "HeartBeat"]
            return encrypted(["jsonrpc": "1.0", "id": id, "result": [:]]) + encrypted(beat) + encrypted(stream)
        default:
            return plain(id, error: ["code": -32601, "message": "Method not found"])
        }
    }

    private func plain(_ id: Int, result: [String: Any]? = nil, error: [String: Any]? = nil) -> [UInt8] {
        var o: [String: Any] = ["jsonrpc": "2.0", "id": id]
        if let result { o["result"] = result }
        if let error { o["error"] = error }
        return Fig.encode(vcid: As11Vcid.plainRx, payload: Array(try! JSONSerialization.data(withJSONObject: o)))
    }

    private func encrypted(_ o: [String: Any]) -> [UInt8] {
        let json = Array(try! JSONSerialization.data(withJSONObject: o))
        return Fig.encode(vcid: As11Vcid.encRx, payload: try! As11Cipher.encrypt(json, key: sessionKey!))
    }
}

final class As11LinkTests: XCTestCase {
    /// 來回傳話直到沒有新封包；回傳所有收到的數值與新配對資料。
    private func run(_ link: inout As11Link, _ machine: inout FakeMachine, chunk: Int = 20)
        -> (samples: [CpapStreamSample], paired: As11Credentials?, needsPairing: Bool) {
        var out = link.begin()
        var samples: [CpapStreamSample] = []
        var paired = out.paired
        var needs = out.needsPairing
        for _ in 0..<10 where !out.send.isEmpty {
            let reply = machine.handle(out.send)
            out = As11Link.Output()
            // 藍牙通知會拆段：每 chunk 位元組餵一次。
            var i = 0
            while i < reply.count {
                let o = link.receive(Array(reply[i..<min(i + chunk, reply.count)]))
                out.send += o.send
                out.samples += o.samples
                if let p = o.paired { out.paired = p }
                out.needsPairing = out.needsPairing || o.needsPairing
                i += chunk
            }
            samples += out.samples
            paired = paired ?? out.paired
            needs = needs || out.needsPairing
        }
        return (samples, paired, needs)
    }

    func testPairingThenStreaming() {
        var machine = FakeMachine(passkey: "4821")
        var link = As11Link(credentials: nil, passkey: "4821")
        let r = run(&link, &machine)
        XCTAssertEqual(link.phase, .streaming)
        XCTAssertEqual(machine.methods, ["StartKeyExchange", "ConfirmKeyExchange", "StartStream"])
        XCTAssertEqual(machine.plaintextMethods, ["StartKeyExchange", "ConfirmKeyExchange"])
        XCTAssertEqual(r.paired?.clientId, "client-1")
        XCTAssertEqual(r.paired, machine.knownClient)
        XCTAssertEqual(r.samples.count, 2)
        XCTAssertEqual(r.samples.last?.sample.maskPressure, 8.5)
        XCTAssertEqual(r.samples.first?.ageSeconds, 2)
    }

    /// 實機：送出 StartKeyExchange 後機器螢幕才顯示 4 位數，要等使用者輸入。
    func testPairingWaitsForPasskeyFromScreen() {
        var machine = FakeMachine(passkey: "4821")
        var link = As11Link(credentials: nil, pair: true)
        var out = link.begin()
        XCTAssertEqual(link.phase, .pairing)
        out = link.receive(machine.handle(out.send))
        XCTAssertEqual(link.phase, .awaitingPasskey)
        XCTAssertTrue(out.send.isEmpty)
        out = link.submitPasskey(" 4821 ")
        XCTAssertEqual(out.send.count, 1)
        out = link.receive(machine.handle(out.send))
        XCTAssertNil(out.paired, "要等加密通道真的通了才存配對")
        out = link.receive(machine.handle(out.send))
        XCTAssertNotNil(out.paired)
        XCTAssertEqual(link.phase, .streaming)
        XCTAssertEqual(out.samples.count, 2)
        // 不是等待密碼時送密碼不做事。
        XCTAssertTrue(link.submitPasskey("4821").send.isEmpty)
    }

    func testResumeWithSavedPairing() {
        var first = FakeMachine(passkey: "4821")
        var pairLink = As11Link(credentials: nil, passkey: "4821")
        let creds = run(&pairLink, &first).paired!
        var machine = FakeMachine(passkey: "4821", knownClient: creds)
        var link = As11Link(credentials: creds)
        let r = run(&link, &machine)
        XCTAssertEqual(link.phase, .streaming)
        XCTAssertEqual(machine.methods, ["RequestSession", "CheckSessionIntegrity", "StartStream"])
        XCTAssertNil(r.paired)
        XCTAssertEqual(r.samples.count, 2)
    }

    func testWrongPasskeyFails() {
        var machine = FakeMachine(passkey: "4821")
        var link = As11Link(credentials: nil, passkey: "1111")
        let r = run(&link, &machine)
        guard case .failed(let msg) = link.phase else { return XCTFail("應失敗") }
        XCTAssertTrue(msg.contains("配對碼"))
        XCTAssertNil(r.paired)
        XCTAssertFalse(machine.methods.contains("StartStream"))
    }

    /// 審查 I5：加密通道沒通（StartStream 失敗）就不存配對，免得把錯的金鑰當成已配對。
    func testPairingNotSavedUntilEncryptedReplyArrives() {
        var machine = FakeMachine(passkey: "4821")
        machine.rejectStream = true
        var link = As11Link(credentials: nil, passkey: "4821")
        let r = run(&link, &machine)
        guard case .failed = link.phase else { return XCTFail("應失敗") }
        XCTAssertNil(r.paired)
    }

    func testBadServerProofFails() {
        var machine = FakeMachine(passkey: "4821")
        machine.badServerProof = true
        var link = As11Link(credentials: nil, passkey: "4821")
        let r = run(&link, &machine)
        guard case .failed = link.phase else { return XCTFail("應失敗") }
        XCTAssertNil(r.paired)
        XCTAssertFalse(machine.methods.contains("StartStream"))
    }

    func testRejectedSessionNeedsPairing() {
        var machine = FakeMachine(passkey: "4821", knownClient: nil)
        var link = As11Link(credentials: As11Credentials(clientId: "client-1", key: [UInt8](repeating: 1, count: 32)))
        let r = run(&link, &machine)
        guard case .failed = link.phase else { return XCTFail("應失敗") }
        XCTAssertTrue(r.needsPairing)
    }

    func testWrongKeyFailsIntegrity() {
        var first = FakeMachine(passkey: "4821")
        var pairLink = As11Link(credentials: nil, passkey: "4821")
        let creds = run(&pairLink, &first).paired!
        var machine = FakeMachine(passkey: "4821", knownClient: creds)
        var link = As11Link(credentials: As11Credentials(clientId: creds.clientId, key: [UInt8](repeating: 9, count: 32)))
        let r = run(&link, &machine)
        guard case .failed = link.phase else { return XCTFail("應失敗") }
        XCTAssertTrue(r.needsPairing)
        XCTAssertFalse(machine.methods.contains("StartStream"))
    }

    func testNotPairedAsksForPairing() {
        var link = As11Link(credentials: nil)
        let out = link.begin()
        XCTAssertTrue(out.send.isEmpty)
        XCTAssertTrue(out.needsPairing)
        guard case .failed = link.phase else { return XCTFail("應失敗") }
    }

    func testGarbageAndStrayPacketsIgnored() {
        var link = As11Link(credentials: As11Credentials(clientId: "c", key: [UInt8](repeating: 1, count: 32)))
        _ = link.begin()
        XCTAssertEqual(link.phase, .resuming)
        // 亂碼、還沒有金鑰的加密封包、沒人等的回應 id，都不影響狀態。
        var out = link.receive([0x01, 0x02, 0x03])
        out = link.receive(Fig.encode(vcid: As11Vcid.encRx, payload: [UInt8](repeating: 0, count: 48)))
        out = link.receive(Fig.encode(vcid: As11Vcid.plainRx, payload: Array(#"{"jsonrpc":"2.0","id":99,"result":{}}"#.utf8)))
        XCTAssertTrue(out.send.isEmpty)
        XCTAssertEqual(link.phase, .resuming)
    }

    /// 把一次 Output 送給機器、收回應（每 20 位元組一段），合併結果。
    private func exchange(_ link: inout As11Link, _ machine: inout FakeMachine, _ first: As11Link.Output)
        -> As11Link.Output {
        var all = As11Link.Output()
        let reply = machine.handle(first.send)
        var i = 0
        while i < reply.count {
            let o = link.receive(Array(reply[i..<min(i + 20, reply.count)]))
            all.send += o.send
            all.samples += o.samples
            if let r = o.report { all.report = r }
            i += 20
        }
        return all
    }

    func testRequestReportWhileStreaming() {
        var machine = FakeMachine(passkey: "4821")
        var link = As11Link(credentials: nil, passkey: "4821")
        _ = run(&link, &machine)
        let ask = link.requestReport()
        XCTAssertEqual(ask.send.count, 1)
        let got = exchange(&link, &machine, ask)
        XCTAssertEqual(machine.methods.last, "Get")
        XCTAssertEqual(machine.getParams, CpapReport.keys)
        XCTAssertEqual(got.report?.usageMinutes, 372)
        XCTAssertEqual(got.report?.ahi, 2.4)
        XCTAssertEqual(link.phase, .streaming)
    }

    func testRequestReportBeforeStreamingSendsNothing() {
        var link = As11Link(credentials: nil, pair: true)
        XCTAssertTrue(link.requestReport().send.isEmpty)
        _ = link.begin()
        XCTAssertTrue(link.requestReport().send.isEmpty)
    }

    func testReportErrorKeepsStreaming() {
        var machine = FakeMachine(passkey: "4821")
        machine.getValues = nil
        var link = As11Link(credentials: nil, passkey: "4821")
        _ = run(&link, &machine)
        let ask = link.requestReport()
        let got = exchange(&link, &machine, ask)
        XCTAssertNil(got.report)
        XCTAssertEqual(link.phase, .streaming)
    }

    func testOnlyWhitelistedMethodsAreSent() {
        var machine = FakeMachine(passkey: "4821")
        var link = As11Link(credentials: nil, passkey: "4821")
        _ = run(&link, &machine)
        for m in machine.methods { XCTAssertNotNil(As11Method(rawValue: m), m) }
    }
}
