import Foundation

/// 呼吸器自己算的前一晚報告（螢幕 My Sleep View）。數字由呼吸器計算，App 只顯示、不判讀。
/// 紅燈 stub。
public struct CpapReport: Codable, Equatable, Sendable {
    public static let keys: [String] = []

    public var usageMinutes: Int?
    public var ahi: Double?
    public var apneaIndex: Double?
    public var hypopneaIndex: Double?
    public var obstructiveIndex: Double?
    public var centralIndex: Double?
    /// 漏氣 95 百分位（L/s）。
    public var leak95: Double?

    public init?(result: [String: Any]) { return nil }

    public var fields: [CpapLiveField] { [] }

    public static func readText(readAt: Double, now: Double) -> String { "" }
}
