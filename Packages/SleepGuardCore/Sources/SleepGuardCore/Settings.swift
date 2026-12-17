/// 所有警報門檻（設計文件 §6.5、§10）。都可在 App 設定頁調整；血氧門檻請與醫師確認。
public struct AlarmSettings: Codable, Equatable, Sendable {
    public var ringEnabled = true
    public var plugEnabled = false
    public var warmupSeconds: Double = 60

    public var spo2Low = 90
    public var spo2LowSeconds: Double = 10
    public var spo2Crit = 85
    public var spo2CritSeconds: Double = 5
    public var spo2RecoverMargin = 2
    public var recoverSeconds: Double = 10

    public var hrLow = 50
    public var hrHigh = 150
    public var hrSeconds: Double = 15
    public var hrRecoverMargin = 5

    public var ringOffSeconds: Double = 30
    public var ringWornRecoverSeconds: Double = 5
    public var ringLostSeconds: Double = 30

    public var plugLostSeconds: Double = 60
    public var therapyNotStartedSeconds: Double = 600
    /// 2026-12-09 實測 AirCurve 11 + P110M：待機 2.5–3.6 W，送氣 18–70 W（剛啟動數秒 6.7 W）。
    public var runWatts = 10.0
    public var runSeconds: Double = 10
    public var stopWatts = 5.0
    public var stopSeconds: Double = 20
    public var plugPollSeconds: Double = 5

    /// 呼吸器藍牙（AirCurve 11）。門檻依設計文件，單位待真機確認：壓力 cmH2O、漏氣 L/s。
    public var cpapEnabled = false
    public var cpapRunPressure = 3.0
    public var cpapRunSeconds: Double = 10
    public var cpapStopPressure = 2.0
    public var cpapStopSeconds: Double = 15
    public var cpapLeakHigh = 1.0
    public var cpapLeakSeconds: Double = 15
    public var cpapLostSeconds: Double = 60
    /// 送氣中呼吸次數低於這個值（次/分）連續 cpapRrLowSeconds 秒＝量不到呼吸（鼻枕／面罩移位但仍在臉上，2026-12-17）。
    public var cpapRrLow = 6.0
    public var cpapRrLowSeconds: Double = 60

    public var repeatUrgentSeconds: Double = 120
    public var repeatWarningSeconds: Double = 300
    public var urgentSound = AlarmSound.classic
    public var warningSound = AlarmSound.classic
    /// 血氧戒指／插座各自的警報設定（舊版沒有時，聲音沿用上面兩個）。
    public var ringAlarm = SourceAlarm()
    public var plugAlarm = SourceAlarm()

    public var phoneBatteryLow = 0.30
    public var ringBatteryLow = 15
    public var logRetentionNights = 30

    /// 今晚誰戴血氧戒指，以及每個人各自的血氧門檻（舊設定：三人都用上面的 spo2 門檻）。
    public var ringWearer = RingWearer.son
    public var thresholds = PersonThresholds()

    public init() {}

    enum CodingKeys: String, CodingKey, CaseIterable {
        case ringEnabled, plugEnabled, warmupSeconds
        case spo2Low, spo2LowSeconds, spo2Crit, spo2CritSeconds, spo2RecoverMargin, recoverSeconds
        case hrLow, hrHigh, hrSeconds, hrRecoverMargin
        case ringOffSeconds, ringWornRecoverSeconds, ringLostSeconds
        case plugLostSeconds, therapyNotStartedSeconds, runWatts, runSeconds, stopWatts, stopSeconds, plugPollSeconds
        case cpapEnabled, cpapRunPressure, cpapRunSeconds, cpapStopPressure, cpapStopSeconds, cpapLeakHigh, cpapLeakSeconds
        case cpapLostSeconds, cpapRrLow, cpapRrLowSeconds
        case repeatUrgentSeconds, repeatWarningSeconds, urgentSound, warningSound, ringAlarm, plugAlarm
        case phoneBatteryLow, ringBatteryLow, logRetentionNights
        case ringWearer, thresholds
    }

