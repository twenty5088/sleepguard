/// 一晚的紀錄（只存在手機本機）。CSV 欄位：time,spo2,hr,motion,state,watts,event。
public struct NightLog: Sendable {
    public struct Row: Sendable {
        public let time: Double
        public let reading: RingReading?
        public let watts: Double?
        public let event: String?
    }

    public let startedAt: Double
    public let tzOffsetSeconds: Int
    public private(set) var rows: [Row] = []
    public private(set) var events: [(time: Double, event: AlarmEvent)] = []
    public private(set) var minSpO2: Int?

    public init(startedAt: Double, tzOffsetSeconds: Int = 28800) {
        self.startedAt = startedAt
        self.tzOffsetSeconds = tzOffsetSeconds
    }

    public mutating func append(reading r: RingReading, at t: Double) {
        rows.append(Row(time: t, reading: r, watts: nil, event: nil))
        if r.isWorn, r.spo2Valid { minSpO2 = min(minSpO2 ?? r.spo2, r.spo2) }
    }

    public mutating func append(watts: Double, at t: Double) {
        rows.append(Row(time: t, reading: nil, watts: watts, event: nil))
    }

    public mutating func append(event e: AlarmEvent, at t: Double) {
        events.append((t, e))
        let text: String
        switch e {
        case .raised(let k, let d): text = "raised:\(k.rawValue)" + (d.isEmpty ? "" : " \(d)")
        case .repeated(let k): text = "repeated:\(k.rawValue)"
        case .recovered(let k): text = "recovered:\(k.rawValue)"
        }
        rows.append(Row(time: t, reading: nil, watts: nil, event: text))
    }

    public mutating func append(note: String, at t: Double) {
        rows.append(Row(time: t, reading: nil, watts: nil, event: note))
    }

    public func csv() -> String {
        var lines = ["time,spo2,hr,motion,state,watts,event"]
        lines.reserveCapacity(rows.count + 1)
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
            lines.append(cols.joined(separator: ","))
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

    static func p2(_ v: Int) -> String { v < 10 ? "0\(v)" : "\(v)" }

    static func trim(_ w: Double) -> String {
        let tenths = Int((w * 10).rounded())
        return tenths % 10 == 0 ? "\(tenths / 10)" : "\(tenths / 10).\(abs(tenths % 10))"
    }
}

private extension String {
    func replacingCommas() -> String { String(map { $0 == "," ? ";" : $0 }) }
}
