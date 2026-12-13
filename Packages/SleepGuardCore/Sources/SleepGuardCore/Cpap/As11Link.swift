import Foundation

/// 配對後得到的資料：clientId 與配對金鑰（機密，只存在手機 Keychain）。
public struct As11Credentials: Codable, Equatable, Sendable {
    public let clientId: String
    public let key: [UInt8]

    public init(clientId: String, key: [UInt8]) {
        self.clientId = clientId
        self.key = key
    }
}

/// 一次藍牙連線的握手流程（不碰藍牙本身，方便在 Linux 測試）：
/// 配對：StartKeyExchange → ConfirmKeyExchange → StartStream；
/// 已配對：RequestSession → CheckSessionIntegrity → StartStream。
/// 之後收到的 StreamData 轉成 CpapSample。只會送出 As11Method 白名單內的指令。
public struct As11Link: Sendable {
    public enum Phase: Equatable, Sendable {
        case idle, pairing, awaitingPasskey, resuming, starting, streaming
        case failed(String)
    }

    public struct Output: Equatable, Sendable {
        /// 要寫到 TX 特徵值的完整 FIG 封包（藍牙層自行切段）。
        public var send: [[UInt8]] = []
        public var samples: [CpapStreamSample] = []
        /// 剛配對成功：呼叫端要存進 Keychain。
        public var paired: As11Credentials?
        /// 沒有配對或配對已失效：要請使用者重新配對。
        public var needsPairing = false
        /// 機器回答了前一晚報告（requestReport 的 Get）。
        public var report: CpapReport?
        public init() {}
    }

    public private(set) var phase: Phase = .idle
    private var credentials: As11Credentials?
    private let pair: Bool
    private let passkey: String?
    private var serverKey: (b: [UInt8], salt: [UInt8])?
    private let privateKey: [UInt8]?
    private var srp: As11SRP.Client?
    private var srpResult: As11SRP.Result?
    /// 剛配對的資料：等 StartStream 的加密回應解得開（證明金鑰正確）才交給呼叫端儲存。
    private var unconfirmed: As11Credentials?
    private var resumeNonce: [UInt8]?
    private var sessionKey: [UInt8]?
    private var assembler = FigAssembler()
    private var nextId = 0
    private var pending: [Int: As11Method] = [:]

    /// pair＝重新配對：機器回應後螢幕顯示 4 位數，等 submitPasskey（測試可先給 passkey）。
    /// 否則用 credentials 恢復連線。
    public init(credentials: As11Credentials?, pair: Bool = false, passkey: String? = nil, privateKey: [UInt8]? = nil) {
        self.credentials = credentials
        self.pair = pair || passkey != nil
        self.passkey = passkey
        self.privateKey = privateKey
    }

    public mutating func begin() -> Output {
        var out = Output()
        assembler = FigAssembler()
        sessionKey = nil
        unconfirmed = nil
        pending = [:]
        if pair {
            phase = .pairing
            serverKey = nil
            let client = As11SRP.Client(privateKey: privateKey)
            srp = client
            send(.startKeyExchange, ["clientPk": As11Hex.encode(client.publicKey)], &out)
        } else if let c = credentials {
            phase = .resuming
            send(.requestSession, ["clientId": c.clientId], &out)
        } else {
            phase = .failed("尚未配對呼吸器")
            out.needsPairing = true
        }
        return out
    }

    public mutating func receive(_ chunk: [UInt8]) -> Output {
        var out = Output()
        for p in assembler.feed(chunk) {
            let plain: [UInt8]
            if p.vcid == As11Vcid.encRx {
                guard let key = sessionKey, let d = try? As11Cipher.decrypt(p.payload, key: key) else { continue }
                plain = d
            } else {
                plain = p.payload
            }
            switch As11Message.parse(plain) {
            case .notification(let method, let params):
                if method == "StreamData", phase == .streaming || phase == .starting, let params {
                    out.samples += CpapStream.samples(fromParams: params)
                }
            case .response(let id, let result, let error):
                guard let m = pending.removeValue(forKey: id) else { continue }
                if let error {
                    fail(m, error, &out)
                } else {
                    handle(m, result ?? [:], &out)
                }
            case nil:
                continue
            }
            if case .failed = phase { break }
        }
        return out
    }

    // MARK: -

