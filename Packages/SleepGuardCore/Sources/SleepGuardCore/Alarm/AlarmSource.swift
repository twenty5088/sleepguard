import Foundation

/// 一個來源（血氧戒指、插座、某台呼吸器）的警報設定：要不要響、緊急／注意各用哪個聲音。
public struct SourceAlarm: Codable, Equatable, Sendable {
    /// false＝只記錄：照常判斷、顯示與寫紀錄，但不響、不通知。
    public var alarms: Bool
    public var urgentSound: AlarmSound
    public var warningSound: AlarmSound

    public init(alarms: Bool = true, urgentSound: AlarmSound = .classic, warningSound: AlarmSound = .classic) {
        self.alarms = alarms
        self.urgentSound = urgentSound
        self.warningSound = warningSound
    }

    /// 緊急用 urgentSound，其他（注意、提醒）用 warningSound。
    public func sound(for level: AlarmLevel) -> AlarmSound { level == .urgent ? urgentSound : warningSound }

    private enum CodingKeys: String, CodingKey { case alarms, urgentSound, warningSound }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        alarms = try c.decodeIfPresent(Bool.self, forKey: .alarms) ?? true
        urgentSound = (try? c.decodeIfPresent(AlarmSound.self, forKey: .urgentSound)) ?? .classic
        warningSound = (try? c.decodeIfPresent(AlarmSound.self, forKey: .warningSound)) ?? .classic
    }
}

public extension AlarmKind {
    /// 血氧戒指產生的警報。
    static let ringKinds: Set<AlarmKind> = [.spo2Crit, .spo2Low, .hrAbnormal, .ringOff, .ringLost, .ringBattery]
    /// 插座耗電產生的警報。
    static let plugKinds: Set<AlarmKind> = [.therapyStop, .therapyNotStarted, .plugLost]
    /// 呼吸器藍牙產生的警報（每台各自一個監控，「尚未開始送氣」也算那台的）。
    static let cpapKinds: Set<AlarmKind> = [.cpapMaskOff, .cpapStopped, .cpapNoBreath, .cpapLost, .therapyNotStarted]
}

/// 某個來源正在響的一項警報。
public struct RingingAlarm: Equatable, Sendable {
    /// 來源名稱（例如「血氧戒指」「兒子」）。
    public let source: String
    public let kind: AlarmKind
    /// 這一輪開始響的時間（確認後重響會更新）。
    public let since: Double
    public let sound: AlarmSound

    public init(source: String, kind: AlarmKind, since: Double, sound: AlarmSound) {
        self.source = source
        self.kind = kind
        self.since = since
        self.sound = sound
    }
}

/// 好幾個來源同時響時，決定手機要播哪一個的聲音。
public enum AlarmMixer {
    /// 等級最高者；同等級取最早響的；再相同取陣列中較前者。沒有在響的回 nil。
    public static func pick(_ alarms: [RingingAlarm]) -> RingingAlarm? {
        var best: RingingAlarm?
        for a in alarms {
            guard let b = best else { best = a; continue }
            if a.kind.level > b.kind.level || (a.kind.level == b.kind.level && a.since < b.since) { best = a }
        }
        return best
    }
}
