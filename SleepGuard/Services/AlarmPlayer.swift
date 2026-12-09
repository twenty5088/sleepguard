import AVFoundation
import SleepGuardCore
import UserNotifications

/// 警報聲、恢復提示音、本機通知，以及讓 App 整晚在背景執行的無聲音訊。
///
/// - 音訊類別用 `.playback`：靜音開關打開時也會出聲。加 `.mixWithOthers`，不會中斷其他 App 的聲音（例如白噪音）。
/// - 來電、Siri 等中斷結束後，重新啟動無聲音訊與警報；否則 iOS 會把 App 暫停。
@MainActor
final class AlarmPlayer: NSObject, AlarmOutput, KeepAliveControl {
    private var silence: AVAudioPlayer?
    private var alarm: AVAudioPlayer?
    private var chimePlayer: AVAudioPlayer?
    private var previewPlayer: AVAudioPlayer?
    private var urgentSound = AlarmSound.fallback
    private var warningSound = AlarmSound.fallback
    /// 目前警報播的是哪個等級、哪個音檔（等級升高或換聲音時要換播放器）。
    private var alarmLevel: AlarmLevel?
    private var alarmFile: String?
    private var keepingAlive = false
    private var alarming = false
    private let notifications = NotificationPresenter()

    override init() {
        super.init()
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(interrupted(_:)), name: AVAudioSession.interruptionNotification, object: nil)
        nc.addObserver(self, selector: #selector(mediaReset), name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
        nc.addObserver(self, selector: #selector(routeChanged), name: AVAudioSession.routeChangeNotification, object: nil)
        notifications.install()
        notifications.refresh()
    }

    var notificationsAllowed: Bool? { notifications.allowed }

    // MARK: KeepAliveControl

    func begin() {
        keepingAlive = true
        notifications.requestAuthorization()
        activate()
        if silence == nil { silence = Self.player("silence", loops: true, volume: 1) }
        silence?.play()
    }

    func heartbeat() {
        if keepingAlive, let s = silence, !s.isPlaying { activate(); s.play() }
        if alarming, let a = alarm, !a.isPlaying { activate(); a.play() }
    }

    func end() {
        keepingAlive = false
        silence?.stop()
        if !alarming { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }

    // MARK: AlarmOutput

    func setSounds(urgent: AlarmSound, warning: AlarmSound) {
        urgentSound = urgent
        warningSound = warning
    }

    func startAlarm(_ level: AlarmLevel) {
        alarming = true
        activate()
        previewPlayer?.stop()
        // 已在響較高等級時不降級；等級升高（例如注意 → 緊急）就換成緊急的聲音。
        let effective = max(level, alarmLevel ?? level)
        alarmLevel = effective
        let file = (effective == .urgent ? urgentSound : warningSound).fileName
        if alarm == nil || alarmFile != file {
            alarm?.stop()
            // 選定的音檔讀不到時，改用原本的嗶聲，確保一定會響。
            if let p = Self.player(file, loops: true, volume: 1) {
                alarm = p; alarmFile = file
            } else {
                alarm = Self.player(AlarmSound.fallback.fileName, loops: true, volume: 1)
                alarmFile = AlarmSound.fallback.fileName
            }
        }
        alarm?.volume = 1
        if alarm?.isPlaying != true { alarm?.currentTime = 0; alarm?.play() }
    }

    func stopAlarm() {
        alarming = false
        alarmLevel = nil
        alarm?.stop()
    }

    func preview(_ sound: AlarmSound) {
        guard !alarming else { return }
        activate()
        previewPlayer?.stop()
        previewPlayer = Self.player(sound.fileName, loops: false, volume: 1)
            ?? Self.player(AlarmSound.fallback.fileName, loops: false, volume: 1)
        previewPlayer?.play()
    }

    func chime() {
        activate()
        if chimePlayer == nil { chimePlayer = Self.player("chime", loops: false, volume: 1) }
        chimePlayer?.currentTime = 0
        chimePlayer?.play()
    }

    func notify(title: String, body: String) {
        notifications.post(title: title, body: body)
    }

    // MARK: 音訊狀態（給檢查清單）

    var outputIsBuiltInSpeaker: Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .builtInSpeaker }
    }

    var outputVolume: Float { AVAudioSession.sharedInstance().outputVolume }

    // MARK: -

    private func activate() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? s.setActive(true)
    }

    private static func player(_ name: String, loops: Bool, volume: Float) -> AVAudioPlayer? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "wav"),
              let p = try? AVAudioPlayer(contentsOf: url) else { return nil }
        p.numberOfLoops = loops ? -1 : 0
        p.volume = volume
        p.prepareToPlay()
        return p
    }

    @objc private nonisolated func interrupted(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
        Task { @MainActor [weak self] in self?.resume() }
    }

    @objc private nonisolated func routeChanged() {
        Task { @MainActor [weak self] in self?.heartbeat() }
    }

    @objc private nonisolated func mediaReset() {
        Task { @MainActor [weak self] in
            self?.silence = nil
            self?.alarm = nil
            self?.alarmFile = nil
            self?.chimePlayer = nil
            self?.previewPlayer = nil
            self?.resume()
        }
    }

    private func resume() {
        if keepingAlive { begin() }
        if alarming { startAlarm(alarmLevel ?? .urgent) }
    }
}

/// 本機通知（App 在前景時也顯示橫幅並出聲）。
@MainActor
final class NotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    func install() { UNUserNotificationCenter.current().delegate = self }

    /// nil＝還沒問過或尚未取得。
    private(set) var allowed: Bool?

    func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in
            Task { @MainActor [weak self] in self?.refresh() }
        }
    }

    func refresh() {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let status = settings.authorizationStatus
            Task { @MainActor [weak self] in
                switch status {
                case .authorized, .provisional, .ephemeral: self?.allowed = true
                case .denied: self?.allowed = false
                default: self?.allowed = nil
                }
            }
        }
    }

    func post(title: String, body: String) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        c.interruptionLevel = .active
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }
}

/// 看門狗：監控中每 30 秒把「3 分鐘後提醒 App 停止運作」的通知往後延。App 被系統關掉時，延不了，通知就會跳出來。
@MainActor
final class Watchdog: WatchdogControl {
    static let id = "sleepguard.watchdog"
    private var task: Task<Void, Never>?

    func arm() {
        task?.cancel()
        task = Task { @MainActor in
            while !Task.isCancelled {
                Self.reschedule()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    func disarm() {
        task?.cancel()
        task = nil
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.id])
    }

    private static func reschedule() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        let c = UNMutableNotificationContent()
        c.title = "⚠️ 睡眠守護已停止運作"
        c.body = "請立刻打開 App 確認監控狀態。"
        c.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 180, repeats: false)
        center.add(UNNotificationRequest(identifier: id, content: c, trigger: trigger))
    }
}