    private mutating func send(_ m: As11Method, _ params: Any?, _ out: inout Output) {
        nextId += 1
        do {
            let json = try As11Rpc.request(m.rawValue, id: nextId, params: params)
            let payload: [UInt8]
            if m.isPlaintext {
                payload = json
            } else {
                guard let key = sessionKey else { phase = .failed("內部錯誤：沒有連線金鑰"); return }
                payload = try As11Cipher.encrypt(json, key: key)
            }
            pending[nextId] = m
            out.send.append(Fig.encode(vcid: m.isPlaintext ? As11Vcid.plainTx : As11Vcid.encTx, payload: payload))
        } catch {
            phase = .failed("內部錯誤：無法產生 \(m.rawValue)")
        }
    }

    private static func hex(_ r: [String: Any], _ key: String) -> [UInt8]? {
        guard let s = r[key] as? String, !s.isEmpty else { return nil }
        return As11Hex.decode(s)
    }

    private mutating func handle(_ m: As11Method, _ r: [String: Any], _ out: inout Output) {
        switch m {
        case .startKeyExchange:
            guard let b = Self.hex(r, "serverPk"), let salt = Self.hex(r, "salt") else {
                phase = .failed("機器回傳的配對資料有誤，請重試配對")
                return
            }
            serverKey = (b, salt)
            if let passkey {
                confirm(passkey, &out)
            } else {
                phase = .awaitingPasskey
            }
        case .confirmKeyExchange:
            guard let res = srpResult else { return }
            if let m2 = r["serverConfirmation"] as? String, !m2.isEmpty, As11Hex.decode(m2) != res.M2 {
                phase = .failed("機器的確認碼不符，配對中止（配對碼可能輸入錯誤）")
                return
            }
            guard let clientId = r["clientId"] as? String, !clientId.isEmpty, let nonce = Self.hex(r, "nonce") else {
                phase = .failed("機器沒有回傳配對資料，請重試配對")
                return
            }
            let c = As11Credentials(clientId: clientId, key: res.K)
            credentials = c
            unconfirmed = c
            sessionKey = As11Cipher.sessionKey(masterKey: res.K, nonce: nonce)
            startStream(&out)
        case .requestSession:
            guard let c = credentials, let challenge = Self.hex(r, "challenge"), let nonce = Self.hex(r, "nonce") else {
                phase = .failed("機器沒有回傳連線驗證資料")
                return
            }
            resumeNonce = nonce
            send(.checkSessionIntegrity,
                 ["response": As11Hex.encode(As11Cipher.integrityResponse(masterKey: c.key, challenge: challenge))], &out)
        case .checkSessionIntegrity:
            guard let c = credentials, let nonce = resumeNonce else { return }
            sessionKey = As11Cipher.sessionKey(masterKey: c.key, nonce: nonce)
            startStream(&out)
        case .startStream:
            phase = .streaming
            if let c = unconfirmed {
                out.paired = c
                unconfirmed = nil
            }
        case .get:
            out.report = CpapReport(result: r)
        case .getVersion, .getDateTime:
            break
        }
    }

    /// 讀前一晚報告（只在串流中送 Get；唯讀）。回答在 receive 的 Output.report。
    public mutating func requestReport() -> Output {
        var out = Output()
        guard phase == .streaming else { return out }
        send(.get, CpapReport.keys, &out)
        return out
    }

    /// 使用者輸入機器螢幕上的 4 位數。
    public mutating func submitPasskey(_ code: String) -> Output {
        var out = Output()
        guard phase == .awaitingPasskey else { return out }
        confirm(code.trimmingCharacters(in: .whitespaces), &out)
        return out
    }

    private mutating func confirm(_ code: String, _ out: inout Output) {
        guard let srp, let key = serverKey,
              let result = try? srp.process(serverPublicKey: key.b, salt: key.salt, passkey: code) else {
            phase = .failed("機器回傳的配對資料有誤，請重試配對")
            return
        }
        phase = .pairing
        srpResult = result
        send(.confirmKeyExchange, ["clientConfirmation": As11Hex.encode(result.M1)], &out)
    }

    private mutating func startStream(_ out: inout Output) {
        phase = .starting
        send(.startStream, CpapStream.startParams(), &out)
    }

    private mutating func fail(_ m: As11Method, _ error: String, _ out: inout Output) {
        switch m {
        case .startKeyExchange:
            phase = .failed("機器拒絕配對（\(error)）。請先在呼吸器選單開啟藍牙配對")
        case .confirmKeyExchange:
            phase = .failed("配對碼錯誤或機器拒絕配對（\(error)）")
        case .requestSession, .checkSessionIntegrity:
            phase = .failed("配對已失效，請到設定重新配對（\(error)）")
            out.needsPairing = true
        case .startStream:
            phase = .failed("無法開始讀取即時數值（\(error)）")
        case .getVersion, .getDateTime, .get:
            break
        }
    }
}
