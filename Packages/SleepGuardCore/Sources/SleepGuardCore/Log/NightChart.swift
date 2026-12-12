/// 夜間紀錄圖表資料：由 NightLog 的 CSV 解析而來（不改記錄格式）。
public struct NightChart: Equatable, Sendable {
    public struct SpO2Point: Equatable, Sendable {
        public let time: Double
        public let spo2: Int
        /// 曲線段落編號；中間有缺桶（沒戴、無效讀值）時加一，畫圖時斷開。
        public let segment: Int
        public init(time: Double, spo2: Int, segment: Int) {
            self.time = time
            self.spo2 = spo2
            self.segment = segment
        }
    }

    public enum Therapy: String, Equatable, Sendable { case running, stopped, noData }

    public struct TherapySpan: Equatable, Sendable {
        public let start: Double
        public let end: Double
        public let state: Therapy
        public init(start: Double, end: Double, state: Therapy) {
            self.start = start
            self.end = end
            self.state = state
        }
    }

    public struct AlarmMark: Equatable, Sendable {
        public let time: Double
        public let kind: AlarmKind
        /// 只記錄的來源（當時沒響）。
        public let silent: Bool
        public init(time: Double, kind: AlarmKind, silent: Bool = false) {
            self.time = time
            self.kind = kind
            self.silent = silent
        }
    }

    /// 呼吸器數值曲線的一點（30 秒一桶）；segment 意義同 SpO2Point。
    public struct ValuePoint: Equatable, Sendable {
        public let time: Double
        public let value: Double
        public let segment: Int
        public init(time: Double, value: Double, segment: Int) {
            self.time = time
            self.value = value
            self.segment = segment
        }
    }

    public let start: Double?
    public let end: Double?
    public let spo2: [SpO2Point]
    public let therapy: [TherapySpan]
    public let alarms: [AlarmMark]
    public let bucketSeconds: Double
    /// 呼吸器漏氣（每桶最大值，L/s）與呼吸頻率（每桶平均）；沒有呼吸器資料時為空。
    public let leak: [ValuePoint]
    public let respRate: [ValuePoint]
    public let cpapSummary: CpapNightSummary?

    public init(start: Double?, end: Double?, spo2: [SpO2Point], therapy: [TherapySpan], alarms: [AlarmMark],
                bucketSeconds: Double = 30, leak: [ValuePoint] = [], respRate: [ValuePoint] = [],
                cpapSummary: CpapNightSummary? = nil) {
        self.leak = leak
        self.respRate = respRate
        self.cpapSummary = cpapSummary
        self.start = start
        self.end = end
        self.spo2 = spo2
        self.therapy = therapy
        self.alarms = alarms
        self.bucketSeconds = bucketSeconds
    }

    /// 時間 t 所在血氧桶的值；那個桶沒有有效讀值時回 nil（不借用附近的值）。
    public func spo2(at t: Double) -> Int? {
        spo2.first { $0.time <= t && t < $0.time + bucketSeconds }?.spo2
    }

    /// 時間 t 的送氣狀態；不在任何區段內為 `.noData`。
    public func therapy(at t: Double) -> Therapy {
        therapy.first { $0.start <= t && t < $0.end }?.state ?? .noData
    }

    /// 前後都沒有相鄰點的孤立點（一段只有一點，折線畫不出來，要另外畫點）。
    public var isolatedPoints: [SpO2Point] {
        var count: [Int: Int] = [:]
        for p in spo2 { count[p.segment, default: 0] += 1 }
        return spo2.filter { count[$0.segment] == 1 }
    }

