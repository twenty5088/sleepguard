import Foundation

/// 今晚誰戴血氧戒指。
public enum RingWearer: String, Codable, CaseIterable, Sendable {
    case son, kevin, wife

    public var displayName: String {
        switch self {
        case .son: "兒子"
        case .kevin: "Kevin"
        case .wife: "太太"
        }
    }

    /// 關掉這個名字的警報聲前要不要多確認一次：只有明確是大人（Kevin、太太）才不用。
    public static func needsSilenceConfirm(name: String?) -> Bool {
        ![RingWearer.kevin.displayName, RingWearer.wife.displayName].contains(name ?? "")
    }

    /// 戒指那些警報的標題換成「血氧戒指（名字）：…」（給 MonitorSession.renamed）。
    public var ringAlarmTitles: [AlarmKind: String] {
        var out: [AlarmKind: String] = [:]
        for k in AlarmKind.ringKinds { out[k] = "血氧戒指（\(displayName)）：\(k.title)" }
        return out
    }
}

/// 一個人的血氧門檻。
public struct SpO2Thresholds: Codable, Equatable, Sendable {
    public var low = 90
    public var lowSeconds: Double = 10
    public var crit = 85
    public var critSeconds: Double = 5

    public init(low: Int = 90, lowSeconds: Double = 10, crit: Int = 85, critSeconds: Double = 5) {
        self.low = low
        self.lowSeconds = lowSeconds
        self.crit = crit
        self.critSeconds = critSeconds
    }
}

/// 三個人各自的血氧門檻。
public struct PersonThresholds: Codable, Equatable, Sendable {
    public var son = SpO2Thresholds()
    public var kevin = SpO2Thresholds()
    public var wife = SpO2Thresholds()

    public init() {}

    public subscript(_ w: RingWearer) -> SpO2Thresholds {
        get {
            switch w {
            case .son: son
            case .kevin: kevin
            case .wife: wife
            }
        }
        set {
            switch w {
            case .son: son = newValue
            case .kevin: kevin = newValue
            case .wife: wife = newValue
            }
        }
    }
}
