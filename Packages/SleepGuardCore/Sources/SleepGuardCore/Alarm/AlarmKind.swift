public enum AlarmLevel: Int, Comparable, Codable, Sendable {
    case reminder, warning, urgent
    public static func < (a: AlarmLevel, b: AlarmLevel) -> Bool { a.rawValue < b.rawValue }
}

public enum AlarmKind: String, Codable, CaseIterable, Sendable {
    case spo2Crit, spo2Low, therapyStop, cpapMaskOff, cpapStopped, cpapNoBreath, hrAbnormal, ringOff, ringLost, therapyNotStarted, plugLost, cpapLost
    case phoneBattery, ringBattery

    public var level: AlarmLevel {
        switch self {
        case .spo2Low, .spo2Crit, .therapyStop, .cpapMaskOff, .cpapStopped, .cpapNoBreath: .urgent
        case .hrAbnormal, .ringOff, .ringLost, .therapyNotStarted, .plugLost, .cpapLost: .warning
        case .phoneBattery, .ringBattery: .reminder
        }
    }

    public var title: String {
        switch self {
        case .spo2Low: "血氧偏低"
        case .spo2Crit: "血氧過低"
        case .hrAbnormal: "心率異常"
        case .ringOff: "戒指脫落"
        case .ringLost: "戒指斷線"
        case .therapyStop: "呼吸器停止送氣（可能拔面罩）"
        case .therapyNotStarted: "呼吸器尚未開始送氣"
        case .plugLost: "插座連不上"
        case .cpapMaskOff: "面罩大量漏氣（可能拔面罩）"
        case .cpapStopped: "呼吸器停止治療（可能拔面罩）"
        case .cpapNoBreath: "送氣中但量不到呼吸（面罩可能移位）"
        case .cpapLost: "呼吸器藍牙斷線"
        case .phoneBattery: "手機電量低且未充電"
        case .ringBattery: "戒指電量低"
        }
    }
}

public enum AlarmEvent: Equatable, Sendable {
    case raised(AlarmKind, detail: String)
    case repeated(AlarmKind)
    case recovered(AlarmKind)
}
