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
    public var runWatts = 4.0
    public var runSeconds: Double = 10
    public var stopWatts = 2.0
    public var stopSeconds: Double = 20
    public var plugPollSeconds: Double = 5

    public var repeatUrgentSeconds: Double = 120
    public var repeatWarningSeconds: Double = 300

    public var phoneBatteryLow = 0.30
    public var ringBatteryLow = 15
    public var logRetentionNights = 30

    public init() {}

    enum CodingKeys: String, CodingKey, CaseIterable {
        case ringEnabled, plugEnabled, warmupSeconds
        case spo2Low, spo2LowSeconds, spo2Crit, spo2CritSeconds, spo2RecoverMargin, recoverSeconds
        case hrLow, hrHigh, hrSeconds, hrRecoverMargin
        case ringOffSeconds, ringWornRecoverSeconds, ringLostSeconds
        case plugLostSeconds, therapyNotStartedSeconds, runWatts, runSeconds, stopWatts, stopSeconds, plugPollSeconds
        case repeatUrgentSeconds, repeatWarningSeconds
        case phoneBatteryLow, ringBatteryLow, logRetentionNights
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
        repeatUrgentSeconds = try v(.repeatUrgentSeconds, d.repeatUrgentSeconds)
        repeatWarningSeconds = try v(.repeatWarningSeconds, d.repeatWarningSeconds)
        phoneBatteryLow = try v(.phoneBatteryLow, d.phoneBatteryLow)
        ringBatteryLow = try v(.ringBatteryLow, d.ringBatteryLow)
        logRetentionNights = try v(.logRetentionNights, d.logRetentionNights)
    }
}
