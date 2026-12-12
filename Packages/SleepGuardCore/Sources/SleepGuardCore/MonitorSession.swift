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

    public init() {}
}

public enum MonitorAction: Equatable, Sendable {
    case startAlarmSound(AlarmLevel)
    case stopAlarmSound
    case notify(title: String, body: String)
    case playRecoveredChime
}

/// 整晚監控的大腦：App 把戒指、插座、手機電量與每秒 tick 餵進來，拿回畫面狀態與要執行的動作。
public struct MonitorSession: Sendable {
    public private(set) var settings: AlarmSettings
    private var engine: AlarmEngine
    private var detector: TherapyDetector
    private var cpapDetector: CpapDetector
    public private(set) var snapshot = MonitorSnapshot()
    public private(set) var log = NightLog(startedAt: 0)

    public init(settings: AlarmSettings) {
        self.settings = settings
        engine = AlarmEngine(settings: settings, startedAt: 0)
        detector = TherapyDetector(settings: settings)
        cpapDetector = CpapDetector(settings: settings, startedAt: 0)
    }

    /// 只能在沒監控時換設定；下次 start 生效。
    public mutating func update(settings: AlarmSettings) {
        self.settings = settings
    }

    public mutating func start(at t: Double, tzOffsetSeconds: Int = 28800) {
        engine = AlarmEngine(settings: settings, startedAt: t)
        detector = TherapyDetector(settings: settings)
        cpapDetector = CpapDetector(settings: settings, startedAt: t)
        log = NightLog(startedAt: t, tzOffsetSeconds: tzOffsetSeconds)
        snapshot = MonitorSnapshot()
        snapshot.isMonitoring = true
        snapshot.startedAt = t
    }

    public mutating func stop(at t: Double) -> [MonitorAction] {
        guard snapshot.isMonitoring else { return [] }
        snapshot.isMonitoring = false
        snapshot.ringing = []
        snapshot.active = []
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
        return apply(engine.handle(.cpap(state, detail: cpapDetail(state, at: t)), at: t), at: t)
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
            events += engine.handle(.cpap(state, detail: cpapDetail(state, at: t)), at: t)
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
        guard snapshot.isMonitoring, !engine.ringing.isEmpty else { return [] }
        for k in engine.ringing { engine.acknowledge(k, at: t) }
        refresh()
        log.append(note: "acknowledged", at: t)
        return [.stopAlarmSound]
    }

    // MARK: -

    private mutating func apply(_ events: [AlarmEvent], at t: Double) -> [MonitorAction] {
        let wasRinging = !snapshot.ringing.isEmpty
        var out: [MonitorAction] = []
        var newRing = false
        for e in events {
            log.append(event: e, at: t)
            switch e {
            case .raised(let k, let detail):
                out.append(.notify(title: k.title, body: detail))
                if k.level != .reminder { newRing = true }
            case .repeated(let k):
                out.append(.notify(title: k.title, body: "仍未恢復，請確認"))
                newRing = true
            case .recovered(let k):
                out.append(.notify(title: "已恢復：\(k.title)", body: ""))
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
        snapshot.ringing = AlarmKind.allCases.filter { ringing.contains($0) }
        snapshot.active = AlarmKind.allCases.filter { active.contains($0) }
    }
}
