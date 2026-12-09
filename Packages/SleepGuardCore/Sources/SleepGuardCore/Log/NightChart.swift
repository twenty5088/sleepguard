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

    public init(start: Double?, end: Double?, spo2: [SpO2Point], therapy: [TherapySpan], alarms: [AlarmMark]) {
        self.start = start
        self.end = end
        self.spo2 = spo2
        self.therapy = therapy
        self.alarms = alarms
    }

    /// 解析一晚的 CSV。壞掉的行（欄位不足、時間無法解析）直接略過。
    /// - 血氧：以第一筆時間對齊，每 `bucketSeconds` 一桶取有效讀值的最低值。
    public static func parse(csv: String, settings: AlarmSettings,
                             bucketSeconds: Double = 30, wattsGapSeconds: Double = 30) -> NightChart {
        var times: [Double] = []
        var readings: [(t: Double, spo2: Int)] = []
        for line in csv.split(separator: "\n") {
            let f = line.split(separator: ",", omittingEmptySubsequences: false)
            guard f.count >= 7, let t = NightLog.parseISO(f[0]) else { continue }
            times.append(t)
            if let v = Int(f[1]), let st = UInt8(f[4]) {
                let r = RingReading(state: st, spo2: v, motion: 0, heartRate: 0, battery: 0)
                if r.isWorn, r.spo2Valid { readings.append((t, v)) }
            }
        }
        guard let start = times.min(), let end = times.max() else {
            return NightChart(start: nil, end: nil, spo2: [], therapy: [], alarms: [])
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
        return NightChart(start: start, end: end, spo2: points, therapy: [], alarms: [])
    }
}
