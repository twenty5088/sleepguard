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
    private(set) var cpapStatusText = "未啟用"
    /// 只記錄的呼吸器（Kevin、太太）：監控頁每台一列，只顯示、不警報。
    private(set) var cpapRows: [CpapRow] = []
    private(set) var warnings: [String] = []
    private(set) var recentWatts: [Double] = []
    var preflightItems: [PreflightItem] = []
    /// 上傳到 Google Drive 的設定（設定頁直接綁定，變更即存）。
    var uploadConfig: UploadConfig {
        didSet { env.uploadStore.save(uploadConfig) }
    }
    private(set) var uploadStatus: String
    /// 上次監控被意外中斷（App 被 iOS 關掉或當掉）時，開啟 App 顯示的提示。
    private(set) var interruptedNotice: String?
    var showPreflight = false

    var settings: AlarmSettings {
        didSet {
            env.settingsStore.save(settings)
            session.update(settings: effectiveSettings)
            env.alarm.setSounds(urgent: settings.urgentSound, warning: settings.warningSound)
        }
    }

    let env: AppEnvironment
    private var session: MonitorSession
    private var ring: RingSource?
    private var plug: PlugSource?
    /// 負責警報的那台（數值進 MonitorSession）。
    private var cpap: CpapSource?
    /// 只記錄的呼吸器：各自一份夜間紀錄，不進 MonitorSession。
    private var extraCpaps: [ExtraCpap] = []
    /// 按開始時的呼吸器清單（監控中改清單，下次開始才生效）。
    private var runMachines = CpapMachines()
    /// 當晚要上傳的檔名（主檔＋勾選上傳的附檔）；停止後補傳也用這份。
    private var nightUploadNames: [String] = []
    private var tickTask: Task<Void, Never>?
    private var lastBatteryCheck: Double = 0
    private var lastLogSave: Double = 0
    private var uploadScheduler = UploadScheduler()

    init(env: AppEnvironment) {
        self.env = env
        uploadConfig = env.uploadStore.load()
        // `-uploadReady`：UI 測試直接填好上傳設定（假上傳器，金鑰 test-key 會成功）。
        if env.isUITest, ProcessInfo.processInfo.arguments.contains("-uploadReady") {
            uploadConfig = UploadConfig(enabled: true, url: "https://example.invalid/exec", key: "test-key")
        }
        uploadStatus = env.uploadStore.status
        var s = env.settingsStore.load()
        if env.isUITest {
            s.plugEnabled = true
            // `-cpap`：UI 測試開啟呼吸器藍牙（假呼吸器照情境腳本送數值）。
            s.cpapEnabled = ProcessInfo.processInfo.arguments.contains("-cpap")
        }
        settings = s
        session = MonitorSession(settings: env.cpapStore.machines.effective(s))
        now = env.clock.now()
        warnings = env.checks.warnings()
        env.alarm.setSounds(urgent: s.urgentSound, warning: s.warningSound)
        checkInterruptedNight()
    }

    var isMonitoring: Bool { snapshot.isMonitoring }

    /// 實際用來判斷警報的設定：沒有勾選「警報」的呼吸器時，呼吸器藍牙警報一律關閉。
    private var effectiveSettings: AlarmSettings {
        (isMonitoring ? runMachines : env.cpapStore.machines).effective(settings)
    }

    /// 「開始監控」：先顯示檢查清單。
    func requestStart() {
        preflightItems = env.checks.preflight(settings: settings)
        showPreflight = true
    }

    func start() {
        guard !snapshot.isMonitoring else { return }
        showPreflight = false
        let t = env.clock.now()
        let tz = TimeZone.current.secondsFromGMT()
        runMachines = env.cpapStore.machines
        session.update(settings: runMachines.effective(settings))
        session.start(at: t, tzOffsetSeconds: tz)
        lastLogSave = t
        uploadScheduler.reset(at: t)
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
        if settings.cpapEnabled {
            if let m = runMachines.alarmMachine {
                let c = env.makeCpap(m)
                c.onSample = { [weak self] s in self?.cpapSample(s) }
                cpap = c
                c.start()
            }
            for m in runMachines.recordOnly {
                let e = ExtraCpap(machine: m, source: env.makeCpap(m),
                                  log: NightLog(startedAt: session.log.startedAt, tzOffsetSeconds: tz))
                e.source.onSample = { [weak self, weak e] s in
                    guard let self, let e else { return }
                    e.log.append(cpap: s, at: self.env.clock.now())
                    e.last = s
                    e.lastAt = self.env.clock.now()
                }
                extraCpaps.append(e)
                e.source.start()
            }
        }
        snapshot = session.snapshot
        interruptedNotice = nil
        // 一按開始就建檔並記下「監控中」，不必等第一個 5 分鐘：之後 App 被關掉也有紀錄、重開會提示。
        env.activeNight.name = LogStore.name(for: session.log.startedAt)
        saveLog()
        refreshRingStatus()
        refreshCpapRows()
        startTicking()
        env.keepAlive.heartbeat()
    }

    func stop() {
        let t = env.clock.now()
        perform(session.stop(at: t))
        saveLog()
        env.activeNight.name = nil
        if uploadConfig.isReady, session.log.rows.count > 0, !nightUploadNames.isEmpty, uploadScheduler.beginOrQueue() {
            uploadNights(nightUploadNames)
        }
        ring?.stop(); ring = nil
        plug?.stop(); plug = nil
        cpap?.stop(); cpap = nil
        for e in extraCpaps { e.source.stop() }
        extraCpaps = []
        tickTask?.cancel(); tickTask = nil
        env.watchdog.disarm()
        env.keepAlive.end()
        snapshot = session.snapshot
        ringStatusText = "未連線"
        refreshCpapStatus()
        refreshCpapRows()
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

    private func cpapSample(_ s: CpapSample) {
        perform(session.cpapSample(s, at: env.clock.now()))
        snapshot = session.snapshot
        refreshCpapStatus()
    }

    private func refreshCpapStatus() {
        guard snapshot.isMonitoring, settings.cpapEnabled else {
            cpapStatusText = settings.cpapEnabled ? "未連線" : "未啟用"
            return
        }
        guard runMachines.alarmMachine != nil else {
            cpapStatusText = "沒有負責警報的呼吸器（只記錄）"
            return
        }
        if let at = snapshot.lastCpapAt, env.clock.now() - at < 10, snapshot.cpap != .unknown {
            cpapStatusText = snapshot.cpap.title
        } else {
            cpapStatusText = cpap?.statusText ?? "未連線"
        }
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
        if t - lastLogSave >= NightLog.saveIntervalSeconds {
            lastLogSave = t
            saveLog()
            if uploadConfig.isReady, !nightUploadNames.isEmpty, uploadScheduler.begin(at: t) {
                uploadNights(nightUploadNames)
            }
        }
        snapshot = session.snapshot
        refreshRingStatus()
        refreshCpapStatus()
        refreshCpapRows()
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

    func dismissInterruptedNotice() { interruptedNotice = nil }

    /// 開 App 時發現上次的「監控中」標記還在：在那晚紀錄尾端標記中斷點、清掉已上傳記號讓它補傳，並顯示提示。
    private func checkInterruptedNight() {
        guard let name = env.activeNight.name else { return }
        env.activeNight.name = nil
        let tz = TimeZone.current.secondsFromGMT()
        let night = env.logStore.list().first { $0.name == name }
        if let night {
            var u = env.uploadStore.uploaded
            for n in [name] + env.logStore.extras(of: name).map(\.name) {
                env.logStore.appendLine(n, MonitorInterruption.csvLine(at: night.endedAt, tzOffsetSeconds: tz))
                u[n] = nil
            }
            env.uploadStore.uploaded = u
        }
        interruptedNotice = MonitorInterruption.notice(startedAt: night?.startedAt, lastSavedAt: night?.endedAt,
                                                       tzOffsetSeconds: tz)
    }

    // MARK: - 上傳到 Google Drive

    /// 設定頁「測試連線」：只檢查網址與金鑰，不看開關。
    func testUploadConnection() {
        let c = uploadConfig
        guard c.trimmedURL.hasPrefix("https://") else {
            setUploadStatus(DriveUpload.statusText(.failed("網址必須是 https:// 開頭"), at: env.clock.now(),
                                                   tzOffsetSeconds: TimeZone.current.secondsFromGMT(), isPing: true))
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let reply = await self.env.uploader.ping(url: c.trimmedURL, key: c.trimmedKey)
            self.setUploadStatus(DriveUpload.statusText(reply, at: self.env.clock.now(),
                                                        tzOffsetSeconds: TimeZone.current.secondsFromGMT(), isPing: true))
        }
    }

    /// App 開啟時補傳：最近 2 晚中，本機紀錄比上次成功上傳還新的（例如停止那一刻沒有網路）。
    func uploadPendingNights() {
        guard uploadConfig.isReady, !isMonitoring else { return }
        let all = env.logStore.listAll()
        let uploadTags = Set(env.cpapStore.machines.list.filter(\.upload).map(\.tag))
        let mains = all.filter { !NightFileName.isExtra($0.name) && Self.uploadsMain(settings, env.cpapStore.machines) }
            .map { (name: $0.name, endedAt: $0.endedAt) }
        let extras = all.filter { s in
            NightFileName.isExtra(s.name) && uploadTags.contains(String(s.name.dropFirst(NightFileName.base(of: s.name).count + 1)))
        }.map { (name: $0.name, endedAt: $0.endedAt) }
        let uploaded = env.uploadStore.uploaded
        let names = DriveUpload.pending(nights: mains, uploaded: uploaded)
            + DriveUpload.pending(nights: extras, uploaded: uploaded, limit: 2 * uploadTags.count)
        guard !names.isEmpty, uploadScheduler.beginNow() else { return }
        uploadNights(names)
    }

    /// 逐一上傳本機已存好的紀錄檔（呼叫前已由 scheduler 標記進行中）。失敗只更新狀態文字，不發警報。
    private func uploadNights(_ names: [String]) {
        let c = uploadConfig
        Task { @MainActor [weak self] in
            guard let self else { return }
            for name in names {
                // 記「讀檔當下」而非「傳完」的時間：傳的途中又存了新內容（endedAt 較晚），下次開 App 仍會補傳。
                let readAt = self.env.clock.now()
                guard let csv = try? String(contentsOf: self.env.logStore.csvURL(name), encoding: .utf8) else { continue }
                let reply = await self.env.uploader.upload(url: c.trimmedURL, key: c.trimmedKey, name: name, csv: csv)
                if reply == .ok {
                    var u = self.env.uploadStore.uploaded
                    u[name] = readAt
                    self.env.uploadStore.uploaded = u
                }
                self.setUploadStatus(DriveUpload.statusText(reply, at: self.env.clock.now(),
                                                            tzOffsetSeconds: TimeZone.current.secondsFromGMT(), isPing: false))
            }
            // 傳的途中按了停止：馬上再傳一次當晚最新的紀錄。
            if self.uploadScheduler.finish() {
                self.uploadNights(self.nightUploadNames)
            }
        }
    }

    private func setUploadStatus(_ text: String) {
        uploadStatus = text
        env.uploadStore.status = text
    }

    private func saveLog() {
        guard snapshot.startedAt != nil || session.log.rows.count > 0 else { return }
        let now = env.clock.now()
        env.logStore.save(session.log, endedAt: now, retention: settings.logRetentionNights)
        let base = LogStore.name(for: session.log.startedAt)
        // 主檔含負責警報那台的呼吸器數值：那台關掉上傳時，主檔也留在手機（審查 I1）。
        var names = Self.uploadsMain(settings, runMachines) ? [base] : []
        // 只記錄的呼吸器：有收到資料才建檔（整晚沒連上就不會多一個空白的人）。
        for e in extraCpaps where !e.log.rows.isEmpty {
            env.logStore.save(e.log, endedAt: now, retention: settings.logRetentionNights, machine: e.machine)
            if e.machine.upload { names.append(NightFileName.extra(base: base, tag: e.machine.tag)) }
        }
        nightUploadNames = names
    }

    /// 主檔要不要上傳：沒開呼吸器藍牙或沒有負責警報的那台＝照上傳總開關；有的話看那台的「上傳」勾選。
    private static func uploadsMain(_ settings: AlarmSettings, _ machines: CpapMachines) -> Bool {
        guard settings.cpapEnabled, let m = machines.alarmMachine else { return true }
        return m.upload
    }

    private func refreshCpapRows() {
        guard isMonitoring else { cpapRows = []; return }
        let t = env.clock.now()
        cpapRows = extraCpaps.map { e in
            let fresh = e.lastAt.map { t - $0 < 10 } ?? false
            let status: String
            if fresh, let s = e.last {
                status = (s.maskPressure ?? 0) >= settings.cpapRunPressure ? "送氣中" : "待機"
            } else {
                status = e.source.statusText
            }
            return CpapRow(id: e.machine.id, name: e.machine.name, status: status,
                           value: fresh ? e.last?.displayText : nil)
        }
    }
}

/// 監控頁上一台只記錄的呼吸器。
struct CpapRow: Identifiable, Equatable {
    let id: String
    let name: String
    let status: String
    let value: String?
}

/// 只記錄的呼吸器：連線來源＋當晚紀錄。
@MainActor
final class ExtraCpap {
    let machine: CpapMachine
    let source: CpapSource
    var log: NightLog
    var last: CpapSample?
    var lastAt: Double?

    init(machine: CpapMachine, source: CpapSource, log: NightLog) {
        self.machine = machine
        self.source = source
        self.log = log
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
