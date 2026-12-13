import Foundation
import SleepGuardCore
import SleepGuardFakes

/// UI 測試模式：時間加速，假戒指與假插座照 FakeScenario 腳本送資料。

final class AcceleratedClock: AppClock {
    private let origin = Date()
    private let speed: Double
    init(speed: Double) { self.speed = speed }
    func now() -> Double { Date().timeIntervalSince(origin) * speed }
}

/// 依虛擬時間把腳本步驟分送給假戒指與假插座。腳本時間從「開始監控」那一刻起算。
@MainActor
final class FakeDriver {
    private let steps: [FakeStep]
    private let clock: AppClock
    private var index = 0
    private var base: Double = 0
    private var task: Task<Void, Never>?
    private var users = 0
    weak var ring: FakeRing?
    weak var plug: FakePlug?
    /// 可同時有多台假呼吸器（三台版 UI 測試），每台都收到同一份腳本數值。
    private var cpaps: [() -> FakeCpap?] = []

    func register(_ c: FakeCpap) {
        cpaps = cpaps.filter { $0() != nil && $0() !== c }
        cpaps.append { [weak c] in c }
    }

    init(steps: [FakeStep], clock: AppClock) {
        self.steps = steps
        self.clock = clock
    }

    func attach() {
        users += 1
        guard task == nil else { return }
        index = 0
        base = clock.now()
        task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.pump()
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    func detach() {
        users -= 1
        if users <= 0 {
            users = 0
            task?.cancel()
            task = nil
        }
    }

    private func pump() {
        let elapsed = clock.now() - base
        while index < steps.count, steps[index].time <= elapsed {
            switch steps[index].input {
            case .ring(let r): ring?.deliver(r)
            case .ringLost: ring?.lost()
            case .watts(let w): plug?.deliver(w)
            case .cpap(let c): for get in cpaps { get()?.deliver(c) }
            }
            index += 1
        }
    }
}

@MainActor
final class FakeRing: RingSource {
    var onReading: ((RingReading) -> Void)?
    var onConnected: (() -> Void)?
    var onDisconnected: (() -> Void)?
    var statusText = "搜尋戒指中"
    private let driver: FakeDriver
    private var connected = false

    init(driver: FakeDriver) { self.driver = driver }

    func start() { driver.ring = self; driver.attach() }
    func stop() { driver.detach() }

    func deliver(_ r: RingReading) {
        if !connected { connected = true; statusText = "已連線"; onConnected?() }
        onReading?(r)
    }

    func lost() {
        connected = false
        statusText = "斷線，重新連線中"
        onDisconnected?()
    }
}

@MainActor
final class FakePlug: PlugSource {
    var onWatts: ((Double?) -> Void)?
    var lastError: String?
    private let driver: FakeDriver

    init(driver: FakeDriver) { self.driver = driver }

    func start() { driver.plug = self; driver.attach() }
    func stop() { driver.detach() }
    func deliver(_ w: Double?) {
        lastError = w == nil ? "模擬讀不到" : nil
        onWatts?(w)
    }
}

@MainActor
final class FakeCpap: CpapSource {
    var onSample: ((CpapSample) -> Void)?
    var onReport: ((CpapReport) -> Void)?
    private var reported = false
    var statusText = "搜尋呼吸器中"
    private let driver: FakeDriver
    /// true＝模擬連不上（一直收不到數值）。
    private let lost: Bool

    init(driver: FakeDriver, lost: Bool = false) {
        self.driver = driver
        self.lost = lost
    }

    func start() { driver.register(self); driver.attach() }
    func stop() { driver.detach() }
    func deliver(_ s: CpapSample) {
        guard !lost else { return }
        statusText = "已連線：\(s.displayText)"
        onSample?(s)
        if !reported, let r = CpapReport(result: ["_OUD": 372, "_PIN": 2.4, "_ASC": 1.1, "_HSC": 1.3,
                                                   "_CSC": 0.6, "_OSC": 0.5, "_LK9": 0.12]) {
            reported = true
            onReport?(r)
        }
    }
}

/// UI 測試的假家裡電腦（不連網路）：`ok` 每次回一批送氣中的數值＋前一晚報告（台 111111、222222），
/// `down` 一直連不到，`badpass` 用別的密碼加密（手機端應顯示「家裡電腦密碼不對」）。
@MainActor
final class FakeHubFetcher: HubFetching {
    /// badpassgist：只填 Gist ID、密碼不對（Gist 解不開）。
    enum Mode: String { case ok, down, badpass, badpassgist }
    private let mode: Mode
    private let clock: AppClock
    private let reportAt: Double
    private var keys: HubKeys?

