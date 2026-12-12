import Crypto
import _CryptoExtras
import Foundation

// ResMed Air11（AirSense 11／AirCurve 11）藍牙協定。
// 依據 AirBreak-Plus（MIT，github.com/m-kozlowski/airbreak-plus）docs/as11/ 的說明自行實作。
// 安全：只產生白名單內的讀取類指令（As11Method），其餘一律拒絕。

public enum As11Error: Error, Equatable, Sendable {
    case notAllowed(String)
    case badCiphertext
    case badServerKey
    case serverProofMismatch
    case badReply(String)
    case rpcError(String)
    case timeout(String)
}

public enum As11Hex {
    public static func encode(_ b: [UInt8]) -> String {
        let digits = Array("0123456789ABCDEF".utf8)
        var out: [UInt8] = []
        out.reserveCapacity(b.count * 2)
        for x in b { out += [digits[Int(x >> 4)], digits[Int(x & 0xF)]] }
        return String(decoding: out, as: UTF8.self)
    }

    /// 大小寫皆可；奇數長度前面補 0；有非十六進位字元回 nil。
    public static func decode(_ s: String) -> [UInt8]? {
        var chars = Array(s.utf8)
        if chars.count % 2 == 1 { chars.insert(0x30, at: 0) }
        func v(_ c: UInt8) -> UInt8? {
            switch c {
            case 0x30...0x39: c - 0x30
            case 0x41...0x46: c - 0x41 + 10
            case 0x61...0x66: c - 0x61 + 10
            default: nil
            }
        }
        var out: [UInt8] = []
        out.reserveCapacity(chars.count / 2)
        var i = 0
        while i < chars.count {
            guard let hi = v(chars[i]), let lo = v(chars[i + 1]) else { return nil }
            out.append(hi << 4 | lo)
            i += 2
        }
        return out
    }
}

// MARK: - FIG 封包

/// 虛擬通道：明文 JSON（配對／恢復連線）與加密 JSON（其餘指令）。
public enum As11Vcid {
    public static let plainTx: UInt16 = 0x0393
    public static let plainRx: UInt16 = 0x0392
    public static let encTx: UInt16 = 0x0397
    public static let encRx: UInt16 = 0x0396
}

public struct FigPacket: Equatable, Sendable {
    public let vcid: UInt16
    public let payload: [UInt8]
    public init(vcid: UInt16, payload: [UInt8]) {
        self.vcid = vcid
        self.payload = payload
    }
}

/// 封包格式（小端序）：[CAFEBABE][vcid u16][長度 u16][payload CRC32][header CRC32（第 4–11 位元組）][payload]。
public enum Fig {
    static let sync: [UInt8] = [0xBE, 0xBA, 0xFE, 0xCA]
    static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    public static func crc32(_ b: [UInt8]) -> UInt32 { crc32(b[...]) }

    static func crc32(_ b: ArraySlice<UInt8>) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for x in b { c = table[Int((c ^ UInt32(x)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFF_FFFF
    }

    static func le16(_ v: UInt16) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8)] }
    static func le32(_ v: UInt32) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 24)] }

    public static func encode(vcid: UInt16, payload: [UInt8]) -> [UInt8] {
        let header = le16(vcid) + le16(UInt16(payload.count)) + le32(crc32(payload))
        return sync + header + le32(crc32(header)) + payload
    }
}

/// 把藍牙通知的片段組回完整封包。header 或內容 CRC 錯的封包丟棄，並往後找下一個同步字。
public struct FigAssembler: Sendable {
    private var buf: [UInt8] = []
    public private(set) var dropped = 0

    public init() {}

