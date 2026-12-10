import Foundation

// 暫時空殼（TDD 紅燈用），下一個 commit 實作。

public struct UploadConfig: Equatable, Sendable {
    public var enabled: Bool
    public var url: String
    public var key: String
    public init(enabled: Bool = false, url: String = "", key: String = "") {
        self.enabled = enabled; self.url = url; self.key = key
    }
    public var trimmedURL: String { "" }
    public var trimmedKey: String { "" }
    public var isReady: Bool { false }
}

public enum UploadReply: Equatable, Sendable { case ok; case failed(String) }

public enum DriveUploadReplyText {
    public static let badFormat = ""
}

public enum DriveUpload {
    public static let intervalSeconds: Double = 600
    public static let timeoutSeconds: Double = 60
    public static func pingBody(key: String) -> Data { Data() }
    public static func uploadBody(key: String, name: String, csv: String) -> Data { Data() }
    public static func reply(status: Int?, body: Data?) -> UploadReply { .failed("") }
    public static func pending(nights: [(name: String, endedAt: Double)], uploaded: [String: Double], limit: Int = 2) -> [String] { ["x"] }
    public static func statusText(_ reply: UploadReply, at t: Double, tzOffsetSeconds: Int, isPing: Bool) -> String { "" }
}

public struct UploadScheduler: Sendable {
    public init(interval: Double = DriveUpload.intervalSeconds) {}
    public mutating func reset(at t: Double) {}
    public mutating func begin(at t: Double) -> Bool { false }
    public mutating func beginNow() -> Bool { false }
    public mutating func finish() {}
}
