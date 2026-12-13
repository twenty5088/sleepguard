import Foundation

/// 即時數據頁的一個數值。
public struct CpapLiveField: Equatable, Sendable {
    public let id: String
    public let title: String
    public let value: String
}

/// 即時數據頁的格式（紅燈階段的暫時實作）。
public enum CpapLive {
    public static let staleSeconds = 10.0
    public static func fields(_ s: CpapSample?) -> [CpapLiveField] { [] }
    public static func ageText(lastAt: Double?, now: Double, monitoring: Bool) -> String { "" }
    public static func isStale(lastAt: Double?, now: Double) -> Bool { false }
}

public struct CpapLivePoint: Equatable, Sendable {
    public let time: Double
    public let value: Double
}

/// 最近 10 分鐘的數值（紅燈階段的暫時實作）。
public struct CpapHistory: Sendable {
    public static let window = 600.0
    public struct Point: Equatable, Sendable {
        public let time: Double
        public let sample: CpapSample
    }
    public private(set) var points: [Point] = []
    public init() {}
    public mutating func append(_ s: CpapSample, at t: Double) {}
    public func series(_ key: KeyPath<CpapSample, Double?>, scale: Double = 1) -> [CpapLivePoint] { [] }
}
