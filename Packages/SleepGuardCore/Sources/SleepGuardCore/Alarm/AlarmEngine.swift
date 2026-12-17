public enum EngineInput: Sendable {
    case ring(RingReading)
    case ringDisconnected
    case therapy(TherapyState, watts: Double?)
    /// 呼吸器藍牙的推定狀態；detail 是通知內文（最新數值或斷線秒數）；noBreath＝送氣中但量不到呼吸。
    case cpap(CpapState, detail: String, noBreath: Bool = false)
    case phoneBattery(level: Double, charging: Bool)
}

/// 警報規則（設計文件 §6.5、§10）。時間一律由外部傳入（秒）。
///
/// 每種警報有一個追蹤器：
/// - 觸發：條件連續成立 `hold` 秒，且已過暖機期。
/// - 恢復：恢復條件（含遲滯）連續成立 `recover` 秒。
/// - 按「我知道了」後不再響；條件仍在且過了 repeat 秒會再響（.repeated）。提醒類只通知、不響。
public struct AlarmEngine: Sendable {
    struct Track: Sendable {
        var condition: Bool?      // nil＝目前資料無法判斷（例如讀值無效），不累積也不恢復
        var recovering: Bool?
        var since: Double?
        var recoverSince: Double?
        var unknownSince: Double?
        var active = false
        var ackAt: Double?
        var detail = ""
    }

    /// 由戒指讀值驅動的警報：只在收到讀值時判斷，避免沿用過時資料。
    static let readingKinds: Set<AlarmKind> = [.spo2Low, .spo2Crit, .hrAbnormal, .ringOff, .ringBattery]
    /// 讀值間隔超過這個秒數，視為中斷，重新起算持續時間。
    static let gapReset: Double = 5

    let settings: AlarmSettings
    let startedAt: Double
    private var tracks: [AlarmKind: Track] = [:]
    private var lastReadingAt: Double?
    private var therapyEverRunning = false

    public init(settings: AlarmSettings, startedAt: Double) {
        self.settings = settings
        self.startedAt = startedAt
    }

    public var active: Set<AlarmKind> { Set(tracks.filter { $0.value.active }.keys) }
    public var ringing: Set<AlarmKind> {
        Set(tracks.filter { $0.value.active && $0.value.ackAt == nil && $0.key.level != .reminder }.keys)
    }

    public mutating func acknowledge(_ kind: AlarmKind, at t: Double) {
        guard tracks[kind]?.active == true, kind.level != .reminder else { return }
        tracks[kind]?.ackAt = t
    }

    public mutating func handle(_ input: EngineInput, at t: Double) -> [AlarmEvent] {
        switch input {
        case .ring(let r):
            guard settings.ringEnabled else { return [] }
            if let last = lastReadingAt, t - last > Self.gapReset {
                for k in Self.readingKinds { tracks[k]?.since = nil; tracks[k]?.recoverSince = nil }
            }
            lastReadingAt = t
            setRing(r)
            set(.ringLost, condition: false, recovering: true)
            return evaluate(at: t, kinds: Self.readingKinds.union([.ringLost]))
        case .ringDisconnected:
            return []
        case .therapy(let state, let watts):
            guard settings.plugEnabled else { return [] }
            if state == .running { therapyEverRunning = true }
            let w = watts.map { "耗電 \(Self.fmt($0)) W" } ?? "讀不到耗電"
            switch state {
            case .running:
                set(.therapyStop, condition: false, recovering: true, detail: w)
                set(.plugLost, condition: false, recovering: true)
                set(.therapyNotStarted, condition: false, recovering: true)
            case .stopped:
                set(.therapyStop, condition: true, recovering: false, detail: w)
                set(.plugLost, condition: false, recovering: true)
            case .unknown:
                set(.plugLost, condition: false, recovering: true)
            case .unreachable:
                set(.plugLost, condition: true, recovering: false, detail: "連續讀不到插座")
            }
            return evaluate(at: t, kinds: [.therapyStop, .plugLost, .therapyNotStarted])
        case .cpap(let state, let detail, let noBreath):
            guard settings.cpapEnabled else { return [] }
            switch state {
            case .running, .leaking:
                therapyEverRunning = true
                set(.cpapMaskOff, condition: state == .leaking, recovering: state == .running, detail: detail)
                set(.cpapNoBreath, condition: noBreath, recovering: !noBreath, detail: detail)
                set(.cpapStopped, condition: false, recovering: true, detail: detail)
                set(.cpapLost, condition: false, recovering: true)
                set(.therapyNotStarted, condition: false, recovering: true)
            case .stopped:
                set(.cpapStopped, condition: true, recovering: false, detail: detail)
                // 停機時看不到漏氣：不新觸發、也不宣告恢復，等重新送氣再判斷。
                set(.cpapMaskOff, condition: false, recovering: false)
                set(.cpapNoBreath, condition: false, recovering: false)
                set(.cpapLost, condition: false, recovering: true)
            case .unknown:
                set(.cpapLost, condition: false, recovering: true)
            case .unreachable:
                set(.cpapLost, condition: true, recovering: false, detail: detail)
            }
            return evaluate(at: t, kinds: [.cpapMaskOff, .cpapStopped, .cpapNoBreath, .cpapLost, .therapyNotStarted])
        case .phoneBattery(let level, let charging):
            let low = level < settings.phoneBatteryLow && !charging
            let ok = charging || level >= settings.phoneBatteryLow + 0.05
            set(.phoneBattery, condition: low, recovering: ok, detail: "手機電量 \(Int((level * 100).rounded()))%")
            return evaluate(at: t, kinds: [.phoneBattery])
        }
    }

