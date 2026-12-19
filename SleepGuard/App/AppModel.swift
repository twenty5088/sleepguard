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
    /// 每台已配對的呼吸器：監控頁一台一列（只記錄的名字後面標「（只記錄）」）。
    private(set) var cpapRows: [CpapRow] = []
    /// 警報畫面要顯示的標題（所有來源正在響的，等級高的在前；呼吸器的前面加名字）。
    private(set) var ringingTitles: [String] = []
    /// 這次監控會響警報的來源，以及聲音現在開或關（監控頁「警報聲」）。
    private(set) var soundSources: [SoundSource] = []
    /// 打開「警報聲」頁（nil＝沒開）。
    var soundSheet: SoundSheetRequest?
    private var silencer = SoundSilencer()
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

    /// 變更即存；監控中改的設定下次按開始才生效。
    var settings: AlarmSettings {
        didSet { env.settingsStore.save(settings) }
    }

    let env: AppEnvironment
    /// 主監控：血氧戒指＋插座（＋手機電量）。
    private var session: MonitorSession
    private var ring: RingSource?
    private var plug: PlugSource?
    /// 每台呼吸器各自一個監控（響警報或只記錄由那台的勾選決定）。
    private var cpapRuns: [CpapRun] = []
    /// 沒監控時正在看的電腦那台（即時數據頁開著時才有）。
    private var viewerRun: CpapRun?
    /// 這次監控誰戴戒指（按開始時決定；沒開戒指＝nil）。
    private var runWearer: RingWearer?
    private let reportStore = CpapReportStore()
    /// 每台呼吸器最後一次讀到的前一晚報告（machine id → 報告）。
    private(set) var cpapReports: [String: CpapReportRecord] = CpapReportStore().load()
    /// 目前手機正在播的那一項警報（nil＝沒在響）。
    private var playing: RingingAlarm?
    private var testAlarmRaceFired = false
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
            uploadConfig = UploadConfig(enabled: true, method: .appsScript, url: "https://example.invalid/exec", key: "test-key")
        }
        // `-uploadFolderReady` / `-uploadFolderBroken`：資料夾方式、已選資料夾「紀錄」（假寫入器；Broken 一律回請重新選擇）。
        if env.isUITest, ProcessInfo.processInfo.arguments.contains("-uploadFolderReady")
            || ProcessInfo.processInfo.arguments.contains("-uploadFolderBroken") {
            uploadConfig = UploadConfig(enabled: true, method: .folder, folderName: "紀錄")
        }
        uploadStatus = env.uploadStore.status
        var s = env.settingsStore.load()
        if env.isUITest {
            s.plugEnabled = true
            // `-ringRecordOnly`：戒指只記錄、不響。
            if ProcessInfo.processInfo.arguments.contains("-ringRecordOnly") { s.ringAlarm.alarms = false }
        }
        settings = s
        session = MonitorSession(settings: s.mainSession)
        now = env.clock.now()
        warnings = env.checks.warnings()
        checkInterruptedNight()
        refreshCpapRows()
    }

    var isMonitoring: Bool { snapshot.isMonitoring }

    /// 有沒有正在響的警報（任一來源）。
    var isAlarming: Bool { !ringingTitles.isEmpty }

    /// 「開始監控」：先顯示檢查清單。
    func requestStart() {
        preflightItems = env.checks.preflight(settings: settings)
        showPreflight = true
    }

    func start() {
        guard !snapshot.isMonitoring else { return }
        showPreflight = false
        stopViewer()
        for id in Array(morningReads.keys) { finishMorningRead(id, nil) }
        let t = env.clock.now()
        let tz = TimeZone.current.secondsFromGMT()
        runMachines = env.cpapStore.machines
        let anyOn = settings.anyAlarmOn(machines: runMachines)
        session.update(settings: settings.mainSession, muted: settings.mainMuted(anyAlarmOn: anyOn))
        runWearer = settings.ringEnabled ? settings.ringWearer : nil
        session.renamed = runWearer?.ringAlarmTitles ?? [:]
        session.start(at: t, tzOffsetSeconds: tz, ringWearer: runWearer?.displayName)
        playing = nil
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
        for m in runMachines.list {
            // 電腦那台的「斷線」其實是手機連不到家裡電腦：標題照實寫。
            var ms = MonitorSession(settings: settings.cpapSession, muted: m.mutedKinds, label: m.name,
                                    renamed: m.link == .hub ? [.cpapLost: "連不到家裡電腦"] : [:])
            ms.start(at: t, tzOffsetSeconds: tz)
            let run = CpapRun(machine: m, source: env.makeCpap(m), session: ms)
            run.source.onSample = { [weak self, weak run] s in
                guard let self, let run else { return }
                let now = self.env.clock.now()
                run.history.append(s, at: now)
                self.handle(run.session.cpapSample(s, at: now))
                self.refreshCpapRows()
            }
            let machineID = m.id
            run.source.onReport = { [weak self] r in self?.saveReport(r, for: machineID) }
            cpapRuns.append(run)
            run.source.start()
        }
        snapshot = session.snapshot
        silencer.reset()
        soundSheet = nil
        refreshSoundSources()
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
        _ = session.stop(at: t)
        for r in cpapRuns { _ = r.session.stop(at: t) }
        reconcileSound()
        saveLog()
        env.activeNight.name = nil
        if uploadConfig.isReady, !nightUploadNames.isEmpty, uploadScheduler.beginOrQueue() {
            uploadNights(nightUploadNames)
        }
        ring?.stop(); ring = nil
        plug?.stop(); plug = nil
        for r in cpapRuns { r.source.stop() }
        cpapRuns = []
        tickTask?.cancel(); tickTask = nil
        env.watchdog.disarm()
        env.keepAlive.end()
        snapshot = session.snapshot
        ringStatusText = "未連線"
        silencer.reset()
        soundSheet = nil
        refreshSoundSources()
        refreshCpapRows()
    }

    // MARK: - 監控中關警報聲

    /// 關掉這些來源的警報聲（照樣記錄）；時間到自動恢復，下次開始監控也會恢復。
    func silenceSound(_ ids: Set<String>, for duration: SilenceDuration) {
        guard isMonitoring else { return }
        silencer.silence(ids, for: duration, at: env.clock.now())
        applySilence()
    }

    /// 恢復警報聲；異常還在就馬上響。
    func restoreSound(_ ids: Set<String>) {
        guard isMonitoring else { return }
        silencer.restore(ids)
        applySilence()
    }

    private func applySilence() {
        let t = env.clock.now()
        refreshSoundSources()
        var main: Set<AlarmKind> = []
        if silencer.isSilenced(SoundSource.ringID) { main.formUnion(AlarmKind.ringKinds) }
        if silencer.isSilenced(SoundSource.plugID) { main.formUnion(AlarmKind.plugKinds) }
        // 全部都關時手機電量提醒也不跳（和「全部只記錄」相同）。
        if !soundSources.isEmpty, soundSources.allSatisfy(\.silenced) { main.insert(.phoneBattery) }
        var actions = session.setSilenced(main, at: t)
        for r in cpapRuns {
            let off = silencer.isSilenced(SoundSource.cpapID(r.machine.id))
            actions += r.session.setSilenced(off ? AlarmKind.cpapKinds : [], at: t)
        }
        handle(actions)
        snapshot = session.snapshot
        refreshCpapRows()
    }

    private func refreshSoundSources() {
        var out: [SoundSource] = []
        if isMonitoring {
            func add(_ id: String, _ name: String, ringing: Bool, confirm: Bool) {
                out.append(SoundSource(id: id, name: name, silenced: silencer.isSilenced(id), until: silencer.endsAt(id),
                                       ringing: ringing, needsConfirm: confirm))
            }
            // 主監控的來源照「開始時」的設定（監控中改設定下次才生效）。
            let main = session.snapshot.ringing
            if session.settings.ringEnabled, !session.muted.contains(.spo2Crit) {
                add(SoundSource.ringID, runWearer.map { "血氧戒指（\($0.displayName)）" } ?? "血氧戒指",
                    ringing: main.contains { AlarmKind.ringKinds.contains($0) },
                    confirm: RingWearer.needsSilenceConfirm(name: runWearer?.displayName))
            }
            if session.settings.plugEnabled, !session.muted.contains(.therapyStop) {
                add(SoundSource.plugID, "呼吸器插座", ringing: main.contains { AlarmKind.plugKinds.contains($0) }, confirm: true)
            }
            for r in cpapRuns where r.machine.alarms {
                add(SoundSource.cpapID(r.machine.id), "\(r.machine.name)的呼吸器", ringing: !r.session.snapshot.ringing.isEmpty,
                    confirm: RingWearer.needsSilenceConfirm(name: r.machine.name))
            }
        }
        if out != soundSources { soundSources = out }
    }

    /// 「我知道了」：所有來源正在響的一起確認。
    func acknowledge() {
        let t = env.clock.now()
        _ = session.acknowledgeAll(at: t)
        for r in cpapRuns { _ = r.session.acknowledgeAll(at: t) }
        reconcileSound()
        snapshot = session.snapshot
    }

    func testAlarm() {
        // 已經有警報在響：不蓋掉它的聲音。
        guard playing == nil else { return }
        env.alarm.startAlarm(.urgent, sound: settings.ringAlarm.urgentSound)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self else { return }
            // 試聲音的 3 秒內有任何來源（戒指、插座、任一台呼吸器）開始響：保持那個警報的聲音，不能停。
            if let p = self.playing {
                self.env.alarm.startAlarm(p.kind.level, sound: p.sound)
            } else {
                self.env.alarm.stopAlarm()
            }
        }
    }

    func previewSound(_ sound: AlarmSound) { env.alarm.preview(sound) }

    // MARK: - 事件

    private func ringReading(_ r: RingReading) {
        handle(session.ringReading(r, at: env.clock.now()))
        snapshot = session.snapshot
        refreshRingStatus()
    }

    private func ringDisconnected() {
        handle(session.ringDisconnected(at: env.clock.now()))
        snapshot = session.snapshot
        refreshRingStatus()
    }

    private func plugSample(_ w: Double?) {
        handle(session.plugSample(watts: w, at: env.clock.now()))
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
        if silencer.expire(at: t) { applySilence() }
        handle(session.tick(at: t))
        for r in cpapRuns { handle(r.session.tick(at: t)) }
        if t - lastBatteryCheck >= 60 {
            lastBatteryCheck = t
            if let b = env.checks.phoneBattery() {
                handle(session.phoneBattery(level: b.level, charging: b.charging, at: t))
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
        refreshCpapRows()
    }

    /// 執行某個監控回傳的通知與恢復提示；聲音不照單一監控的指示，而是看全部來源後決定（reconcileSound）。
    private func handle(_ actions: [MonitorAction]) {
        for a in actions {
            switch a {
            case .startAlarmSound, .stopAlarmSound: break
            case .notify(let title, let body): env.alarm.notify(title: title, body: body)
            case .playRecoveredChime: env.alarm.chime()
            }
        }
        reconcileSound()
    }

    /// 所有來源正在響的警報（帶各自的聲音）與警報畫面上的標題。
    private func ringingAlarms() -> [(alarm: RingingAlarm, title: String)] {
        var out: [(alarm: RingingAlarm, title: String)] = []
        let main = session.snapshot
        for k in main.ringing {
            let src = AlarmKind.plugKinds.contains(k) ? settings.plugAlarm : settings.ringAlarm
            out.append((RingingAlarm(source: "", kind: k, since: main.ringingSince[k] ?? 0, sound: src.sound(for: k.level)),
                        session.displayTitle(k)))
        }
        for r in cpapRuns {
            let a = r.machine.alarm(defaults: settings)
            for k in r.session.snapshot.ringing {
                out.append((RingingAlarm(source: r.machine.name, kind: k, since: r.session.snapshot.ringingSince[k] ?? 0,
                                         sound: a.sound(for: k.level)),
                            "\(r.machine.name)：\(r.session.displayTitle(k))"))
            }
        }
        return out
    }

    /// 依全部來源決定要不要響、播誰的聲音（等級最高、同級最早響的那個）；也更新警報畫面的標題。
    private func reconcileSound() {
        let entries = ringingAlarms()
        ringingTitles = entries.sorted { ($0.alarm.kind.level, -$0.alarm.since) > ($1.alarm.kind.level, -$1.alarm.since) }
            .map { $0.title }
        refreshSoundSources()
        let pick = AlarmMixer.pick(entries.map { $0.alarm })
        // UI 測試 `-testAlarmRace`：第一個警報響起前一刻自動按一次「測試警報音」。
        if pick != nil, playing == nil, !testAlarmRaceFired, env.isUITest,
           ProcessInfo.processInfo.arguments.contains("-testAlarmRace") {
            testAlarmRaceFired = true
            testAlarm()
        }
        guard let pick else {
            if playing != nil { env.alarm.stopAlarm(); playing = nil }
            return
        }
        if playing?.sound != pick.sound || playing?.kind.level != pick.kind.level {
            env.alarm.startAlarm(pick.kind.level, sound: pick.sound)
        }
        playing = pick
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

    /// 選好 Google Drive 資料夾（檔案 App 的資料夾選擇器回來）。
    func chooseFolder(_ url: URL) {
        switch env.folderWriter.choose(url) {
        case .success(let name):
            uploadConfig.folderName = name
            setUploadStatus("已選擇資料夾：\(name)")
        case .failure(let e):
            setUploadStatus("選擇資料夾失敗：\(e.message)")
        }
    }

    /// 設定頁「寫入測試檔」：在選好的資料夾寫 sleepguard-test.csv。
    func testFolderWrite() {
        let folder = uploadConfig.folderName
        Task { @MainActor [weak self] in
            guard let self else { return }
            switch await self.env.folderWriter.writeTest() {
            case .ok: self.setUploadStatus("寫入成功：\(folder)/sleepguard-test.csv（Google Drive App 同步後電腦就看得到）")
            case .failed(let why): self.setUploadStatus("寫入失敗：\(why)")
            }
        }
    }

    /// App 開啟時補傳：最近 2 晚中，本機紀錄比上次成功上傳還新的（例如停止那一刻沒有網路）。
    func uploadPendingNights() {
        guard uploadConfig.isReady, !isMonitoring else { return }
        let all = env.logStore.listAll()
        // 電腦那台的紀錄由電腦存到 OneDrive，手機不再上傳。
        let uploadTags = Set(env.cpapStore.machines.list.filter { $0.upload && $0.link == .phone }.map(\.tag))
        let mains = all.filter { !NightFileName.isExtra($0.name) }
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
                let reply: UploadReply
                switch c.method {
                case .folder: reply = await self.env.folderWriter.write(name: name, csv: csv)
                case .appsScript: reply = await self.env.uploader.upload(url: c.trimmedURL, key: c.trimmedKey, name: name, csv: csv)
                }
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
        env.logStore.save(session.log, endedAt: now, retention: settings.logRetentionNights,
                          ringWearer: runWearer?.displayName)
        let base = LogStore.name(for: session.log.startedAt)
        // 主檔（血氧＋插座）照上傳總開關；每台呼吸器看自己的「上傳」勾選。
        var names = [base]
        // 呼吸器：有收到資料才建檔（整晚沒連上就不會多一個空白的人）。
        for r in cpapRuns where !r.session.log.rows.isEmpty {
            env.logStore.save(r.session.log, endedAt: now, retention: settings.logRetentionNights, machine: r.machine)
            // 電腦那台的紀錄由電腦存到 OneDrive，手機不再上傳（手機上仍留一份可看）。
            if r.machine.upload, r.machine.link == .phone {
                names.append(NightFileName.extra(base: base, tag: r.machine.tag))
            }
        }
        nightUploadNames = names
    }

    /// 監控頁的呼吸器列：監控中顯示各台狀態；沒監控時列出已配對的機器。
    private func saveReport(_ r: CpapReport, for id: String) {
        cpapReports[id] = CpapReportRecord(report: r, readAt: env.clock.now())
        reportStore.save(cpapReports)
        // 監控中：寫進那台的紀錄檔（手機連線那台的 AHI 只能靠紀錄檔給電腦日報）。
        cpapRuns.first { $0.machine.id == id }?.session.cpapReport(r, at: env.clock.now())
    }

    // MARK: - 早上補讀呼吸器報告（手機連線那台）

    /// 監控常在呼吸器還在送氣時就停掉，那時讀到的是前一晚的報告；
    /// 所以開 App 時（沒在監控）再連一次手機那台，確認已停止送氣才把報告補進那晚的紀錄檔並重傳。
    private final class MorningRead {
        let source: CpapSource
        let name: String
        var reader = MorningReportReader()
        init(source: CpapSource, name: String) { self.source = source; self.name = name }
    }
    private var morningReads: [String: MorningRead] = [:]
    private static let morningDoneKey = "morningReportDone"
    private static let morningTimeout: Double = 90

    func readMorningReports() {
        guard uploadConfig.isReady, !isMonitoring else { return }
        let nights = env.logStore.listAll().map { (name: $0.name, endedAt: $0.endedAt) }
        let done = Set(UserDefaults.standard.stringArray(forKey: Self.morningDoneKey) ?? [])
        let now = env.clock.now()
        for m in env.cpapStore.machines.list where m.upload && m.link == .phone && morningReads[m.id] == nil {
            guard let name = MorningReport.target(nights: nights, tag: m.tag, done: done, now: now) else { continue }
            let id = m.id
            let read = MorningRead(source: env.makeCpap(m), name: name)
            read.source.onReport = { [weak self, weak read] r in
                guard let self, let read, let d = read.reader.report(r) else { return }
                self.finishMorningRead(id, d)
            }
            read.source.onSample = { [weak self, weak read] s in
                guard let self, let read, let d = read.reader.sample(s) else { return }
                self.finishMorningRead(id, d)
            }
            morningReads[id] = read
            read.source.start()
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(Self.morningTimeout))
                self?.finishMorningRead(id, nil)
            }
        }
    }

    /// d＝nil：逾時或要開始監控，直接斷線、不記為完成（下次開 App 再試）。
    private func finishMorningRead(_ id: String, _ d: MorningReportReader.Decision?) {
        guard let read = morningReads.removeValue(forKey: id) else { return }
        read.source.onReport = nil
        read.source.onSample = nil
        read.source.stop()
        guard case .accept(let r)? = d else { return }
        env.logStore.appendLine(read.name, MorningReport.csvLine(r, at: env.clock.now(),
                                                                  tzOffsetSeconds: TimeZone.current.secondsFromGMT()))
        var done = UserDefaults.standard.stringArray(forKey: Self.morningDoneKey) ?? []
        done = Array((done + [read.name]).suffix(20))
        UserDefaults.standard.set(done, forKey: Self.morningDoneKey)
        // 拿掉「已上傳」記號，讓補傳流程把這個檔再傳一次（這次失敗，下次開 App 也會再傳）。
        var u = env.uploadStore.uploaded
        u[read.name] = nil
        env.uploadStore.uploaded = u
        uploadPendingNights()
    }

    /// 某台呼吸器的即時資料（即時數據頁用）：監控中的那台，或沒監控時正在看的電腦那台；都沒有回 nil。
    func cpapRun(id: String) -> CpapRun? {
        cpapRuns.first { $0.machine.id == id } ?? (viewerRun?.machine.id == id ? viewerRun : nil)
    }

    // MARK: - 沒監控時看電腦那台（例如上班時）

    /// 即時數據頁打開時呼叫：只對「家裡電腦」那台、而且沒在監控時才連。只收數值與報告，不響警報、不存檔。
    func startViewer(id: String) {
        guard !isMonitoring, viewerRun?.machine.id != id,
              let m = env.cpapStore.machines.machine(id), m.link == .hub else { return }
        stopViewer()
        let t = env.clock.now()
        var ms = MonitorSession(settings: settings.cpapSession, muted: Set(AlarmKind.allCases), label: m.name)
        ms.start(at: t, tzOffsetSeconds: TimeZone.current.secondsFromGMT())
        let run = CpapRun(machine: m, source: env.makeCpap(m), session: ms)
        run.source.onSample = { [weak self, weak run] s in
            guard let self, let run else { return }
            let now = self.env.clock.now()
            self.now = now
            run.history.append(s, at: now)
            _ = run.session.cpapSample(s, at: now)
            self.refreshCpapRows()
        }
        run.source.onReport = { [weak self] r in self?.saveReport(r, for: id) }
        viewerRun = run
        now = t
        run.source.start()
        refreshCpapRows()
    }

    /// 即時數據頁關掉時呼叫（id＝nil：不管哪台都停）。
    func stopViewer(id: String? = nil) {
        guard let v = viewerRun, id == nil || v.machine.id == id else { return }
        v.source.stop()
        viewerRun = nil
        refreshCpapRows()
    }

    func refreshCpapRows() {
        let t = env.clock.now()
        guard isMonitoring else {
            cpapRows = env.cpapStore.machines.list.map { m in
                if let v = viewerRun, v.machine.id == m.id { return row(for: v, at: t) }
                return CpapRow(id: m.id, name: m.name, recordOnly: !m.alarms, status: "未監控", value: nil)
            }
            return
        }
        cpapRows = cpapRuns.map { row(for: $0, at: t) }
    }

    private func row(for r: CpapRun, at t: Double) -> CpapRow {
        let snap = r.session.snapshot
        let fresh = snap.lastCpapAt.map { t - $0 < 10 } ?? false
        let status = fresh && snap.cpap != .unknown ? snap.cpap.title : r.source.statusText
        return CpapRow(id: r.machine.id, name: r.machine.name, recordOnly: !r.machine.alarms, status: status,
                       value: fresh ? snap.lastCpap?.displayText : nil)
    }
}

