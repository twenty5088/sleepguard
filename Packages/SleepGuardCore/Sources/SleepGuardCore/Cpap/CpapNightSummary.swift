/// CSV 裡的一筆呼吸器列。
struct CpapRow: Sendable {
    let t: Double
    let pressure: Double?
    let leak: Double?
    let rr: Double?
    let tv: Double?
    let mv: Double?
}

/// 一晚的呼吸器摘要（紀錄分頁顯示）。統計只算送氣中（面罩壓 ≥ cpapRunPressure）的數值。
public struct CpapNightSummary: Equatable, Sendable {
    /// 使用時間（秒）：面罩壓判定為送氣中的總長。
    public let usageSeconds: Double
    public let maskOffAlarms: Int
    public let stopAlarms: Int
    /// 漏氣（L/s）中位數與 95 百分位。
    public let leakMedian: Double?
    public let leak95: Double?
    public let respRateMean: Double?
    public let tidalVolumeML: Double?
    public let minuteVentMean: Double?

    public init(usageSeconds: Double, maskOffAlarms: Int, stopAlarms: Int, leakMedian: Double?, leak95: Double?,
                respRateMean: Double?, tidalVolumeML: Double?, minuteVentMean: Double?) {
        self.usageSeconds = usageSeconds
        self.maskOffAlarms = maskOffAlarms
        self.stopAlarms = stopAlarms
        self.leakMedian = leakMedian
        self.leak95 = leak95
        self.respRateMean = respRateMean
        self.tidalVolumeML = tidalVolumeML
        self.minuteVentMean = minuteVentMean
    }

    static func make(rows: [CpapRow], spans: [NightChart.TherapySpan], alarms: [NightChart.AlarmMark],
                     settings: AlarmSettings) -> CpapNightSummary {
        let running = rows.filter { ($0.pressure ?? 0) >= settings.cpapRunPressure }
        let leaks = running.compactMap(\.leak).sorted()
        func mean(_ v: [Double]) -> Double? { v.isEmpty ? nil : v.reduce(0, +) / Double(v.count) }
        func pct(_ p: Double) -> Double? {
            leaks.isEmpty ? nil : leaks[Int((p * Double(leaks.count - 1)).rounded())]
        }
        return CpapNightSummary(
            usageSeconds: spans.filter { $0.state == .running }.reduce(0) { $0 + $1.end - $1.start },
            maskOffAlarms: alarms.filter { $0.kind == .cpapMaskOff }.count,
            stopAlarms: alarms.filter { $0.kind == .cpapStopped }.count,
            leakMedian: pct(0.5),
            leak95: pct(0.95),
            respRateMean: mean(running.compactMap(\.rr)),
            tidalVolumeML: mean(running.compactMap(\.tv)).map(CpapSample.milliliters),
            minuteVentMean: mean(running.compactMap(\.mv)))
    }

    /// 例：「使用 6 小時 12 分・漏氣中位 6 L/min・95% 18 L/min・呼吸 14 次/分・潮氣量 450 mL」。
    public var displayLines: [String] {
        let mins = Int(usageSeconds / 60)
        var lines = ["使用 \(mins / 60) 小時 \(mins % 60) 分"]
        if let m = leakMedian, let p = leak95 {
            lines.append("漏氣中位 \(Int((m * 60).rounded())) L/min、95% \(Int((p * 60).rounded())) L/min")
        }
        var breath: [String] = []
        if let r = respRateMean { breath.append("呼吸 \(Int(r.rounded())) 次/分") }
        if let t = tidalVolumeML { breath.append("潮氣量 \(Int(t.rounded())) mL") }
        if let v = minuteVentMean { breath.append("分鐘通氣 \(CpapSample.one(v)) L/min") }
        if !breath.isEmpty { lines.append(breath.joined(separator: "、")) }
        lines.append("面罩漏氣警報 \(maskOffAlarms) 次、停止治療警報 \(stopAlarms) 次")
        return lines
    }
}
