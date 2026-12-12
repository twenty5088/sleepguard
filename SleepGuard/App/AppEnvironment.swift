import Foundation
import SleepGuardCore
import SleepGuardFakes

/// 依啟動參數組裝正式或 UI 測試用的元件。
@MainActor
struct AppEnvironment {
    let isUITest: Bool
    let clock: AppClock
    let tickInterval: Duration
    let makeRing: () -> RingSource
    let makePlug: (AlarmSettings) -> PlugSource?
    let makeCpap: () -> CpapSource
    let cpapStore: CpapPairingStore
    let alarm: AlarmOutput
    let keepAlive: KeepAliveControl
    let watchdog: WatchdogControl
    let checks: DeviceChecking
    let settingsStore: SettingsStore
    let logStore: LogStore
    let credentials: CredentialStore
    let uploader: NightUploading
    let uploadStore: UploadStore
    let activeNight: ActiveNightStore

    static func make(arguments: [String]) -> AppEnvironment {
        let defaults = UserDefaults.standard
        if arguments.contains("-resetSettings") {
            SettingsStore(defaults: defaults).reset()
            UploadStore(defaults: defaults).reset()
            ActiveNightStore(defaults: defaults).reset()
        }
        if arguments.contains("-uitest") {
            let scenarioName = arguments.firstIndex(of: "-scenario").flatMap { i in
                i + 1 < arguments.count ? arguments[i + 1] : nil
            } ?? "normal"
            let clock = AcceleratedClock(speed: 10)
            let driver = FakeDriver(steps: FakeScenario.named(scenarioName), clock: clock)
            let audio = SilentAlarmOutput()
            if let i = arguments.firstIndex(of: "-seedNight") {
                // UI 測試：清空測試紀錄夾後存一晚假紀錄（2 小時、含血氧下探與呼吸器停止），讓紀錄分頁只有這一晚可點。
                // `-seedNight plugOnly`：同一晚但沒有戒指讀值；`-seedNight cpap`：加上呼吸器藍牙數值。
                let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                try? FileManager.default.removeItem(at: docs.appendingPathComponent("uitest-nights", isDirectory: true))
                let variant = i + 1 < arguments.count ? arguments[i + 1] : ""
                let ring = variant != "plugOnly"
                let start = Date().timeIntervalSince1970 - 3 * 3600
                LogStore(folderName: "uitest-nights")
                    .save(FakeNight.make(startedAt: start, ring: ring, cpap: variant == "cpap"), endedAt: start + 7200, retention: 14)
            }
            let logStore = LogStore(folderName: "uitest-nights")
            return AppEnvironment(
                isUITest: true,
                clock: clock,
                tickInterval: .milliseconds(100),
                makeRing: { FakeRing(driver: driver) },
                makePlug: { _ in FakePlug(driver: driver) },
                makeCpap: { FakeCpap(driver: driver) },
                cpapStore: CpapPairingStore(),
                alarm: audio,
                keepAlive: audio,
                watchdog: NoopWatchdog(),
                checks: FakeChecks(),
                settingsStore: SettingsStore(defaults: defaults),
                logStore: logStore,
                credentials: CredentialStore(),
                uploader: FakeUploader(),
                uploadStore: UploadStore(defaults: defaults),
                activeNight: ActiveNightStore(defaults: defaults)
            )
        }
        let player = AlarmPlayer()
        let credentials = CredentialStore()
        let cpapStore = CpapPairingStore()
        return AppEnvironment(
            isUITest: false,
            clock: SystemClock(),
            tickInterval: .seconds(1),
            makeRing: { RingClient() },
            makePlug: { settings in
                guard let c = credentials.load(), c.isComplete else { return nil }
                return TapoClient(host: c.host, email: c.email, password: c.password, pollSeconds: settings.plugPollSeconds)
            },
            makeCpap: { CpapClient(store: cpapStore) },
            cpapStore: cpapStore,
            alarm: player,
            keepAlive: player,
            watchdog: Watchdog(),
            checks: DeviceChecks(audio: player, credentials: credentials, cpapStore: cpapStore),
            settingsStore: SettingsStore(defaults: defaults),
            logStore: LogStore(folderName: "nights"),
            credentials: credentials,
            uploader: DriveUploader(),
            uploadStore: UploadStore(defaults: defaults),
            activeNight: ActiveNightStore(defaults: defaults)
        )
    }
}