    public mutating func feed(_ data: [UInt8]) -> [FigPacket] {
        buf += data
        var out: [FigPacket] = []
        while true {
            guard let idx = syncIndex() else {
                if buf.count > 3 { buf.removeFirst(buf.count - 3) }
                break
            }
            if idx > 0 { buf.removeFirst(idx) }
            guard buf.count >= 16 else { break }
            let header = Array(buf[4..<12])
            let hcrc = UInt32(buf[12]) | UInt32(buf[13]) << 8 | UInt32(buf[14]) << 16 | UInt32(buf[15]) << 24
            if Fig.crc32(header) != hcrc {
                buf.removeFirst(4)
                dropped += 1
                continue
            }
            let vcid = UInt16(header[0]) | UInt16(header[1]) << 8
            let len = Int(header[2]) | Int(header[3]) << 8
            let pcrc = UInt32(header[4]) | UInt32(header[5]) << 8 | UInt32(header[6]) << 16 | UInt32(header[7]) << 24
            guard buf.count >= 16 + len else { break }
            let payload = Array(buf[16..<(16 + len)])
            if Fig.crc32(payload) != pcrc {
                buf.removeFirst(4)
                dropped += 1
                continue
            }
            out.append(FigPacket(vcid: vcid, payload: payload))
            buf.removeFirst(16 + len)
        }
        return out
    }

    private func syncIndex() -> Int? {
        guard buf.count >= 4 else { return nil }
        for i in 0...(buf.count - 4) where buf[i] == 0xBE && buf[i + 1] == 0xBA && buf[i + 2] == 0xFE && buf[i + 3] == 0xCA {
            return i
        }
        return nil
    }
}

// MARK: - 加密通道

/// AES-256-CBC：[IV 16][AES( 長度 u16 LE + JSON + 補 0 到 16 的倍數 )]。
public enum As11Cipher {
    static func randomBytes(_ n: Int) -> [UInt8] {
        var g = SystemRandomNumberGenerator()
        return (0..<n).map { _ in UInt8.random(in: 0...255, using: &g) }
    }

    public static func encrypt(_ plain: [UInt8], key: [UInt8], iv: [UInt8]? = nil) throws -> [UInt8] {
        let iv = iv ?? randomBytes(16)
        var framed = [UInt8(plain.count & 0xFF), UInt8(plain.count >> 8 & 0xFF)] + plain
        if framed.count % 16 != 0 { framed += [UInt8](repeating: 0, count: 16 - framed.count % 16) }
        let ct = try AES._CBC.encrypt(framed, using: SymmetricKey(data: key), iv: AES._CBC.IV(ivBytes: iv))
        // swift-crypto 一律加 PKCS7 填充：輸入已是 16 的倍數，最後一整塊就是填充，去掉即是「不填充」的結果。
        return iv + Array(ct.prefix(framed.count))
    }

    public static func decrypt(_ data: [UInt8], key: [UInt8]) throws -> [UInt8] {
        guard data.count >= 32, (data.count - 16) % 16 == 0 else { throw As11Error.badCiphertext }
        let k = SymmetricKey(data: key)
        let iv = Array(data[0..<16])
        let ct = Array(data[16...])
        // 補一塊「PKCS7 整塊填充」的密文 E(最後一塊密文 XOR 0x10…)，讓 swift-crypto 去填充時剛好去掉它。
        let padBlock = Array(try AES._CBC.encrypt([UInt8](repeating: 0x10, count: 16), using: k,
                                                  iv: AES._CBC.IV(ivBytes: Array(ct.suffix(16)))).prefix(16))
        let plain = Array(try AES._CBC.decrypt(ct + padBlock, using: k, iv: AES._CBC.IV(ivBytes: iv)))
        guard plain.count >= 2 else { throw As11Error.badCiphertext }
        let n = Int(plain[0]) | Int(plain[1]) << 8
        guard n <= plain.count - 2 else { throw As11Error.badCiphertext }
        return Array(plain[2..<(2 + n)])
    }

    /// 連線金鑰 = SHA256(配對金鑰 ‖ nonce)。
    public static func sessionKey(masterKey: [UInt8], nonce: [UInt8]) -> [UInt8] {
        Array(SHA256.hash(data: masterKey + nonce))
    }

