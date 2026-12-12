import Foundation

/// 紀錄存到哪裡：使用者選的 Google Drive 資料夾（預設），或 Apps Script 網頁應用程式（進階）。
public enum UploadMethod: String, Codable, CaseIterable, Sendable {
    case folder, appsScript
}

/// 上傳到 Google Drive 的設定。Apps Script 的網址與金鑰由 App 存 Keychain；資料夾存安全書籤。
public struct UploadConfig: Equatable, Sendable {
    public var enabled: Bool
    public var method: UploadMethod
    public var url: String
    public var key: String
    /// 已選的資料夾名稱（給畫面看）；空字串＝還沒選。
    public var folderName: String

    public init(enabled: Bool = false, method: UploadMethod = .folder, url: String = "", key: String = "",
                folderName: String = "") {
        self.enabled = enabled
        self.method = method
        self.url = url
        self.key = key
        self.folderName = folderName
    }

    public var trimmedURL: String { url.trimmingCharacters(in: .whitespacesAndNewlines) }
    public var trimmedKey: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// 開關打開，而且：資料夾方式已選資料夾；Apps Script 方式網址是 https、金鑰不是空的（健康資料不走明文 http）。
    public var isReady: Bool {
        guard enabled else { return false }
        switch method {
        case .folder: return !folderName.isEmpty
        case .appsScript: return trimmedURL.hasPrefix("https://") && !trimmedKey.isEmpty
        }
    }
}

public enum UploadReply: Equatable, Sendable {
    case ok
    case failed(String)
}

public enum DriveUploadReplyText {
    public static let badKey = "金鑰錯誤"
    public static let network = "網路無法連線"
    /// Apps Script 部署權限不是「任何人」時，Google 會回登入頁 HTML 而不是 JSON。
    public static let badFormat = "回應格式不對（請確認部署權限為『任何人』）"
}

/// 上傳的純邏輯：組請求、解讀回覆、補傳清單、狀態文字。網路請求本身在 App 層。
public enum DriveUpload {
    /// 每次存檔後就上傳：間隔與存檔相同。
    public static let intervalSeconds: Double = NightLog.saveIntervalSeconds
    public static let timeoutSeconds: Double = 60

    public static func pingBody(key: String) -> Data {
        encode(["key": key, "action": "ping"])
    }

    /// `name` 是紀錄名稱（不含副檔名，例如 20261211-0302）。
    public static func uploadBody(key: String, name: String, csv: String) -> Data {
        encode(["key": key, "action": "upload", "name": name + ".csv",
                "data": Data(csv.utf8).base64EncodedString()])
    }

    /// `status` 為 nil 表示網路錯誤（沒有收到回應）。
    public static func reply(status: Int?, body: Data?) -> UploadReply {
        guard let status else { return .failed(DriveUploadReplyText.network) }
        guard status == 200, let body,
              let obj = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let ok = obj["ok"] as? Bool else {
            return .failed(DriveUploadReplyText.badFormat)
        }
        if ok { return .ok }
        let error = obj["error"] as? String ?? ""
        return .failed(error == "bad key" ? DriveUploadReplyText.badKey : error)
    }

    /// App 開啟時要補傳的紀錄：最近 `limit` 晚中，結束時間晚於上次成功上傳時間（或從沒傳過）的，新到舊。
    public static func pending(nights: [(name: String, endedAt: Double)], uploaded: [String: Double],
                               limit: Int = 2) -> [String] {
        nights.sorted { $0.endedAt > $1.endedAt }
            .prefix(limit)
            .filter { n in uploaded[n.name].map { $0 < n.endedAt } ?? true }
            .map(\.name)
    }

    public static func statusText(_ reply: UploadReply, at t: Double, tzOffsetSeconds: Int, isPing: Bool) -> String {
        if isPing {
            switch reply {
            case .ok: return "連線成功"
            case .failed(let why): return "連線失敗：\(why)"
            }
        }
        let iso = NightLog.isoString(t, tzOffsetSeconds: tzOffsetSeconds)
        let hhmm = String(iso.dropFirst(11).prefix(5))
        switch reply {
        case .ok: return "上次上傳 \(hhmm) 成功"
        case .failed(let why): return "上次上傳 \(hhmm) 失敗：\(why)"
        }
    }

    private static func encode(_ obj: [String: String]) -> Data {
        (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])) ?? Data()
    }
}

/// 上傳時機：開始監測後每 `interval` 秒一次；同一時間只允許一個上傳（網路卡住時不疊加）。
public struct UploadScheduler: Sendable {
    private let interval: Double
    private var lastAttempt: Double = 0
    private var inFlight = false
    private var queued = false

    public init(interval: Double = DriveUpload.intervalSeconds) {
        self.interval = interval
    }

    /// 開始監測：從 `t` 起算第一個間隔。不動進行中的上傳（它結束時自己會 finish）。
    public mutating func reset(at t: Double) {
        lastAttempt = t
    }

    /// 到期且沒有進行中的上傳 → 標記進行中並回傳 true。
    public mutating func begin(at t: Double) -> Bool {
        guard !inFlight, t - lastAttempt >= interval else { return false }
        lastAttempt = t
        inFlight = true
        return true
    }

    /// 停止監測、App 開啟補傳：不看間隔，只看有沒有進行中的上傳。
    public mutating func beginNow() -> Bool {
        guard !inFlight else { return false }
        inFlight = true
        return true
    }

    /// 停止監測：若有上傳進行中，排一次「等它結束後馬上再傳」，不疊加也不漏掉最後一段。
    public mutating func beginOrQueue() -> Bool {
        if beginNow() { return true }
        queued = true
        return false
    }

    /// 上傳結束。回傳 true 代表有排隊的上傳，呼叫端要馬上再傳一次（仍維持進行中）。
    @discardableResult
    public mutating func finish() -> Bool {
        if queued {
            queued = false
            return true
        }
        inFlight = false
        return false
    }
}
