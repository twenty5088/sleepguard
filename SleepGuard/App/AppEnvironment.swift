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
    let alarm: AlarmOutput
    let keepAlive: KeepAliveControl
    let watchdog: WatchdogControl
    let checks: DeviceChecking
    let settingsStore: SettingsStore
    let logStore: LogStore
    let credentials: CredentialStore

    static func make(arguments: [String]) -> AppEnvironment {
        let defaults = UserDefaults.standard
        if arguments.contains("-resetSettings") { SettingsStore(defaults: defaults).reset() }
        if arguments.contains("-uitest") {
            let scenarioName = arguments.firstIndex(of: "-scenario").flatMap { i in
                i + 1 < arguments.count ? arguments[i + 1] : nil
            } ?? "normal"
            let clock = AcceleratedClock(speed: 10)
            let driver = FakeDriver(steps: FakeScenario.named(scenarioName), clock: clock)
            let audio = SilentAlarmOutput()
            let logStore = LogStore(folderName: "uitest-nights")
            if arguments.contains("-seedNight") {
                // UI 測試：先存一晚假紀錄（2 小時、含血氧下探與呼吸器停止），讓紀錄分頁有東西可點。
                let start = Date().timeIntervalSince1970 - 3 * 3600
                logStore.save(FakeNight.make(startedAt: start), endedAt: start + 7200, retention: 14)
            }
            return AppEnvironment(
                isUITest: true,
                clock: clock,
                tickInterval: .milliseconds(100),
                makeRing: { FakeRing(driver: driver) },
                makePlug: { _ in FakePlug(driver: driver) },
                alarm: audio,
                keepAlive: audio,
                watchdog: NoopWatchdog(),
                checks: FakeChecks(),
                settingsStore: SettingsStore(defaults: defaults),
                logStore: logStore,
                credentials: CredentialStore()
            )
        }
        let player = AlarmPlayer()
        let credentials = CredentialStore()
        return AppEnvironment(
            isUITest: false,
            clock: SystemClock(),
            tickInterval: .seconds(1),
            makeRing: { RingClient() },
            makePlug: { settings in
                guard let c = credentials.load(), c.isComplete else { return nil }
                return TapoClient(host: c.host, email: c.email, password: c.password, pollSeconds: settings.plugPollSeconds)
            },
            alarm: player,
            keepAlive: player,
            watchdog: Watchdog(),
            checks: DeviceChecks(audio: player, credentials: credentials),
            settingsStore: SettingsStore(defaults: defaults),
            logStore: LogStore(folderName: "nights"),
            credentials: credentials
        )
    }
}
