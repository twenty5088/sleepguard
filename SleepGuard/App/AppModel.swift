import Foundation
import Observation
import SleepGuardCore

/// App 的狀態中心：把裝置事件餵給 Core 的 MonitorSession，並執行它回傳的動作。
@Observable
@MainActor
final class AppModel {
    private(set) var snapshot = MonitorSnapshot()
    private(set) var now: Double = 0
    private(set) var ringStatusText = "未連線"
    private(set) var plugError: String?
    private(set) var warnings: [String] = []
    private(set) var recentWatts: [Double] = []
    var preflightItems: [PreflightItem] = []
    var showPreflight = false

    var settings: AlarmSettings {
        didSet {
            env.settingsStore.save(settings)
            session.update(settings: settings)
            env.alarm.setSounds(urgent: settings.urgentSound, warning: settings.warningSound)
        }
    }

    let env: AppEnvironment
    private var session: MonitorSession
    private var ring: RingSource?
    private var plug: PlugSource?
    private var tickTask: Task<Void, Never>?
    private var lastBatteryCheck: Double = 0
    private var lastLogSave: Double = 0

    init(env: AppEnvironment) {
        self.env = env
        var s = env.settingsStore.load()
        if env.isUITest { s.plugEnabled = true }
        settings = s
        session = MonitorSession(settings: s)
        now = env.clock.now()
        warnings = env.checks.warnings()
        env.alarm.setSounds(urgent: s.urgentSound, warning: s.warningSound)
    }

    var isMonitoring: Bool { snapshot.isMonitoring }

    /// 「開始監控」：先顯示檢查清單。
    func requestStart() {
        preflightItems = env.checks.preflight(settings: settings)
        showPreflight = true
    }

    func start() {
        guard !snapshot.isMonitoring else { return }
        showPreflight = false
        let t = env.clock.now()
        session.update(settings: settings)
        session.start(at: t, tzOffsetSeconds: TimeZone.current.secondsFromGMT())
        lastLogSave = t
        recentWatts = []
        plugError = nil
        env.keepAlive.begin()
        env.watchdog.arm()
        if settings.ringEnabled {
            let r = env.makeRing()
            r.onReading = { [weak self] reading in self?.ringReading(reading) }
            r.onConnected = { [weak self] in self?.refreshRingStatus() }
            r.onDisconnected = { [weak self] in self?.ringDisconnected() }
            ring = r
            r.start()
        }
        if settings.plugEnabled {
            // 沒設定帳密時也要餵「讀不到」，讓「插座連不上」警報照常觸發（審查 I3）。
            let p = env.makePlug(settings) ?? UnconfiguredPlug(pollSeconds: settings.plugPollSeconds)
            p.onWatts = { [weak self] w in self?.plugSample(w) }
            plug = p
            p.start()
        }
        snapshot = session.snapshot
        refreshRingStatus()
        startTicking()
        env.keepAlive.heartbeat()
    }

    func stop() {
        let t = env.clock.now()
        perform(session.stop(at: t))
        saveLog()
        ring?.stop(); ring = nil
        plug?.stop(); plug = nil
        tickTask?.cancel(); tickTask = nil
        env.watchdog.disarm()
        env.keepAlive.end()
        snapshot = session.snapshot
        ringStatusText = "未連線"
    }

    func acknowledge() {
        perform(session.acknowledgeAll(at: env.clock.now()))
        snapshot = session.snapshot
    }

    func testAlarm() {
        env.alarm.startAlarm(.urgent)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, self.snapshot.ringing.isEmpty else { return }
            self.env.alarm.stopAlarm()
        }
    }

    func previewSound(_ sound: AlarmSound) { env.alarm.preview(sound) }

    // MARK: - 事件

    private func ringReading(_ r: RingReading) {
        perform(session.ringReading(r, at: env.clock.now()))
        snapshot = session.snapshot
        refreshRingStatus()
    }

    private func ringDisconnected() {
        perform(session.ringDisconnected(at: env.clock.now()))
        snapshot = session.snapshot
        refreshRingStatus()
    }

    private func plugSample(_ w: Double?) {
        perform(session.plugSample(watts: w, at: env.clock.now()))
        snapshot = session.snapshot
        plugError = plug?.lastError
        if let w {
            recentWatts.append(w)
            if recentWatts.count > 12 { recentWatts.removeFirst(recentWatts.count - 12) }
        }
    }

    private func startTicking() {
        tickTask?.cancel()
        let interval = env.tickInterval
        tickTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                self?.tick()
            }
        }
    }

    private func tick() {
        let t = env.clock.now()
        now = t
        env.keepAlive.heartbeat()
        perform(session.tick(at: t))
        if t - lastBatteryCheck >= 60 {
            lastBatteryCheck = t
            if let b = env.checks.phoneBattery() {
                perform(session.phoneBattery(level: b.level, charging: b.charging, at: t))
            }
            warnings = env.checks.warnings()
        }
        if t - lastLogSave >= 300 {
            lastLogSave = t
            saveLog()
        }
        snapshot = session.snapshot
        refreshRingStatus()
    }

    private func perform(_ actions: [MonitorAction]) {
        for a in actions {
            switch a {
            case .startAlarmSound(let level): env.alarm.startAlarm(level)
            case .stopAlarmSound: env.alarm.stopAlarm()
            case .notify(let title, let body): env.alarm.notify(title: title, body: body)
            case .playRecoveredChime: env.alarm.chime()
            }
        }
    }

    private func refreshRingStatus() {
        guard snapshot.isMonitoring else { ringStatusText = "未連線"; return }
        if let r = snapshot.lastReading, snapshot.ringConnected,
           let at = snapshot.lastReadingAt, env.clock.now() - at < 10 {
            ringStatusText = r.isWorn ? (r.spo2Valid ? "配戴中" : "配戴中（讀值不穩）") : "未配戴"
        } else if snapshot.lastReading != nil {
            ringStatusText = "斷線，重新連線中"
        } else {
            ringStatusText = ring?.statusText ?? "未啟用"
        }
    }

    private func saveLog() {
        guard snapshot.startedAt != nil || session.log.rows.count > 0 else { return }
        env.logStore.save(session.log, endedAt: env.clock.now(), retention: settings.logRetentionNights)
    }
}

/// 插座功能開啟、但尚未設定連線時使用：定期回報「讀不到」。
@MainActor
final class UnconfiguredPlug: PlugSource {
    var onWatts: ((Double?) -> Void)?
    let lastError: String? = "尚未設定插座連線（設定 → 插座連線設定）"
    private let pollSeconds: Double
    private var task: Task<Void, Never>?

    init(pollSeconds: Double) { self.pollSeconds = max(pollSeconds, 2) }

    func start() {
        task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.onWatts?(nil)
                try? await Task.sleep(for: .seconds(self.pollSeconds))
            }
        }
    }

    func stop() { task?.cancel(); task = nil }
}