    /// 恢復連線時的回答 = HMAC-SHA256(配對金鑰, challenge)。
    public static func integrityResponse(masterKey: [UInt8], challenge: [UInt8]) -> [UInt8] {
        Array(HMAC<SHA256>.authenticationCode(for: challenge, using: SymmetricKey(data: masterKey)))
    }
}

// MARK: - SRP-6a 配對（RFC 5054 2048 位元、g = 2、SHA-256、沒有帳號字串）

public enum As11SRP {
    static let nHex = "AC6BDB41324A9A9BF166DE5E1389582FAF72B6651987EE07FC3192943DB56050A37329CBB4A099ED8193E0757767A13DD52312AB4B03310DCD7F48A9DA04FD50E8083969EDB767B0CF6095179A163AB3661A05FBD5FAAAE82918A9962F0B93B855F97993EC975EEAA80D740ADBF4FF747359D041D5C33EA71D281E446B14773BCA97B43A23FB801676BD207A436C6481F1D2B9078717461A5B9D32E688F87748544523B524B0D57D5EA77A2775D2ECFA032CFBDBF52FB3786160279004E57AE6AF874E7303CE53299CCC041C7BC308D82A5698F3A8D0C38271AE35F8E9DBFBB694B5C803D89F7AE435DE236D525F54759B65E372FCD68EF20FA7111F9E4AFF73"
    public static let modulus = BigUInt(bigEndian: As11Hex.decode(nHex)!)
    static let mont = Montgomery(modulus: modulus)
    static let g = BigUInt(2)

    static func pad(_ v: BigUInt) -> [UInt8] { v.bigEndian(padTo: 256) }
    static func sha(_ parts: [UInt8]...) -> [UInt8] { Array(SHA256.hash(data: parts.flatMap { $0 })) }

    public struct Result: Equatable, Sendable {
        /// 配對金鑰（之後恢復連線都靠它）。
        public let K: [UInt8]
        /// 送給機器的證明。
        public let M1: [UInt8]
        /// 機器應回傳的證明。
        public let M2: [UInt8]
    }

    public struct Client: Sendable {
        let a: BigUInt
        /// A = g^a mod N，固定 256 位元組。
        public let publicKey: [UInt8]

        public init(privateKey: [UInt8]? = nil) {
            var bytes = privateKey ?? As11Cipher.randomBytes(32)
            if BigUInt(bigEndian: bytes).isZero { bytes[bytes.count - 1] = 1 }
            a = BigUInt(bigEndian: bytes)
            publicKey = As11SRP.pad(As11SRP.mont.modPow(As11SRP.g, a))
        }

        public func process(serverPublicKey: [UInt8], salt: [UInt8], passkey: String) throws -> Result {
            guard serverPublicKey.count <= 256 else { throw As11Error.badServerKey }
            let B = BigUInt(bigEndian: serverPublicKey)
            let bReduced = As11SRP.mont.reduce(B)
            guard !bReduced.isZero else { throw As11Error.badServerKey }
            let bPad = As11SRP.pad(B)
            let N = As11SRP.modulus
            let k = BigUInt(bigEndian: As11SRP.sha(As11SRP.pad(N), As11SRP.pad(As11SRP.g)))
            let x = BigUInt(bigEndian: As11SRP.sha(salt, As11SRP.sha(Array(passkey.utf8))))
            let u = BigUInt(bigEndian: As11SRP.sha(publicKey, bPad))
            guard !u.isZero else { throw As11Error.badServerKey }
            let kgx = As11SRP.mont.mulMod(k, As11SRP.mont.modPow(As11SRP.g, x))
            let base = kgx < bReduced || kgx == bReduced ? bReduced - kgx : bReduced + N - kgx
            let S = As11SRP.mont.modPow(base, a + u * x)
            let K = As11SRP.sha(As11SRP.pad(S))
            let hn = As11SRP.sha(As11SRP.pad(N))
            let hg = As11SRP.sha(As11SRP.pad(As11SRP.g))
            let hx = zip(hn, hg).map { $0 ^ $1 }
            let m1 = As11SRP.sha(hx, salt, publicKey, bPad, K)
            let m2 = As11SRP.sha(publicKey, m1, K)
            return Result(K: K, M1: m1, M2: m2)
        }
    }
}

