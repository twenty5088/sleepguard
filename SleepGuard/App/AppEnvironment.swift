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
    let makeCpap: (CpapMachine) -> CpapSource
    let cpapStore: CpapPairingStore
    let alarm: AlarmOutput
    let keepAlive: KeepAliveControl
    let watchdog: WatchdogControl
    let checks: DeviceChecking
    let settingsStore: SettingsStore
    let logStore: LogStore
    let credentials: CredentialStore
    let uploader: NightUploading
    let folderWriter: NightFolderWriting
    let uploadStore: UploadStore
    let activeNight: ActiveNightStore
    let hubConfig: HubConfigStore
    let hub: HubClient

    static func make(arguments: [String]) -> AppEnvironment {
        let defaults = UserDefaults.standard
        if arguments.contains("-resetSettings") {
            SettingsStore(defaults: defaults).reset()
            UploadStore(defaults: defaults).reset()
            ActiveNightStore(defaults: defaults).reset()
            CpapReportStore(defaults: defaults).reset()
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
                let seeded = LogStore(folderName: "uitest-nights")
                // `-seedNight cpap`：舊版（v53 以前）主檔含呼吸器數值；`cpapMulti`：新版，主檔只有血氧＋插座，兒子、Kevin 各一份附檔。
                seeded.save(FakeNight.make(startedAt: start, ring: ring, cpap: variant == "cpap"), endedAt: start + 7200, retention: 14)
                if variant == "cpapMulti" {
                    for (id, name, ble) in [("00000000-0000-0000-0000-000000000001", "兒子", "ResMed 111111"),
                                            ("00000000-0000-0000-0000-000000000002", "Kevin", "ResMed 222222")] {
                        var extra = NightLog(startedAt: start)
                        for i in stride(from: 0, to: 7200, by: 2) {
                            extra.append(cpap: CpapSample(maskPressure: 7, leak: 0.2, respRate: 15, tidalVolume: 0.5, minuteVent: 7),
                                         at: start + Double(i))
                        }
                        seeded.save(extra, endedAt: start + 7200, retention: 14,
                                    machine: CpapMachine(id: id, name: name, bleName: ble))
                    }
                }
            }
            let logStore = LogStore(folderName: "uitest-nights")
            // `-cpap`：一台假呼吸器（兒子，警報）；再加 `-cpapExtra`：多一台只記錄的（Kevin）。
            let cpapStore = CpapPairingStore(defaults: defaults)
            var machines = CpapMachines()
            if arguments.contains("-cpap") {
                machines.upsert(id: "00000000-0000-0000-0000-000000000001", bleName: "ResMed 111111")
                machines.rename("00000000-0000-0000-0000-000000000001", to: "兒子")
                if arguments.contains("-cpapExtra") {
                    machines.upsert(id: "00000000-0000-0000-0000-000000000002", bleName: "ResMed 222222")
                    machines.rename("00000000-0000-0000-0000-000000000002", to: "Kevin")
                }
                // `-cpapNoUpload`：負責警報的那台（兒子）關掉上傳。
                if arguments.contains("-cpapNoUpload") {
                    machines.setUpload("00000000-0000-0000-0000-000000000001", on: false)
                }
                // `-cpapNoAlarm`：每台都只記錄（呼吸器藍牙不應響任何警報）。
                if arguments.contains("-cpapNoAlarm") {
                    machines.setAlarms("00000000-0000-0000-0000-000000000001", on: false)
                }
                // `-cpapExtraAlarms`：Kevin 那台也響警報。
                if arguments.contains("-cpapExtraAlarms") {
                    machines.setAlarms("00000000-0000-0000-0000-000000000002", on: true)
                }
                // `-cpapHub`：兒子那台改由家裡電腦連線。
                if arguments.contains("-cpapHub") {
                    machines.setLink("00000000-0000-0000-0000-000000000001", to: .hub)
                }
            }
            cpapStore.replaceForUITest(machines)
            // `-hubFake ok|down|badpass`：假家裡電腦（已填好區網位址與密碼）；沒給＝沒設定、也連不到。
            // `badpassgist`：只填 Gist ID（沒有區網位址）、密碼不對。
            let hubMode = arguments.firstIndex(of: "-hubFake").flatMap { i in
                i + 1 < arguments.count ? FakeHubFetcher.Mode(rawValue: arguments[i + 1]) : nil
            }
            let hubConfig = HubConfigStore(testLAN: hubMode == nil || hubMode == .badpassgist ? "" : "http://hub.test:8765",
                                           testPassword: hubMode == nil ? nil : "test-pass")
            if hubMode == .badpassgist { hubConfig.gistID = "fakegist1" }
            let hub = HubClient(config: hubConfig, fetcher: FakeHubFetcher(mode: hubMode ?? .down, clock: clock),
                                pollInterval: .milliseconds(200))
            return AppEnvironment(
                isUITest: true,
                clock: clock,
                tickInterval: .milliseconds(100),
                makeRing: { FakeRing(driver: driver) },
                makePlug: { _ in FakePlug(driver: driver) },
                // `-cpapExtraLost`：Kevin 那台一直連不上。
                makeCpap: { m in
                    if m.link == .hub { return HubCpapSource(tag: m.hubKey, hub: hub) }
                    return FakeCpap(driver: driver, lost: arguments.contains("-cpapExtraLost")
                                    && m.id == "00000000-0000-0000-0000-000000000002")
                },
                cpapStore: cpapStore,
                alarm: audio,
                keepAlive: audio,
                watchdog: NoopWatchdog(),
                checks: FakeChecks(),
                settingsStore: SettingsStore(defaults: defaults),
                logStore: logStore,
                credentials: CredentialStore(),
                uploader: FakeUploader(),
                folderWriter: FakeFolderWriter(broken: arguments.contains("-uploadFolderBroken")),
                uploadStore: UploadStore(defaults: defaults),
                activeNight: ActiveNightStore(defaults: defaults),
                hubConfig: hubConfig,
                hub: hub
            )
        }
        let player = AlarmPlayer()
        let credentials = CredentialStore()
        let cpapStore = CpapPairingStore()
        let hubConfig = HubConfigStore(defaults: defaults)
        let hub = HubClient(config: hubConfig, fetcher: URLSessionHubFetcher(), pollInterval: .seconds(2))
        return AppEnvironment(
            isUITest: false,
            clock: SystemClock(),
            tickInterval: .seconds(1),
            makeRing: { RingClient() },
            makePlug: { settings in
                guard let c = credentials.load(), c.isComplete else { return nil }
                return TapoClient(host: c.host, email: c.email, password: c.password, pollSeconds: settings.plugPollSeconds)
            },
            makeCpap: { m in
                if m.link == .hub { return HubCpapSource(tag: m.hubKey, hub: hub) }
                // 清單裡的 id 都來自 CBPeripheral.identifier，一定是合法 UUID；萬一不是，用一個連不到的 id（只會顯示搜尋中）。
                return CpapClient(store: cpapStore, mode: .monitor(device: UUID(uuidString: m.id) ?? UUID()))
            },
            cpapStore: cpapStore,
            alarm: player,
            keepAlive: player,
            watchdog: Watchdog(),
            checks: DeviceChecks(audio: player, credentials: credentials, cpapStore: cpapStore),
            settingsStore: SettingsStore(defaults: defaults),
            logStore: LogStore(folderName: "nights"),
            credentials: credentials,
            uploader: DriveUploader(),
            folderWriter: FolderWriter(defaults: defaults),
            uploadStore: UploadStore(defaults: defaults),
            activeNight: ActiveNightStore(defaults: defaults),
            hubConfig: hubConfig,
            hub: hub
        )
    }
}
