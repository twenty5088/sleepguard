public enum TherapyState: String, Equatable, Sendable {
    case unknown, running, stopped, unreachable
}

/// 從插座耗電推定呼吸器是否在送氣（設計文件 §6.4）。
/// - 送氣中：耗電 ≥ runWatts 持續 runSeconds。
/// - 已停止：先前送氣中，耗電 < stopWatts 持續 stopSeconds（介於兩門檻之間視為仍在送氣）。
/// - 連不上：連續 plugLostSeconds 讀不到；恢復讀值後回到原本狀態。
public struct TherapyDetector: Sendable {
    let settings: AlarmSettings
    private var known: TherapyState = .unknown
    private var unreachable = false
    private var highSince: Double?
    private var lowSince: Double?
    private var missingSince: Double?

    public init(settings: AlarmSettings) { self.settings = settings }

    public var state: TherapyState { unreachable ? .unreachable : known }

    @discardableResult
    public mutating func feed(watts: Double?, at t: Double) -> TherapyState {
        guard let w = watts else {
            let since = missingSince ?? t
            missingSince = since
            if t - since >= settings.plugLostSeconds { unreachable = true }
            return state
        }
        missingSince = nil
        unreachable = false
        if w >= settings.runWatts {
            lowSince = nil
            let since = highSince ?? t
            highSince = since
            if known != .running, t - since >= settings.runSeconds { known = .running }
        } else {
            highSince = nil
            if known == .running, w < settings.stopWatts {
                let since = lowSince ?? t
                lowSince = since
                if t - since >= settings.stopSeconds { known = .stopped; lowSince = nil }
            } else {
                lowSince = nil
            }
        }
        return state
    }
}
