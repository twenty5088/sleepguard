import Foundation
import SleepGuardCore

/// App 與外部裝置之間的介面。正式版接 CoreBluetooth／URLSession／AVAudioSession，UI 測試接假裝置。
@MainActor
protocol RingSource: AnyObject {
    var onReading: ((RingReading) -> Void)? { get set }
    var onConnected: (() -> Void)? { get set }
    var onDisconnected: (() -> Void)? { get set }
    /// 給畫面看的連線狀態（例如「搜尋戒指中」「藍牙未開啟」）。
    var statusText: String { get }
    func start()
    func stop()
}

@MainActor
protocol PlugSource: AnyObject {
    /// nil＝這次讀不到。
    var onWatts: ((Double?) -> Void)? { get set }
    var lastError: String? { get }
    func start()
    func stop()
}

/// 呼吸器藍牙（AirCurve 11）：每 2 秒送一筆治療數值。
@MainActor
protocol CpapSource: AnyObject {
    var onSample: ((CpapSample) -> Void)? { get set }
    /// 呼吸器自己算的前一晚報告（連上後讀一次、之後每 10 分鐘）。
    var onReport: ((CpapReport) -> Void)? { get set }
    /// 給畫面看的連線狀態（例如「搜尋呼吸器中」「配對已失效」）。
    var statusText: String { get }
    func start()
    func stop()
}

/// 抓家裡電腦（或 GitHub Gist）的回覆內容；失敗丟 HubError.unreachable。
@MainActor
protocol HubFetching: AnyObject {
    func get(_ url: URL, timeout: Double) async throws -> String
}

/// 把紀錄寫進「檔案」App 選的資料夾（Google Drive App 的資料夾）。
@MainActor
protocol NightFolderWriting: AnyObject {
    /// 記住選好的資料夾，回傳資料夾名稱。
    func choose(_ url: URL) -> Result<String, FolderError>
    func write(name: String, csv: String) async -> UploadReply
    /// 寫一個小測試檔（sleepguard-test.csv）。
    func writeTest() async -> UploadReply
}

/// 夜間紀錄上傳（Apps Script 方式；UI 測試用假上傳器）。
@MainActor
protocol NightUploading: AnyObject {
    func ping(url: String, key: String) async -> UploadReply
    func upload(url: String, key: String, name: String, csv: String) async -> UploadReply
}

@MainActor
protocol AlarmOutput: AnyObject {
    /// 開始（或換成）某個聲音的警報；已在播同一個聲音就繼續播。
    func startAlarm(_ level: AlarmLevel, sound: AlarmSound)
    func stopAlarm()
    /// 設定頁試聽（播一次 3 秒；警報響著時不播）。
    func preview(_ sound: AlarmSound)
    func chime()
    func notify(title: String, body: String)
}

@MainActor
protocol KeepAliveControl: AnyObject {
    func begin()
    func end()
    /// 每次 tick 呼叫：無聲音訊或警報音被系統停掉時重新啟動（審查 I2）。
    func heartbeat()
}

@MainActor
protocol WatchdogControl: AnyObject {
    func arm()
    func disarm()
}

@MainActor
protocol AppClock: AnyObject {
    /// 秒（正式版是 Unix 時間；UI 測試是加速後的虛擬時間）。
    func now() -> Double
}

struct PreflightItem: Identifiable, Equatable {
    let id: String
    let title: String
    let detail: String
    /// true＝通過、false＝有問題、nil＝請自行確認。
    let ok: Bool?
}

@MainActor
protocol DeviceChecking: AnyObject {
    func preflight(settings: AlarmSettings) -> [PreflightItem]
    /// 主畫面常駐警告（例如輸出不是手機喇叭、簽章快到期）。
    func warnings() -> [String]
    /// (電量 0…1, 是否充電中)；模擬器等無法取得時回 nil。
    func phoneBattery() -> (level: Double, charging: Bool)?
}

final class SystemClock: AppClock {
    func now() -> Double { Date().timeIntervalSince1970 }
}
