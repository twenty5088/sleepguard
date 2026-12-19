public struct MonitorSnapshot: Equatable, Sendable {
    public var isMonitoring = false
    public var startedAt: Double?
    public var lastReading: RingReading?
    public var lastReadingAt: Double?
    public var ringConnected = false
    public var therapy: TherapyState = .unknown
    public var watts: Double?
    public var wattsAt: Double?
    public var cpap: CpapState = .unknown
    public var lastCpap: CpapSample?
    public var lastCpapAt: Double?
    /// 依 AlarmKind.allCases 順序（越前面越嚴重）。
    public var ringing: [AlarmKind] = []
    public var active: [AlarmKind] = []
    /// 正在響的警報從何時開始響（這一輪；確認後重響會更新）。只記錄的來源不會出現。
    public var ringingSince: [AlarmKind: Double] = [:]

    public init() {}
}

public enum MonitorAction: Equatable, Sendable {
    case startAlarmSound(AlarmLevel)
    case stopAlarmSound
    case notify(title: String, body: String)
    case playRecoveredChime
}

/// 整晚監控的大腦：App 把戒指、插座、手機電量與每秒 tick 餵進來，拿回畫面狀態與要執行的動作。
/// 每個來源可以各開一個（主監控＝戒指＋插座；每台呼吸器一個）。
public struct MonitorSession: Sendable {
    public private(set) var settings: AlarmSettings
    /// 只記錄、不響的警報種類：照常判斷與寫紀錄，不通知、不出聲、不進 `snapshot.ringing`。
    public private(set) var muted: Set<AlarmKind>
    /// 監控中暫時關掉聲音的警報種類：效果同 `muted`，但隨時可改；每次開始監控都清空。
    public private(set) var silenced: Set<AlarmKind> = []
    /// 通知標題前綴（例如「Kevin」→「Kevin：面罩大量漏氣」）；nil＝不加。
    public let label: String?
    private var engine: AlarmEngine
    private var detector: TherapyDetector
    private var cpapDetector: CpapDetector
    public private(set) var snapshot = MonitorSnapshot()
    public private(set) var log = NightLog(startedAt: 0)

    /// 換掉某些警報的標題（例如電腦那台的「斷線」改寫「連不到家裡電腦」）。
    public var renamed: [AlarmKind: String]

    public init(settings: AlarmSettings, muted: Set<AlarmKind> = [], label: String? = nil,
                renamed: [AlarmKind: String] = [:]) {
        self.settings = settings
        self.muted = muted
        self.label = label
        self.renamed = renamed
        engine = AlarmEngine(settings: settings, startedAt: 0)
        detector = TherapyDetector(settings: settings)
        cpapDetector = CpapDetector(settings: settings, startedAt: 0)
    }

    /// 只能在沒監控時換設定；下次 start 生效。
    public mutating func update(settings: AlarmSettings) {
        self.settings = settings
    }

    public mutating func update(settings: AlarmSettings, muted: Set<AlarmKind>) {
        self.settings = settings
        self.muted = muted
    }

    public mutating func start(at t: Double, tzOffsetSeconds: Int = 28800, ringWearer: String? = nil) {
        engine = AlarmEngine(settings: settings, startedAt: t)
        detector = TherapyDetector(settings: settings)
        cpapDetector = CpapDetector(settings: settings, startedAt: t)
        log = NightLog(startedAt: t, tzOffsetSeconds: tzOffsetSeconds)
        log.ringWearer = ringWearer
        silenced = []
        snapshot = MonitorSnapshot()
        snapshot.isMonitoring = true
        snapshot.startedAt = t
    }

    public mutating func stop(at t: Double) -> [MonitorAction] {
        guard snapshot.isMonitoring else { return [] }
        snapshot.isMonitoring = false
        snapshot.ringing = []
        snapshot.active = []
        snapshot.ringingSince = [:]
        return [.stopAlarmSound]
    }

    public mutating func ringReading(_ r: RingReading, at t: Double) -> [MonitorAction] {
        guard snapshot.isMonitoring else { return [] }
        snapshot.lastReading = r
        snapshot.lastReadingAt = t
        snapshot.ringConnected = true
        log.append(reading: r, at: t)
        return apply(engine.handle(.ring(r), at: t), at: t)
    }

    public mutating func ringDisconnected(at t: Double) -> [MonitorAction] {
        guard snapshot.isMonitoring else { return [] }
        snapshot.ringConnected = false
        return apply(engine.handle(.ringDisconnected, at: t), at: t)
    }

    public mutating func plugSample(watts: Double?, at t: Double) -> [MonitorAction] {
        guard snapshot.isMonitoring else { return [] }
        let state = detector.feed(watts: watts, at: t)
        snapshot.therapy = state
        if let watts {
            snapshot.watts = watts
            snapshot.wattsAt = t
            log.append(watts: watts, at: t)
        } else if state == .unreachable {
            snapshot.watts = nil
        }
        return apply(engine.handle(.therapy(state, watts: watts), at: t), at: t)
    }

    /// 呼吸器藍牙送來一筆數值（每 2 秒）。
    public mutating func cpapSample(_ s: CpapSample, at t: Double) -> [MonitorAction] {
        guard snapshot.isMonitoring, settings.cpapEnabled else { return [] }
        let state = cpapDetector.feed(s, at: t)
        snapshot.cpap = state
        snapshot.lastCpap = s
        snapshot.lastCpapAt = t
        log.append(cpap: s, at: t)
        return apply(engine.handle(.cpap(state, detail: cpapDetail(state, at: t), noBreath: cpapDetector.noBreath), at: t), at: t)
    }

