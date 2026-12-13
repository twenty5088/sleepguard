import Foundation

/// 把電腦的快照轉成「這次才新到的樣本」。紅燈 stub。
public struct HubFeed: Sendable {
    public init() {}
    public var since: Double { -1 }
    public mutating func accept(_ s: HubSnapshot) -> [String: [(t: Double, sample: CpapSample)]] { [:] }
}