    /// 解析一晚的 CSV。壞掉的行（欄位不足、時間無法解析）直接略過。
    /// - 血氧：以第一筆時間對齊，每 `bucketSeconds` 一桶取有效讀值的最低值。
    public static func parse(csv: String, settings: AlarmSettings,
                             bucketSeconds: Double = 30, wattsGapSeconds: Double = 30) -> NightChart {
        var times: [Double] = []
        var readings: [(t: Double, spo2: Int)] = []
        var watts: [(t: Double, w: Double)] = []
        var alarms: [AlarmMark] = []
        var cpap: [CpapRow] = []
        for line in csv.split(separator: "\n") {
            let f = line.split(separator: ",", omittingEmptySubsequences: false)
            guard f.count >= 7, let t = NightLog.parseISO(f[0]) else { continue }
            times.append(t)
            if let v = Int(f[1]), let st = UInt8(f[4]) {
                let r = RingReading(state: st, spo2: v, motion: 0, heartRate: 0, battery: 0)
                if r.isWorn, r.spo2Valid { readings.append((t, v)) }
            }
            if let w = Double(f[5]) { watts.append((t, w)) }
            if f.count >= 12 {
                cpap.append(CpapRow(t: t, pressure: Double(f[7]), leak: Double(f[8]), rr: Double(f[9]),
                                    tv: Double(f[10]), mv: Double(f[11])))
            }
            // raised:＝有響；silent:＝只記錄的來源（沒響，圖上用灰色）。
            for (prefix, silent) in [("raised:", false), ("silent:", true)] where f[6].hasPrefix(prefix) {
                if let kind = AlarmKind(rawValue: String(f[6].dropFirst(prefix.count).prefix { $0 != " " })),
                   kind.level != .reminder {
                    alarms.append(AlarmMark(time: t, kind: kind, silent: silent))
                }
            }
        }
        guard let start = times.min(), let end = times.max() else {
            return NightChart(start: nil, end: nil, spo2: [], therapy: [], alarms: [], bucketSeconds: bucketSeconds)
        }

        var buckets: [Int: Int] = [:]
        for r in readings {
            let idx = Int((r.t - start) / bucketSeconds)
            buckets[idx] = min(buckets[idx] ?? r.spo2, r.spo2)
        }
        var points: [SpO2Point] = []
        var segment = 0
        var prev: Int?
        for idx in buckets.keys.sorted() {
            if let p = prev, idx - p > 1 { segment += 1 }
            points.append(SpO2Point(time: start + Double(idx) * bucketSeconds, spo2: buckets[idx]!, segment: segment))
            prev = idx
        }
        let sortedAlarms = alarms.sorted { $0.time < $1.time }
        let pressure = cpap.map { (t: $0.t, w: $0.pressure ?? 0) }
        let cpapSpans = spans(pressure, run: settings.cpapRunPressure, stop: settings.cpapStopPressure, gap: wattsGapSeconds)
        let therapy = watts.isEmpty && !cpap.isEmpty
            ? cpapSpans : therapySpans(watts, settings: settings, gap: wattsGapSeconds)
        let leakPoints = bucketed(cpap.compactMap { r in r.leak.map { (r.t, $0) } }, start: start, bucket: bucketSeconds) {
            $0.max() ?? 0
        }
        let rrPoints = bucketed(cpap.compactMap { r in r.rr.map { (r.t, $0) } }, start: start, bucket: bucketSeconds) {
            $0.reduce(0, +) / Double($0.count)
        }
        let summary = cpap.isEmpty ? nil : CpapNightSummary.make(rows: cpap, spans: cpapSpans, alarms: sortedAlarms,
                                                                 settings: settings)
        return NightChart(start: start, end: end, spo2: points, therapy: therapy, alarms: sortedAlarms,
                          bucketSeconds: bucketSeconds, leak: leakPoints, respRate: rrPoints, cpapSummary: summary)
    }

    /// 依時間分桶（以 start 對齊），每桶用 combine 合併；中間缺桶時 segment 加一。
    static func bucketed(_ samples: [(Double, Double)], start: Double, bucket: Double,
                         combine: ([Double]) -> Double) -> [ValuePoint] {
        var buckets: [Int: [Double]] = [:]
        for (t, v) in samples { buckets[Int((t - start) / bucket), default: []].append(v) }
        var out: [ValuePoint] = []
        var segment = 0
        var prev: Int?
        for idx in buckets.keys.sorted() {
            if let p = prev, idx - p > 1 { segment += 1 }
            out.append(ValuePoint(time: start + Double(idx) * bucket, value: combine(buckets[idx]!), segment: segment))
            prev = idx
        }
        return out
    }

    /// 送氣：≥ runWatts 送氣、< stopWatts 停止、中間沿用前一狀態（一開始視為停止）。
    /// 每筆樣本到下一筆之間用該筆的判定；間隔超過 `gap` 為無資料。最後一筆不產生區段。
    static func therapySpans(_ samples: [(t: Double, w: Double)], settings: AlarmSettings, gap: Double) -> [TherapySpan] {
        spans(samples, run: settings.runWatts, stop: settings.stopWatts, gap: gap)
    }

    /// 數值 ≥ run 為送氣、< stop 為停止、中間沿用前一狀態（插座耗電與呼吸器面罩壓共用）。
    static func spans(_ samples: [(t: Double, w: Double)], run: Double, stop: Double, gap: Double) -> [TherapySpan] {
        let sorted = samples.sorted { $0.t < $1.t }
        var spans: [TherapySpan] = []
        var state = Therapy.stopped
        func add(_ a: Double, _ b: Double, _ s: Therapy) {
            if let last = spans.last, last.state == s, last.end == a {
                spans[spans.count - 1] = TherapySpan(start: last.start, end: b, state: s)
            } else {
                spans.append(TherapySpan(start: a, end: b, state: s))
            }
        }
        for (i, cur) in sorted.enumerated() where i + 1 < sorted.count {
            if cur.w >= run { state = .running } else if cur.w < stop { state = .stopped }
            let next = sorted[i + 1].t
            add(cur.t, next, next - cur.t > gap ? .noData : state)
        }
        return spans
    }
}