    init(mode: Mode, clock: AppClock) {
        self.mode = mode
        self.clock = clock
        reportAt = clock.now()
    }

    func get(_ url: URL, timeout: Double) async throws -> String {
        if mode == .down { throw HubError.unreachable("假電腦關機") }
        let k: HubKeys
        if let keys {
            k = keys
        } else {
            let pw = mode == .badpass || mode == .badpassgist ? "wrong-pass" : "test-pass"
            k = await Task.detached { HubKeys(password: pw) }.value
            keys = k
        }
        let now = clock.now()
        if url.host == "api.github.com" {
            let loc = try JSONSerialization.data(withJSONObject: ["tunnel": "https://fake.trycloudflare.com", "lan": "", "at": now])
            let content = #"{"v":1,"box":"\#(try HubCrypto.seal(loc, keys: k))"}"#
            let api = try JSONSerialization.data(withJSONObject: ["files": ["sleepguard_hub.json": ["content": content]]])
            return String(decoding: api, as: UTF8.self)
        }
        let body: [String: Any]
        if url.path.hasSuffix("/v1/ping") {
            body = ["v": 1, "now": now]
        } else {
            let params: [String: Any] = ["data": [["_MKF": [8.0]], ["_LKF": [0.2]], ["_RR2": [15.0]],
                                                  ["_TD2": [0.5]], ["_MV2": [7.0]]], "intervalMs": 2000]
            let result: [String: Any] = ["_OUD": 372, "_PIN": 2.4, "_ASC": 1.1, "_HSC": 1.3,
                                         "_CSC": 0.6, "_OSC": 0.5, "_LK9": 0.12]
            let batch: [String: Any] = ["t": now, "params": params]
            let report: [String: Any] = ["result": result, "readAt": reportAt]
            let machines: [[String: Any]] = ["111111", "222222"].map { tag -> [String: Any] in
                ["tag": tag, "name": tag, "status": "streaming", "statusText": "已連線",
                 "batches": [batch], "report": report]
            }
            body = ["v": 1, "now": now, "machines": machines]
        }
        return try HubCrypto.seal(JSONSerialization.data(withJSONObject: body), keys: k)
    }
}

/// UI 測試不發出聲音，只記錄。
@MainActor
final class SilentAlarmOutput: AlarmOutput, KeepAliveControl {
    private(set) var log: [String] = []
    func startAlarm(_ level: AlarmLevel, sound: AlarmSound) { log.append("start:\(level),\(sound.rawValue)") }
    func preview(_ sound: AlarmSound) { log.append("preview:\(sound.rawValue)") }
    func stopAlarm() { log.append("stop") }
    func chime() { log.append("chime") }
    func notify(title: String, body: String) { log.append("notify:\(title)") }
    func begin() {}
    func end() {}
    func heartbeat() {}
}

@MainActor
final class NoopWatchdog: WatchdogControl {
    func arm() {}
    func disarm() {}
}

@MainActor
final class FakeChecks: DeviceChecking {
    func preflight(settings: AlarmSettings) -> [PreflightItem] {
        [PreflightItem(id: "fake", title: "測試模式", detail: "使用假裝置", ok: true)]
    }
    func warnings() -> [String] { [] }
    func phoneBattery() -> (level: Double, charging: Bool)? { nil }
}

/// UI 測試的假上傳器：金鑰 `test-key` 才成功，不發出任何網路請求。
@MainActor
final class FakeUploader: NightUploading {
    private(set) var uploadCount = 0
    /// 傳過的檔名（UI 測試從上傳頁的 uploadLog 讀）。
    private(set) var names: [String] = []
    func ping(url: String, key: String) async -> UploadReply { reply(key) }
    func upload(url: String, key: String, name: String, csv: String) async -> UploadReply {
        uploadCount += 1
        names.append(name)
        return reply(key)
    }
    private func reply(_ key: String) -> UploadReply { key == "test-key" ? .ok : .failed(DriveUploadReplyText.badKey) }
}

/// UI 測試的資料夾寫入器：不碰檔案系統；`broken` 模擬資料夾失效。
@MainActor
final class FakeFolderWriter: NightFolderWriting {
    private let broken: Bool
    private(set) var names: [String] = []

    init(broken: Bool) { self.broken = broken }

    func choose(_ url: URL) -> Result<String, FolderError> { .success(url.lastPathComponent) }
    func write(name: String, csv: String) async -> UploadReply {
        guard !broken else { return .failed(FolderWriter.reselect) }
        names.append(name)
        return .ok
    }
    func writeTest() async -> UploadReply { broken ? .failed(FolderWriter.reselect) : .ok }
}