    /// 每秒呼叫：判斷時間型警報（斷線、遲遲沒送氣）、延後觸發的警報、以及重響。
    public mutating func tick(at t: Double) -> [AlarmEvent] {
        var kinds: Set<AlarmKind> = [.therapyStop, .plugLost, .phoneBattery]
        if settings.ringEnabled {
            let last = lastReadingAt ?? startedAt
            let lost = t - last >= settings.ringLostSeconds
            set(.ringLost, condition: lost, recovering: !lost, detail: "已 \(Int(t - last)) 秒沒有收到戒指資料")
            kinds.insert(.ringLost)
        }
        if settings.plugEnabled || settings.cpapEnabled {
            let notStarted = !therapyEverRunning && t - startedAt >= settings.therapyNotStartedSeconds
            set(.therapyNotStarted, condition: notStarted, recovering: therapyEverRunning,
                detail: "開始監控後 \(Int((t - startedAt) / 60)) 分鐘仍未偵測到送氣")
            kinds.insert(.therapyNotStarted)
        }
        return evaluate(at: t, kinds: kinds)
    }

    // MARK: - 內部

    private mutating func setRing(_ r: RingReading) {
        let s = settings
        let valid = r.isWorn && r.spo2Valid
        set(.ringOff, condition: !valid, recovering: valid, detail: r.isWorn ? "血氧讀值無效（\(r.spo2)）" : "戒指未配戴")
        if valid {
            set(.spo2Low, condition: r.spo2 < s.spo2Low, recovering: r.spo2 >= s.spo2Low + s.spo2RecoverMargin,
                detail: "SpO2 \(r.spo2)%")
            set(.spo2Crit, condition: r.spo2 < s.spo2Crit, recovering: r.spo2 >= s.spo2Crit + s.spo2RecoverMargin,
                detail: "SpO2 \(r.spo2)%")
            let hrBad = r.heartRate < s.hrLow || r.heartRate > s.hrHigh
            let hrOk = r.heartRate >= s.hrLow + s.hrRecoverMargin && r.heartRate <= s.hrHigh - s.hrRecoverMargin
            set(.hrAbnormal, condition: hrBad, recovering: hrOk, detail: "心率 \(r.heartRate)")
        } else {
            for k in [AlarmKind.spo2Low, .spo2Crit, .hrAbnormal] { set(k, condition: nil, recovering: nil) }
        }
        set(.ringBattery, condition: r.battery < s.ringBatteryLow, recovering: r.battery >= s.ringBatteryLow + 5,
            detail: "戒指電量 \(r.battery)%")
    }

    private mutating func set(_ k: AlarmKind, condition: Bool?, recovering: Bool?, detail: String? = nil) {
        var tr = tracks[k] ?? Track()
        tr.condition = condition
        tr.recovering = recovering
        if let detail, condition == true || !tr.active { tr.detail = detail }
        tracks[k] = tr
    }

    private func hold(_ k: AlarmKind) -> Double {
        switch k {
        case .spo2Low: settings.spo2LowSeconds
        case .spo2Crit: settings.spo2CritSeconds
        case .hrAbnormal: settings.hrSeconds
        case .ringOff: settings.ringOffSeconds
        default: 0
        }
    }

    private func recoverHold(_ k: AlarmKind) -> Double {
        switch k {
        case .spo2Low, .spo2Crit, .hrAbnormal: settings.recoverSeconds
        case .ringOff: settings.ringWornRecoverSeconds
        default: 0
        }
    }

    private func repeatAfter(_ k: AlarmKind) -> Double {
        k.level == .urgent ? settings.repeatUrgentSeconds : settings.repeatWarningSeconds
    }

    private mutating func evaluate(at t: Double, kinds: Set<AlarmKind>) -> [AlarmEvent] {
        var out: [AlarmEvent] = []
        let warmedUp = t >= startedAt + settings.warmupSeconds
        for k in AlarmKind.allCases where kinds.contains(k) {
            guard var tr = tracks[k] else { continue }
            // 無法判斷（nil）時保留計時；連續無法判斷超過 gapReset 秒才歸零（審查 C1）。
            if tr.condition == nil {
                let u = tr.unknownSince ?? t
                tr.unknownSince = u
                if t - u > Self.gapReset { tr.since = nil }
            } else {
                tr.unknownSince = nil
            }
            if !tr.active {
                tr.recoverSince = nil
                if tr.condition == true {
                    let since = tr.since ?? t
                    tr.since = since
                    if warmedUp, t - since >= hold(k) {
                        tr.active = true
                        tr.ackAt = nil
                        out.append(.raised(k, detail: tr.detail))
                    }
                } else if tr.condition == false {
                    tr.since = nil
                }
            } else {
                tr.since = nil
                if tr.recovering == true {
                    let since = tr.recoverSince ?? t
                    tr.recoverSince = since
                    if t - since >= recoverHold(k) {
                        tr.active = false
                        tr.ackAt = nil
                        tr.recoverSince = nil
                        out.append(.recovered(k))
                    }
                } else {
                    tr.recoverSince = nil
                }
            }
            tracks[k] = tr
        }
        // 重響：所有已確認、仍在警報中的非提醒類。
        for (k, tr) in tracks where tr.active && k.level != .reminder {
            if let ack = tr.ackAt, t - ack >= repeatAfter(k) {
                tracks[k]?.ackAt = nil
                out.append(.repeated(k))
            }
        }
        return out
    }

    static func fmt(_ w: Double) -> String {
        let tenths = Int((w * 10).rounded())
        return "\(tenths / 10).\(abs(tenths % 10))"
    }
}