// MARK: - JSON-RPC

/// 允許送出的指令（全部是配對、恢復連線或讀取）。不在這裡的指令無法產生。
public enum As11Method: String, CaseIterable, Sendable {
    case startKeyExchange = "StartKeyExchange"
    case confirmKeyExchange = "ConfirmKeyExchange"
    case requestSession = "RequestSession"
    case checkSessionIntegrity = "CheckSessionIntegrity"
    case getVersion = "GetVersion"
    case getDateTime = "GetDateTime"
    case get = "Get"
    case startStream = "StartStream"

    public var jsonrpc: String {
        switch self {
        case .getDateTime, .get, .startStream: "1.0"
        default: "2.0"
        }
    }

    /// 配對與恢復連線走明文通道，其餘走加密通道。
    public var isPlaintext: Bool {
        switch self {
        case .startKeyExchange, .confirmKeyExchange, .requestSession, .checkSessionIntegrity: true
        default: false
        }
    }
}

public enum As11Rpc {
    /// 產生一筆請求的 JSON。不在白名單的指令丟 `.notAllowed`。
    public static func request(_ method: String, id: Int, params: Any? = nil) throws -> [UInt8] {
        guard let m = As11Method(rawValue: method) else { throw As11Error.notAllowed(method) }
        var o: [String: Any] = ["jsonrpc": m.jsonrpc, "method": m.rawValue, "id": id]
        if let params { o["params"] = params }
        return Array(try JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]))
    }
}

/// 機器送來的訊息：回應（有 id）或通知（HeartBeat、StreamData…）。
public enum As11Message {
    case response(id: Int, result: [String: Any]?, error: String?)
    case notification(method: String, params: [String: Any]?)

    public static func parse(_ bytes: [UInt8]) -> As11Message? {
        var candidates: [[UInt8]] = []
        var trimmed = bytes
        while let last = trimmed.last, last == 0 { trimmed.removeLast() }
        candidates.append(trimmed)
        if bytes.count >= 2 {
            let n = Int(bytes[0]) | Int(bytes[1]) << 8
            if n > 0, n <= bytes.count - 2 { candidates.append(Array(bytes[2..<(2 + n)])) }
        }
        for c in candidates {
            if let o = (try? JSONSerialization.jsonObject(with: Data(c))) as? [String: Any], let m = from(o) { return m }
        }
        return nil
    }

    static func from(_ o: [String: Any]) -> As11Message? {
        if let m = o["method"] as? String {
            return .notification(method: m, params: o["params"] as? [String: Any])
        }
        guard let raw = o["id"], let id = number(raw).flatMap({ Int(exactly: $0) }) ?? (raw as? String).flatMap({ Int($0) })
        else { return nil }
        var err: String?
        if let e = o["error"], !(e is NSNull) {
            if let d = e as? [String: Any] {
                let msg = d["message"] as? String ?? ""
                err = d["code"].flatMap(number).map { "\(Int($0)) \(msg)" } ?? msg
            } else {
                err = "\(e)"
            }
        }
        var result: [String: Any]?
        if let r = o["result"], !(r is NSNull) { result = r as? [String: Any] ?? ["value": r] }
        return .response(id: id, result: result, error: err)
    }

    /// JSON 數字（Linux／iOS 的 JSONSerialization 都可能給 NSNumber）。
    static func number(_ v: Any) -> Double? {
        if v is NSNull { return nil }
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let n = v as? NSNumber { return n.doubleValue }
        return nil
    }
}
