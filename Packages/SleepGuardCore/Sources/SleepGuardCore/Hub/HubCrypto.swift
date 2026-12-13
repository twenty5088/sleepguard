import Foundation

/// 電腦中繼的錯誤。紅燈 stub。
public enum HubError: Error, Equatable, Sendable {
    case auth, format, unreachable(String), badReply
}

public struct HubKeys: Sendable {
    public init(password: String) {}
    static func pbkdf2(password: [UInt8], salt: [UInt8], iterations: Int, length: Int) -> [UInt8] { [] }
}

public enum HubCrypto {
    public static func seal(_ json: Data, keys: HubKeys, iv: [UInt8]? = nil) throws -> String { "" }
    public static func open(_ box: String, keys: HubKeys) throws -> Data { Data() }
}
