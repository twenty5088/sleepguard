import Foundation

/// 即時數據頁的一個數值。
public struct CpapLiveField: Equatable, Sendable {
    public let id: String
    public let title: String
    public let value: String
}

/// 即時數據頁的格式。單位暫依 SD 卡 EDF（見 CpapSample），待真機確認。
public enum CpapLive {
    /// 超過這麼久沒收到數值就當作斷線（跟監控頁一致）。
    public static let staleSeconds = 10.0
    static let dash = "—"

    public static func fields(_ s: CpapSample?) -> [CpapLiveField] {
        func f(_ v: Double?, _ text: (Double) -> String) -> String { v.map(text) ?? dash }
        let one = CpapSample.one
        return [
            CpapLiveField(id: "maskPressure", title: "面罩壓力", value: f(s?.maskPressure) { "\(one($0)) cmH₂O" }),
            CpapLiveField(id: "leak", title: "漏氣", value: f(s?.leak) { "\(Int(($0 * 60).rounded())) L/min" }),
            CpapLiveField(id: "respRate", title: "呼吸次數", value: f(s?.respRate) { "\(Int($0.rounded())) 次/分" }),
            CpapLiveField(id: "tidalVolume", title: "潮氣量",
                          value: f(s?.tidalVolume) { "\(Int(CpapSample.milliliters($0).rounded())) mL" }),
            CpapLiveField(id: "minuteVent", title: "每分鐘通氣量", value: f(s?.minuteVent) { "\(one($0)) L/min" }),
            CpapLiveField(id: "pressures", title: "吸氣壓／呼氣壓",
                          value: s?.inspPressure == nil && s?.expPressure == nil ? dash
                              : "\(f(s?.inspPressure, one))／\(f(s?.expPressure, one)) cmH₂O"),
            CpapLiveField(id: "inspTime", title: "吸氣時間", value: f(s?.inspTime) { "\(one($0)) 秒" }),
            CpapLiveField(id: "ieRatio", title: "吸吐比", value: f(s?.ieRatio, one)),
            CpapLiveField(id: "snore", title: "打鼾", value: f(s?.snore, one)),
            CpapLiveField(id: "flowLimitation", title: "氣流受限", value: f(s?.flowLimitation, one)),
        ]
    }

    public static func isStale(lastAt: Double?, now: Double) -> Bool {
        guard let lastAt else { return true }
        return now - lastAt >= staleSeconds
    }

    public static func ageText(lastAt: Double?, now: Double, monitoring: Bool) -> String {
        guard monitoring else { return "未監控" }
        guard let lastAt else { return "還沒收到數據" }
        let age = max(0, Int((now - lastAt).rounded(.down)))
        return isStale(lastAt: lastAt, now: now) ? "已斷線 \(age) 秒" : "\(age) 秒前"
    }
}

public struct CpapLivePoint: Equatable, Sendable {
    public let time: Double
    public let value: Double
}

/// 最近 10 分鐘的數值，只在記憶體（整晚的紀錄另外在 NightLog）。
public struct CpapHistory: Sendable {
    public static let window = 600.0
    public struct Point: Equatable, Sendable {
        public let time: Double
        public let sample: CpapSample
    }
    public private(set) var points: [Point] = []
    public init() {}

    public mutating func append(_ s: CpapSample, at t: Double) {
        points.append(Point(time: t, sample: s))
        if let i = points.firstIndex(where: { $0.time >= t - Self.window }), i > 0 {
            points.removeFirst(i)
        }
    }

    public func series(_ key: KeyPath<CpapSample, Double?>, scale: Double = 1) -> [CpapLivePoint] {
        points.compactMap { p in p.sample[keyPath: key].map { CpapLivePoint(time: p.time, value: $0 * scale) } }
    }
}