    /// 呼吸器報告寫進紀錄檔（手機連線那台的 AHI 要靠它給電腦日報）。
    public mutating func cpapReport(_ r: CpapReport, at t: Double) {
        log.append(report: r, at: t)
    }

    public mutating func phoneBattery(level: Double, charging: Bool, at t: Double) -> [MonitorAction] {
        guard snapshot.isMonitoring else { return [] }
        return apply(engine.handle(.phoneBattery(level: level, charging: charging), at: t), at: t)
    }

    public mutating func tick(at t: Double) -> [MonitorAction] {
        guard snapshot.isMonitoring else { return [] }
        var events: [AlarmEvent] = []
        if settings.cpapEnabled {
            let state = cpapDetector.check(at: t)
            snapshot.cpap = state
            events += engine.handle(.cpap(state, detail: cpapDetail(state, at: t), noBreath: cpapDetector.noBreath), at: t)
        }
        events += engine.tick(at: t)
        return apply(events, at: t)
    }

    private func cpapDetail(_ state: CpapState, at t: Double) -> String {
        if state == .unreachable {
            let since = snapshot.lastCpapAt ?? snapshot.startedAt ?? t
            return "已 \(Int(t - since)) 秒沒有收到呼吸器資料"
        }
        return snapshot.lastCpap?.displayText ?? ""
    }

    public mutating func acknowledgeAll(at t: Double) -> [MonitorAction] {
        guard snapshot.isMonitoring, !snapshot.ringing.isEmpty else { return [] }
        // 只確認真的有響的：被關掉聲音的不能一起確認掉，否則恢復聲音時不會響。
        for k in snapshot.ringing { engine.acknowledge(k, at: t) }
        refresh()
        log.append(note: "acknowledged", at: t)
        return [.stopAlarmSound]
    }

    /// 監控中換掉「暫時關聲音」的種類。恢復聲音時異常還在，就當成剛發生一樣馬上通知並響。
    public mutating func setSilenced(_ kinds: Set<AlarmKind>, at t: Double) -> [MonitorAction] {
        guard snapshot.isMonitoring, kinds != silenced else { return [] }
        let off = kinds.subtracting(silenced), on = silenced.subtracting(kinds)
        let wasRinging = !snapshot.ringing.isEmpty
        silenced = kinds
        if !off.isEmpty { log.append(note: "sound-off:" + Self.sourceNames(off), at: t) }
        if !on.isEmpty { log.append(note: "sound-on:" + Self.sourceNames(on), at: t) }
        refresh()
        var out: [MonitorAction] = []
        var newRing = false
        for k in AlarmKind.allCases where on.contains(k) && !muted.contains(k) && engine.active.contains(k) {
            guard k.level == .reminder || engine.ringing.contains(k) else { continue }
            log.append(event: .raised(k, detail: ""), at: t)
            out.append(.notify(title: title(k), body: "警報聲已恢復，狀況仍在，請確認"))
            if k.level != .reminder { newRing = true; snapshot.ringingSince[k] = t }
        }
        if newRing, let top = snapshot.ringing.map(\.level).max() {
            out.append(.startAlarmSound(top))
        } else if wasRinging, snapshot.ringing.isEmpty {
            out.append(.stopAlarmSound)
        }
        return out
    }

    /// 紀錄檔裡寫的來源名稱。
    private static func sourceNames(_ kinds: Set<AlarmKind>) -> String {
        var names: [String] = []
        if kinds.contains(.spo2Crit) { names.append("ring") }
        if kinds.contains(.plugLost) { names.append("plug") }
        if kinds.contains(.cpapLost) { names.append("cpap") }
        if kinds.contains(.phoneBattery) { names.append("phone") }
        return names.joined(separator: "+")
    }

    // MARK: -

    private func isQuiet(_ k: AlarmKind) -> Bool { muted.contains(k) || silenced.contains(k) }

    private mutating func apply(_ events: [AlarmEvent], at t: Double) -> [MonitorAction] {
        let wasRinging = !snapshot.ringing.isEmpty
        var out: [MonitorAction] = []
        var newRing = false
        for e in events {
            let kind: AlarmKind
            switch e {
            case .raised(let k, _), .repeated(let k), .recovered(let k): kind = k
            }
            log.append(event: e, at: t, muted: isQuiet(kind))
            if isQuiet(kind) { continue }
            switch e {
            case .raised(let k, let detail):
                out.append(.notify(title: title(k), body: detail))
                if k.level != .reminder { newRing = true; snapshot.ringingSince[k] = t }
            case .repeated(let k):
                out.append(.notify(title: title(k), body: "仍未恢復，請確認"))
                newRing = true
                snapshot.ringingSince[k] = t
            case .recovered(let k):
                out.append(.notify(title: "已恢復：\(title(k))", body: ""))
                if k.level != .reminder { out.append(.playRecoveredChime) }
            }
        }
        refresh()
        if newRing, let top = snapshot.ringing.map(\.level).max() {
            out.append(.startAlarmSound(top))
        } else if wasRinging, snapshot.ringing.isEmpty {
            out.append(.stopAlarmSound)
        }
        return out
    }

    private mutating func refresh() {
        let ringing = engine.ringing
        let active = engine.active
        snapshot.ringing = AlarmKind.allCases.filter { ringing.contains($0) && !isQuiet($0) }
        snapshot.active = AlarmKind.allCases.filter { active.contains($0) }
        snapshot.ringingSince = snapshot.ringingSince.filter { snapshot.ringing.contains($0.key) }
    }

    /// 警報標題（不含名字前綴）。
    public func displayTitle(_ k: AlarmKind) -> String { renamed[k] ?? k.title }

    private func title(_ k: AlarmKind) -> String {
        label.map { "\($0)：\(displayTitle(k))" } ?? displayTitle(k)
    }
}