    /// 缺少的欄位用預設值（App 升級新增欄位時，舊設定仍可讀）。
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) throws -> T {
            try c.decodeIfPresent(T.self, forKey: key) ?? fallback
        }
        let d = AlarmSettings()
        ringEnabled = try v(.ringEnabled, d.ringEnabled)
        plugEnabled = try v(.plugEnabled, d.plugEnabled)
        warmupSeconds = try v(.warmupSeconds, d.warmupSeconds)
        spo2Low = try v(.spo2Low, d.spo2Low)
        spo2LowSeconds = try v(.spo2LowSeconds, d.spo2LowSeconds)
        spo2Crit = try v(.spo2Crit, d.spo2Crit)
        spo2CritSeconds = try v(.spo2CritSeconds, d.spo2CritSeconds)
        spo2RecoverMargin = try v(.spo2RecoverMargin, d.spo2RecoverMargin)
        recoverSeconds = try v(.recoverSeconds, d.recoverSeconds)
        hrLow = try v(.hrLow, d.hrLow)
        hrHigh = try v(.hrHigh, d.hrHigh)
        hrSeconds = try v(.hrSeconds, d.hrSeconds)
        hrRecoverMargin = try v(.hrRecoverMargin, d.hrRecoverMargin)
        ringOffSeconds = try v(.ringOffSeconds, d.ringOffSeconds)
        ringWornRecoverSeconds = try v(.ringWornRecoverSeconds, d.ringWornRecoverSeconds)
        ringLostSeconds = try v(.ringLostSeconds, d.ringLostSeconds)
        plugLostSeconds = try v(.plugLostSeconds, d.plugLostSeconds)
        therapyNotStartedSeconds = try v(.therapyNotStartedSeconds, d.therapyNotStartedSeconds)
        runWatts = try v(.runWatts, d.runWatts)
        runSeconds = try v(.runSeconds, d.runSeconds)
        stopWatts = try v(.stopWatts, d.stopWatts)
        stopSeconds = try v(.stopSeconds, d.stopSeconds)
        plugPollSeconds = try v(.plugPollSeconds, d.plugPollSeconds)
        cpapEnabled = try v(.cpapEnabled, d.cpapEnabled)
        cpapRunPressure = try v(.cpapRunPressure, d.cpapRunPressure)
        cpapRunSeconds = try v(.cpapRunSeconds, d.cpapRunSeconds)
        cpapStopPressure = try v(.cpapStopPressure, d.cpapStopPressure)
        cpapStopSeconds = try v(.cpapStopSeconds, d.cpapStopSeconds)
        cpapLeakHigh = try v(.cpapLeakHigh, d.cpapLeakHigh)
        cpapLeakSeconds = try v(.cpapLeakSeconds, d.cpapLeakSeconds)
        cpapLostSeconds = try v(.cpapLostSeconds, d.cpapLostSeconds)
        cpapRrLow = try v(.cpapRrLow, d.cpapRrLow)
        cpapRrLowSeconds = try v(.cpapRrLowSeconds, d.cpapRrLowSeconds)
        repeatUrgentSeconds = try v(.repeatUrgentSeconds, d.repeatUrgentSeconds)
        repeatWarningSeconds = try v(.repeatWarningSeconds, d.repeatWarningSeconds)
        // 不認得的聲音名稱（例如之後版本移除的）不讓整份設定讀取失敗。
        urgentSound = (try? c.decodeIfPresent(AlarmSound.self, forKey: .urgentSound)) ?? d.urgentSound
        warningSound = (try? c.decodeIfPresent(AlarmSound.self, forKey: .warningSound)) ?? d.warningSound
        let legacy = SourceAlarm(alarms: true, urgentSound: urgentSound, warningSound: warningSound)
        ringAlarm = (try? c.decodeIfPresent(SourceAlarm.self, forKey: .ringAlarm)) ?? legacy
        plugAlarm = (try? c.decodeIfPresent(SourceAlarm.self, forKey: .plugAlarm)) ?? legacy
        phoneBatteryLow = try v(.phoneBatteryLow, d.phoneBatteryLow)
        ringBatteryLow = try v(.ringBatteryLow, d.ringBatteryLow)
        logRetentionNights = try v(.logRetentionNights, d.logRetentionNights)
        ringWearer = (try? c.decodeIfPresent(RingWearer.self, forKey: .ringWearer)) ?? .son
        if let t = try? c.decodeIfPresent(PersonThresholds.self, forKey: .thresholds) {
            thresholds = t
        } else {
            let legacy = SpO2Thresholds(low: spo2Low, lowSeconds: spo2LowSeconds, crit: spo2Crit, critSeconds: spo2CritSeconds)
            for w in RingWearer.allCases { thresholds[w] = legacy }
        }
        // v7 的舊預設 4 W / 2 W 在實機上偵測不到拔面罩（待機就有約 3 W），自動換成新預設。
        if runWatts == 4.0 && stopWatts == 2.0 {
            runWatts = d.runWatts
            stopWatts = d.stopWatts
        }
    }
}

public extension AlarmSettings {
    /// 緊急用 urgentSound，其他（注意、提醒）用 warningSound。
    func sound(for level: AlarmLevel) -> AlarmSound { level == .urgent ? urgentSound : warningSound }
}

public extension AlarmSettings {
    /// 套用今晚配戴者門檻的設定（血氧警報用這份）。
    func ringSession() -> AlarmSettings {
        var s = self
        let t = thresholds[ringWearer]
        s.spo2Low = t.low
        s.spo2LowSeconds = t.lowSeconds
        s.spo2Crit = t.crit
        s.spo2CritSeconds = t.critSeconds
        return s
    }

    /// 主監控（血氧戒指＋插座）用的設定：呼吸器改由每台各自的監控負責。
    var mainSession: AlarmSettings {
        var s = ringSession()
        s.cpapEnabled = false
        return s
    }

    /// 單台呼吸器監控用的設定：只看呼吸器。
    var cpapSession: AlarmSettings {
        var s = self
        s.ringEnabled = false
        s.plugEnabled = false
        s.cpapEnabled = true
        return s
    }

    /// 主監控裡不響的警報：關掉警報的來源，以及沒有任何來源開警報時的手機電量提醒。
    func mainMuted(anyAlarmOn: Bool) -> Set<AlarmKind> {
        var m: Set<AlarmKind> = []
        if !ringAlarm.alarms { m.formUnion(AlarmKind.ringKinds) }
        if !plugAlarm.alarms { m.formUnion(AlarmKind.plugKinds) }
        if !anyAlarmOn { m.insert(.phoneBattery) }
        return m
    }

    /// 今晚有沒有任何來源會響警報。
    func anyAlarmOn(machines: CpapMachines) -> Bool {
        (ringEnabled && ringAlarm.alarms) || (plugEnabled && plugAlarm.alarms) || machines.list.contains { $0.alarms }
    }
}
