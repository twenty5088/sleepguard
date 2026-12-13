import Foundation

/// 把電腦的快照轉成「這次才新到的樣本」（每台各自記上次收到哪裡）。
public struct HubFeed: Sendable {
    private var last: [String: Double] = [:]

    public init() {}

    /// 下次要求 `since=` 用的值：有收過資料的各台中最早者（都沒收過＝0）。
    /// 沒資料的台（例如電腦連不到那台）不拉低它，免得每次都重抓整整 10 分鐘。
    public var since: Double { last.values.filter { $0 > 0 }.min() ?? 0 }

    /// 回傳每台新樣本（時間＝批次時間 − ageSeconds，由舊到新）。電腦時鐘往回跳超過 5 秒時該台重收；
    /// 批次時間比電腦現在還晚 5 秒以上（時鐘往回跳之前留下的）一律不收，免得每輪重播舊資料。
    public mutating func accept(_ s: HubSnapshot) -> [String: [(t: Double, sample: CpapSample)]] {
        var out: [String: [(t: Double, sample: CpapSample)]] = [:]
        for m in s.machines {
            var mark = last[m.tag] ?? 0
            if s.now < mark - 5 { mark = 0 }
            var got: [(t: Double, sample: CpapSample)] = []
            var newest = mark
            for b in m.batches.sorted(by: { $0.t < $1.t }) where b.t > mark && b.t <= s.now + 5 {
                got += b.samples.map { (t: b.t - $0.ageSeconds, sample: $0.sample) }
                newest = max(newest, b.t)
            }
            last[m.tag] = newest
            out[m.tag] = got
        }
        return out
    }

    /// 只留下離電腦現在 maxAge 秒內的樣本（太舊的不當成現在的數值）。
    public static func recent(_ list: [(t: Double, sample: CpapSample)], now: Double, maxAge: Double = 10) -> [CpapSample] {
        list.filter { now - $0.t <= maxAge }.map(\.sample)
    }
}