/// 一個會響警報的來源，以及它的聲音現在開或關。
struct SoundSource: Identifiable, Equatable {
    static let ringID = "ring"
    static let plugID = "plug"
    static func cpapID(_ machine: String) -> String { "cpap:" + machine }

    let id: String
    let name: String
    let silenced: Bool
    /// 自動恢復的時間；nil＝沒關，或關到監控結束。
    let until: Double?
    let ringing: Bool
    /// 關掉前要多確認一次（不是明確的大人，就當作兒子）。
    let needsConfirm: Bool

    var stateText: String {
        guard silenced else { return "開啟" }
        guard let until else { return "關到監控結束" }
        return "關到 " + Date(timeIntervalSince1970: until).formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(Locale(identifier: "en_GB")))
    }
}

/// 打開「警報聲」頁的要求；`sources` 不是空的＝直接選要關多久（警報畫面按下去時）。
struct SoundSheetRequest: Identifiable {
    let id = UUID()
    var sources: [String] = []
}

/// 監控頁上一台呼吸器。
struct CpapRow: Identifiable, Equatable {
    let id: String
    let name: String
    let recordOnly: Bool
    let status: String
    let value: String?

    var title: String { recordOnly ? "\(name)（只記錄）" : name }
}

/// 一台呼吸器的監控：連線來源＋自己的 MonitorSession（判斷與當晚紀錄）。
@MainActor
final class CpapRun {
    let machine: CpapMachine
    let source: CpapSource
    var session: MonitorSession
    /// 最近 10 分鐘的數值（即時數據頁的折線，只在記憶體）。
    var history = CpapHistory()

    init(machine: CpapMachine, source: CpapSource, session: MonitorSession) {
        self.machine = machine
        self.source = source
        self.session = session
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
