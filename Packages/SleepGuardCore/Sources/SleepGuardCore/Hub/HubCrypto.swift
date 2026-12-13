import Crypto
import _CryptoExtras
import Foundation

/// 電腦中繼的錯誤。
public enum HubError: Error, Equatable, Sendable {
    /// 驗證失敗：密碼不對或資料被改過。
    case auth
    /// 不是信封格式。
    case format
    /// 連不到（附原因，給畫面看）。
    case unreachable(String)
    /// 回覆內容看不懂。
    case badReply
}

/// 由密碼推出的兩把金鑰（與電腦端 pc/hub/HubCrypto.cs 同一套）。
/// PBKDF2-HMAC-SHA256(密碼, "sleepguard-hub-v1", 100000, 64)：前 32 加密、後 32 驗證。
public struct HubKeys: Sendable {
    public static let iterations = 100_000
    let enc: [UInt8]
    let mac: [UInt8]

    public init(password: String) {
        let k = Self.pbkdf2(password: Array(password.utf8), salt: Array("sleepguard-hub-v1".utf8),
                            iterations: Self.iterations, length: 64)
        enc = Array(k[0..<32])
        mac = Array(k[32..<64])
    }

    static func pbkdf2(password: [UInt8], salt: [UInt8], iterations: Int, length: Int) -> [UInt8] {
        let key = SymmetricKey(data: password)
        var out: [UInt8] = []
        var block: UInt32 = 1
        while out.count < length {
            var u = Array(HMAC<SHA256>.authenticationCode(for: salt + withUnsafeBytes(of: block.bigEndian, Array.init), using: key))
            var t = u
            if iterations > 1 {
                for _ in 1..<iterations {
                    u = Array(HMAC<SHA256>.authenticationCode(for: u, using: key))
                    for i in 0..<32 { t[i] ^= u[i] }
                }
            }
            out += t
            block += 1
        }
        return Array(out.prefix(length))
    }
}

/// 信封：base64("SGH1" ‖ iv16 ‖ AES-256-CBC-PKCS7 ‖ HMAC-SHA256(驗證金鑰, 前面全部)32)。
public enum HubCrypto {
    static let magic: [UInt8] = Array("SGH1".utf8)

    public static func seal(_ json: Data, keys: HubKeys, iv: [UInt8]? = nil) throws -> String {
        let ivBytes = iv ?? (0..<16).map { _ in UInt8.random(in: 0...255) }
        let ct = try AES._CBC.encrypt(Array(json), using: SymmetricKey(data: keys.enc), iv: AES._CBC.IV(ivBytes: ivBytes))
        let head = magic + ivBytes + Array(ct)
        let tag = HMAC<SHA256>.authenticationCode(for: head, using: SymmetricKey(data: keys.mac))
        return Data(head + Array(tag)).base64EncodedString()
    }

    public static func open(_ box: String, keys: HubKeys) throws -> Data {
        guard let d = Data(base64Encoded: box.trimmingCharacters(in: .whitespacesAndNewlines)) else { throw HubError.format }
        let raw = Array(d)
        guard raw.count >= 4 + 16 + 16 + 32, Array(raw[0..<4]) == magic else { throw HubError.format }
        let body = raw.count - 32
        let mac = Array(raw[body...])
        guard HMAC<SHA256>.isValidAuthenticationCode(mac, authenticating: Array(raw[0..<body]),
                                                     using: SymmetricKey(data: keys.mac)) else { throw HubError.auth }
        do {
            let plain = try AES._CBC.decrypt(Array(raw[20..<body]), using: SymmetricKey(data: keys.enc),
                                             iv: AES._CBC.IV(ivBytes: Array(raw[4..<20])))
            return Data(plain)
        } catch {
            throw HubError.format
        }
    }
}
