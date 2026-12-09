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
        public init(time: Double, kind: AlarmKind) {
            self.time = time
            self.kind = kind
        }
    }

    public let start: Double?
    public let end: Double?
    public let spo2: [SpO2Point]
    public let therapy: [TherapySpan]
    public let alarms: [AlarmMark]
    public let bucketSeconds: Double

    public init(start: Double?, end: Double?, spo2: [SpO2Point], therapy: [TherapySpan], alarms: [AlarmMark],
                bucketSeconds: Double = 30) {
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
        for line in csv.split(separator: "\n") {
            let f = line.split(separator: ",", omittingEmptySubsequences: false)
            guard f.count >= 7, let t = NightLog.parseISO(f[0]) else { continue }
            times.append(t)
            if let v = Int(f[1]), let st = UInt8(f[4]) {
                let r = RingReading(state: st, spo2: v, motion: 0, heartRate: 0, battery: 0)
                if r.isWorn, r.spo2Valid { readings.append((t, v)) }
            }
            if let w = Double(f[5]) { watts.append((t, w)) }
            if f[6].hasPrefix("raised:"),
               let kind = AlarmKind(rawValue: String(f[6].dropFirst(7).prefix { $0 != " " })),
               kind.level != .reminder {
                alarms.append(AlarmMark(time: t, kind: kind))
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
        return NightChart(start: start, end: end, spo2: points,
                          therapy: therapySpans(watts, settings: settings, gap: wattsGapSeconds),
                          alarms: alarms.sorted { $0.time < $1.time }, bucketSeconds: bucketSeconds)
    }

    /// 送氣：≥ runWatts 送氣、< stopWatts 停止、中間沿用前一狀態（一開始視為停止）。
    /// 每筆樣本到下一筆之間用該筆的判定；間隔超過 `gap` 為無資料。最後一筆不產生區段。
    static func therapySpans(_ samples: [(t: Double, w: Double)], settings: AlarmSettings, gap: Double) -> [TherapySpan] {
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
            if cur.w >= settings.runWatts { state = .running } else if cur.w < settings.stopWatts { state = .stopped }
            let next = sorted[i + 1].t
            add(cur.t, next, next - cur.t > gap ? .noData : state)
        }
        return spans
    }
}
