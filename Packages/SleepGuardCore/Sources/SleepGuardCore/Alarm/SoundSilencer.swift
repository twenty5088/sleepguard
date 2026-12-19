/// 監控中把警報聲關掉多久（Kevin 2026-12-19）。
public enum SilenceDuration: String, CaseIterable, Sendable {
    case minutes30, hour1, untilStop

    /// nil＝到這次監控結束。
    public var seconds: Double? {
        switch self {
        case .minutes30: 1800
        case .hour1: 3600
        case .untilStop: nil
        }
    }

    public var title: String {
        switch self {
        case .minutes30: "30 分鐘"
        case .hour1: "1 小時"
        case .untilStop: "到這次監控結束"
        }
    }
}

/// 監控中暫時關掉哪些來源的警報聲、到什麼時候。只管這一次監控，不寫進設定。
public struct SoundSilencer: Equatable, Sendable {
    /// 來源 → 恢復時間（.infinity＝到監控結束）。
    private var until: [String: Double] = [:]

    public init() {}

    public var isEmpty: Bool { until.isEmpty }

    public func isSilenced(_ source: String) -> Bool { until[source] != nil }

    /// 自動恢復的時間；沒關、或關到監控結束時為 nil。
    public func endsAt(_ source: String) -> Double? {
        guard let t = until[source], t.isFinite else { return nil }
        return t
    }

    public mutating func silence(_ sources: Set<String>, for duration: SilenceDuration, at t: Double) {
        for s in sources { until[s] = duration.seconds.map { t + $0 } ?? .infinity }
    }

    public mutating func restore(_ sources: Set<String>) {
        for s in sources { until[s] = nil }
    }

    /// 清掉時間到的；有任何一個到期回 true。
    public mutating func expire(at t: Double) -> Bool {
        let before = until.count
        until = until.filter { $0.value > t }
        return until.count != before
    }

    public mutating func reset() { until = [:] }
}
