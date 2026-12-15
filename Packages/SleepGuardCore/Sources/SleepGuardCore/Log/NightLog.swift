/// 一晚的紀錄（只存在手機本機）。CSV 欄位：time,spo2,hr,motion,state,watts,event；
/// 有呼吸器藍牙數值的晚上再加 pressure,leak,rr,tv,mv（只有呼吸器列填這 5 欄）。
public struct NightLog: Sendable {
    public struct Row: Sendable {
        public let time: Double
        public let reading: RingReading?
        public let watts: Double?
        public let event: String?
        public var cpap: CpapSample? = nil
    }

    /// 監控中每隔多久存一次檔（Kevin 2026-12-11：5 分鐘一筆即可，存完就上傳）。
    public static let saveIntervalSeconds: Double = 300

    public let startedAt: Double
    public let tzOffsetSeconds: Int
    public private(set) var rows: [Row] = []
    public private(set) var events: [(time: Double, event: AlarmEvent)] = []
    public private(set) var minSpO2: Int?
    /// 今晚誰戴血氧戒指（顯示名稱）；有值時 CSV 第一列寫 `ringWearer:<名稱>`，電腦日報靠它分辨血氧是誰的。
    public var ringWearer: String?

    public init(startedAt: Double, tzOffsetSeconds: Int = 28800) {
        self.startedAt = startedAt
        self.tzOffsetSeconds = tzOffsetSeconds
    }

    /// 上一筆寫入的戒指列（秒、讀值），用來略過同一秒內的重複讀值。
    private var lastRing: (second: Int, reading: RingReading)?

    /// 戒指每秒被詢問十幾次、讀值每秒才更新一次：同一秒內 CSV 欄位（spo2、hr、motion、state）
    /// 和上一筆戒指列完全相同時不再寫入（電量不在 CSV 裡，不算差異）。
    public mutating func append(reading r: RingReading, at t: Double) {
        if r.isWorn, r.spo2Valid { minSpO2 = min(minSpO2 ?? r.spo2, r.spo2) }
        let second = Int(t.rounded(.down))
        if let last = lastRing, last.second == second, last.reading.spo2 == r.spo2,
           last.reading.heartRate == r.heartRate, last.reading.motion == r.motion, last.reading.state == r.state {
            return
        }
        lastRing = (second, r)
        rows.append(Row(time: t, reading: r, watts: nil, event: nil))
    }

    public mutating func append(watts: Double, at t: Double) {
        rows.append(Row(time: t, reading: nil, watts: watts, event: nil))
    }

    public mutating func append(cpap: CpapSample, at t: Double) {
        rows.append(Row(time: t, reading: nil, watts: nil, event: nil, cpap: cpap))
    }

    /// `muted`：只記錄的來源（不響）——只寫一列 `silent:` / `silent-recovered:`，不算進 `events`（警報次數）；重複提醒不寫。
    public mutating func append(event e: AlarmEvent, at t: Double, muted: Bool = false) {
        let text: String
        if muted {
            switch e {
            case .raised(let k, let d): text = "silent:\(k.rawValue)" + (d.isEmpty ? "" : " \(d)")
            case .repeated: return
            case .recovered(let k): text = "silent-recovered:\(k.rawValue)"
            }
        } else {
            events.append((t, e))
            switch e {
            case .raised(let k, let d): text = "raised:\(k.rawValue)" + (d.isEmpty ? "" : " \(d)")
            case .repeated(let k): text = "repeated:\(k.rawValue)"
            case .recovered(let k): text = "recovered:\(k.rawValue)"
            }
        }
        rows.append(Row(time: t, reading: nil, watts: nil, event: text))
    }

    /// 上一次寫入的報告列；報告沒變就不重寫（監控中每 10 分鐘讀一次）。
    private var lastReportNote: String?

    /// 呼吸器自己的報告（AHI 等）：內容和上一筆相同時不寫。
    public mutating func append(report r: CpapReport, at t: Double) {
        let note = r.csvNote
        guard note != lastReportNote else { return }
        lastReportNote = note
        append(note: note, at: t)
    }

    public mutating func append(note: String, at t: Double) {
        rows.append(Row(time: t, reading: nil, watts: nil, event: note))
    }

