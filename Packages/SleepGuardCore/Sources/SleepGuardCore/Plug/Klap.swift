import Crypto
import _CryptoExtras
import Foundation

/// TP-Link Tapo 本地 KLAP（v2）協定的雜湊與加解密。演算法依 python-kasa 0.10.2 的 KlapTransportV2 /
/// KlapEncryptionSession（只參考演算法，未複製程式碼；測試向量由該實作離線產生）。
public enum Klap {
    public static func authHash(email: String, password: String) -> [UInt8] {
        sha256(sha1(Array(email.utf8)) + sha1(Array(password.utf8)))
    }

    /// handshake1 回應後 16 bytes 之後的 32 bytes 應該等於這個值，否則帳密不對。
    public static func handshake1ServerHash(local: [UInt8], remote: [UInt8], auth: [UInt8]) -> [UInt8] {
        sha256(local + remote + auth)
    }

    /// handshake2 要 POST 的內容。
    public static func handshake2Payload(local: [UInt8], remote: [UInt8], auth: [UInt8]) -> [UInt8] {
        sha256(remote + local + auth)
    }

    static func sha256(_ b: [UInt8]) -> [UInt8] { Array(SHA256.hash(data: b)) }
    static func sha1(_ b: [UInt8]) -> [UInt8] { Array(Insecure.SHA1.hash(data: b)) }
}

public struct KlapSession: Sendable {
    private let keyBytes: [UInt8]
    private let ivBase: [UInt8]
    private let sig: [UInt8]
    public private(set) var seq: Int32

    public init(local: [UInt8], remote: [UInt8], auth: [UInt8]) {
        let material = local + remote + auth
        let ivFull = Klap.sha256(Array("iv".utf8) + material)
        let tail = ivFull[28..<32]
        let seq = tail.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        self.init(local: local, remote: remote, auth: auth, seq: Int32(bitPattern: seq))
    }

    /// 測試用：指定起始 seq。
    init(local: [UInt8], remote: [UInt8], auth: [UInt8], seq: Int32) {
        let material = local + remote + auth
        keyBytes = Array(Klap.sha256(Array("lsk".utf8) + material).prefix(16))
        ivBase = Array(Klap.sha256(Array("iv".utf8) + material).prefix(12))
        sig = Array(Klap.sha256(Array("ldk".utf8) + material).prefix(28))
        self.seq = seq
    }

    /// 加密一個請求。回傳要 POST 到 `/app/request?seq=<seq>` 的本體與這次的 seq。
    public mutating func encrypt(_ plaintext: [UInt8]) throws -> (body: [UInt8], seq: Int32) {
        seq &+= 1
        let ct = Array(try AES._CBC.encrypt(plaintext, using: SymmetricKey(data: keyBytes), iv: iv(for: seq)))
        let signature = Klap.sha256(sig + Self.bigEndian(seq) + ct)
        return (signature + ct, seq)
    }

    /// 解密裝置回應（前 32 bytes 是簽章），要用同一次請求的 seq。
    public func decrypt(_ body: [UInt8], seq: Int32) throws -> [UInt8] {
        guard body.count > 32, (body.count - 32) % 16 == 0 else { throw TapoError.badJSON }
        return Array(try AES._CBC.decrypt(Array(body[32...]), using: SymmetricKey(data: keyBytes), iv: iv(for: seq)))
    }

    private func iv(for seq: Int32) throws -> AES._CBC.IV {
        try AES._CBC.IV(ivBytes: ivBase + Self.bigEndian(seq))
    }

    static func bigEndian(_ v: Int32) -> [UInt8] {
        let u = UInt32(bitPattern: v)
        return [UInt8(u >> 24 & 0xFF), UInt8(u >> 16 & 0xFF), UInt8(u >> 8 & 0xFF), UInt8(u & 0xFF)]
    }
}