    public func csv() -> String {
        let hasCpap = rows.contains { $0.cpap != nil }
        var lines = ["time,spo2,hr,motion,state,watts,event" + (hasCpap ? ",pressure,leak,rr,tv,mv" : "")]
        lines.reserveCapacity(rows.count + 2)
        if let w = ringWearer, !w.isEmpty {
            lines.append(Self.isoString(startedAt, tzOffsetSeconds: tzOffsetSeconds) + ",,,,,,ringWearer:" + w.replacingCommas())
        }
        for row in rows {
            let r = row.reading
            let cols: [String] = [
                Self.isoString(row.time, tzOffsetSeconds: tzOffsetSeconds),
                r.map { "\($0.spo2)" } ?? "",
                r.map { "\($0.heartRate)" } ?? "",
                r.map { "\($0.motion)" } ?? "",
                r.map { "\($0.state)" } ?? "",
                row.watts.map { Self.trim($0) } ?? "",
                (row.event ?? "").replacingCommas(),
            ]
            var line = cols.joined(separator: ",")
            if let c = row.cpap {
                line += "," + [c.maskPressure, c.leak, c.respRate, c.tidalVolume, c.minuteVent]
                    .map { $0.map(Self.trim3) ?? "" }.joined(separator: ",")
            }
            lines.append(line)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// 不依賴 Foundation 的日期格式（Linux／iOS 結果一致）：yyyy-MM-ddTHH:mm:ss±hh:mm。
    public static func isoString(_ t: Double, tzOffsetSeconds: Int) -> String {
        let secs = Int(t.rounded(.down)) + tzOffsetSeconds
        var days = secs / 86400
        var rem = secs % 86400
        if rem < 0 { rem += 86400; days -= 1 }
        // Howard Hinnant 的 civil_from_days。
        let z = days + 719468
        let era = (z >= 0 ? z : z - 146096) / 146097
        let doe = z - era * 146097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        let y = yoe + era * 400 + (m <= 2 ? 1 : 0)
        let sign = tzOffsetSeconds >= 0 ? "+" : "-"
        let off = abs(tzOffsetSeconds)
        return "\(y)-\(p2(m))-\(p2(d))T\(p2(rem / 3600)):\(p2(rem % 3600 / 60)):\(p2(rem % 60))\(sign)\(p2(off / 3600)):\(p2(off % 3600 / 60))"
    }

    /// `isoString` 的反函式：只接受 `yyyy-MM-ddTHH:mm:ss±hh:mm`（25 字元），格式不符回 nil。
    public static func parseISO(_ s: Substring) -> Double? {
        let b = Array(s.utf8)
        guard b.count == 25, b[4] == 0x2D, b[7] == 0x2D, b[10] == 0x54, b[13] == 0x3A, b[16] == 0x3A, b[22] == 0x3A,
              b[19] == 0x2B || b[19] == 0x2D else { return nil }
        func num(_ from: Int, _ len: Int) -> Int? {
            var v = 0
            for i in from..<(from + len) {
                guard (0x30...0x39).contains(b[i]) else { return nil }
                v = v * 10 + Int(b[i] - 0x30)
            }
            return v
        }
        guard let y0 = num(0, 4), let m = num(5, 2), let d = num(8, 2), let hh = num(11, 2), let mi = num(14, 2),
              let ss = num(17, 2), let oh = num(20, 2), let om = num(23, 2),
              (1...12).contains(m), (1...31).contains(d), hh < 24, mi < 60, ss < 60, oh < 24, om < 60 else { return nil }
        // Howard Hinnant 的 days_from_civil。
        let y = m <= 2 ? y0 - 1 : y0
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (m > 2 ? m - 3 : m + 9) + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let days = era * 146097 + doe - 719468
        let offset = (oh * 3600 + om * 60) * (b[19] == 0x2D ? -1 : 1)
        return Double(days * 86400 + hh * 3600 + mi * 60 + ss - offset)
    }

    /// 最多 3 位小數、去掉尾端 0（8.46、0.125、14）。
    static func trim3(_ v: Double) -> String {
        let m = Int((v * 1000).rounded())
        let a = abs(m)
        var s = "\(m < 0 ? "-" : "")\(a / 1000)"
        var frac = a % 1000
        if frac != 0 {
            var digits = 3
            while frac % 10 == 0 { frac /= 10; digits -= 1 }
            let f = String(frac)
            s += "." + String(repeating: "0", count: digits - f.count) + f
        }
        return s
    }

    static func p2(_ v: Int) -> String { v < 10 ? "0\(v)" : "\(v)" }

    static func trim(_ w: Double) -> String {
        let tenths = Int((w * 10).rounded())
        return tenths % 10 == 0 ? "\(tenths / 10)" : "\(tenths / 10).\(abs(tenths % 10))"
    }
}

private extension String {
    func replacingCommas() -> String { String(map { $0 == "," ? ";" : $0 }) }
}
