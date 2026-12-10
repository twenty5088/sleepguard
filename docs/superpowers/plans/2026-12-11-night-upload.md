# 夜間紀錄定時上傳 Google Drive — 實作計畫

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 監測中每 10 分鐘、停止時、App 開啟補傳，把當晚 CSV 上傳到 Kevin 的 Google Drive「睡眠守護/紀錄」，電腦經 `G:\` 直接讀。

**Architecture:**
- 判斷邏輯放在 Core 的 `DriveUpload.swift`：設定是否就緒、組請求、解讀回覆、排程、補傳清單。這部分可以在 Linux 上做單元測試。
- 網路請求和 Keychain 放在 App 層。
- 伺服器端是獨立的 Apps Script 專案，範本放在 `appsscript/`，用 Node 測試。
- 先修戒指讀值重複寫入，讓檔案縮小約 7 倍。

**Tech Stack:** Swift 6、XCTest、SwiftUI、URLSession、Security（Keychain）、Google Apps Script、Node 24（`node --test`）。

**Spec:** `docs/superpowers/specs/2026-12-11-night-upload-design.md`

## Global Constraints
- 上傳間隔 600 秒；請求逾時 60 秒；同一時間最多 1 個上傳。
- 補傳只看最近 2 晚。
- Drive 路徑「我的雲端硬碟/睡眠守護/紀錄/<yyyyMMdd-HHmm>.csv」，檔名必須符合 `^\d{8}-\d{4}\.csv$`。
- 請求 JSON `{key, action, name, data}`：`action` 是 `ping` 或 `upload`，`data` 是 CSV UTF-8 的 base64。
- 網址和金鑰只存 Keychain（service `sleepguard.upload`）；開關存 UserDefaults，預設關閉。repo 裡只有 `__KEY__` 佔位。
- 網址必須是 `https://`，否則視為未設定。
- 上傳失敗不響警報、不發通知，只更新狀態文字。警報流程不得等待網路。
- 狀態文字：
  - 未上傳過：「尚未上傳」
  - ping 成功：「連線成功」
  - ping 失敗：「連線失敗：<原因>」
  - 上傳成功：「上次上傳 HH:mm 成功」
  - 上傳失敗：「上次上傳 HH:mm 失敗：<原因>」
- 失敗原因：
  - 回覆 `bad key` → 「金鑰錯誤」
  - 回覆不是 JSON → 「回應格式不對（請確認部署權限為『任何人』）」
  - 網路錯誤 → 「網路無法連線」
  - 其他 → 伺服器回的 `error` 原文
- 照舊：戒指只送 0x04、插座只用唯讀方法；公開 repo 不放個資或帳密。commit 結尾加 `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`。

## Review Focus
1. 網路很慢或卡住時，第二輪不能再疊一個上傳，警報照常。→ Task 3 `testInFlightBlocksNewAttempt`；AppModel 用 `Task` 非同步上傳。
2. Apps Script 部署權限設錯時，Google 回的是登入頁 HTML，必須顯示失敗，不能顯示成功。→ Task 3 `testHtmlReplyIsFailure`。
3. 檔名被竄改成 `../x.csv` 或 `.txt` 時要拒絕。→ Task 2 `rejects bad names`。
4. 貼上的網址或金鑰前後有空白、網址是 `http://` 時，空白要去掉；`http://` 一律不傳。→ Task 3 `testConfigTrimsAndRequiresHttps`。
5. 本機已經刪掉的舊晚（超過保留天數）不補傳，也不會出錯。→ Task 3 `testPendingOnlyRecentTwoAndNewerThanUpload`；App 層讀不到檔案就略過。

---

### Task 1: 戒指讀值同一秒重複不寫入

**Files:**
- Modify: `Packages/SleepGuardCore/Sources/SleepGuardCore/Log/NightLog.swift`（`append(reading:at:)`）
- Test: `Packages/SleepGuardCore/Tests/SleepGuardCoreTests/NightLogDedupeTests.swift`

**Interfaces:** Produces 行為：同一個整數秒內，如果 CSV 可見欄位（spo2、hr、motion、state）和上一筆戒指列完全相同就不寫。`minSpO2` 照常更新。

- [ ] **Step 1: 寫失敗測試**（`s = 1_765_000_000`，`r = RingReading(state: 1, spo2: 97, motion: 2, heartRate: 70, battery: 80)`）
```swift
func testSameSecondIdenticalReadingLoggedOnce() {
    var log = NightLog(startedAt: s)
    for dt in [0.1, 0.5, 0.9] { log.append(reading: r, at: s + dt) }
    log.append(reading: r, at: s + 1.2)                       // 下一秒 → 保留
    let r2 = RingReading(state: 1, spo2: 96, motion: 2, heartRate: 70, battery: 80)
    log.append(reading: r2, at: s + 1.4)                      // 值不同 → 保留
    log.append(reading: r, at: s + 1.6)                       // 和上一筆（r2）不同 → 保留
    XCTAssertEqual(log.rows.count, 4)
}
func testWattsRowBetweenDoesNotDefeatDedupe() {
    var log = NightLog(startedAt: s)
    log.append(reading: r, at: s + 0.1); log.append(watts: 18, at: s + 0.2); log.append(reading: r, at: s + 0.3)
    XCTAssertEqual(log.rows.count, 2)
}
func testBatteryOnlyChangeIsStillDuplicate() {
    var log = NightLog(startedAt: s)
    log.append(reading: r, at: s + 0.1)
    log.append(reading: RingReading(state: 1, spo2: 97, motion: 2, heartRate: 70, battery: 79), at: s + 0.2)
    XCTAssertEqual(log.rows.count, 1)
}
```
- [ ] **Step 2:** `scripts/ci.sh core`。預期 FAIL：3 個測試的 `rows.count` 不符（4→6、2→3、1→2）。
- [ ] **Step 3: 實作**：在 `NightLog` 加 `private var lastRing: (second: Int, reading: RingReading)?`，在 `append(reading:at:)` 比對。`second = Int(t.rounded(.down))`。
- [ ] **Step 4:** `scripts/ci.sh core`。預期 PASS，Core 108 → 111。
- [ ] **Step 5: Commit** `fix(core): log identical ring reading once per second (was 8-17x)`

### Task 2: Apps Script 上傳端點＋Node 測試＋部署說明

**Files:**
- Create: `appsscript/Code.template.gs`、`appsscript/README.md`、`tests/gs/upload.test.js`
- Modify: `.github/workflows/core.yml`（新增 job `gs-tests`：`ubuntu-latest`，步驟 `actions/checkout@v4` → `node --test tests/gs/`）

**Interfaces:**
- Produces 端點規格（Task 3 依賴）：
  - 回覆一律是 JSON。
  - `ping` → `{ok:true}`。
  - `upload` → `{ok:true,size:N}`。
  - 錯誤 → `{ok:false,error:"bad json"|"bad key"|"bad name"|"bad action"}`。
- 常數：`KEY='__KEY__'`、`ROOT_NAME='睡眠守護'`、`SUB_NAME='紀錄'`、`NAME_RE=/^\d{8}-\d{4}\.csv$/`。
- 資料夾不存在就建立。同名檔案先 `setTrashed(true)` 再建立新檔，mime 是 `text/csv`。

- [ ] **Step 1: 寫失敗測試**：用 `node:vm` 載入範本，並把 `__KEY__` 換成 `k`；用假的 `DriveApp`／`Utilities`／`ContentService` 記錄呼叫。比照 `C:\Users\Kevin\voicejournal\tests\gs\route.test.js` 的寫法。測試：
  - `ping ok`
  - `bad key`（`{ok:false,error:'bad key'}`）
  - `rejects bad names`（`../x.csv`、`20261211-0302.txt`、`2026121-0302.csv`）
  - `upload creates folders and file with decoded content`
  - `second upload trashes old file of same name`
  - `bad json`
  - `bad action`
- [ ] **Step 2:** `node --test tests/gs/`。預期 FAIL：找不到 `appsscript/Code.template.gs`。
- [ ] **Step 3: 實作** `doPost(e)`、`rootFolder_()`（沒有就建立）、`out_(obj)`。
- [ ] **Step 4:** `node --test tests/gs/`。預期 7/7 PASS。
- [ ] **Step 5: README**：寫給 Kevin 的部署步驟，用中文：
  1. 用 PowerShell `[guid]::NewGuid()` 產生金鑰。
  2. 用個人 Google 帳號到 script.google.com 新增專案「睡眠守護上傳」。
  3. 貼上範本，並把 `__KEY__` 換成金鑰。
  4. 部署為網頁應用程式：執行身分選「我」、存取權選「任何人」。
  5. 授權。
  6. 複製網址。
  7. 在 App「設定 → 上傳到 Google Drive」填網址和金鑰，按「測試連線」。

  也要註明：金鑰和網址不要寫進任何檔案或 commit。
- [ ] **Step 6:** `scripts/ci.sh core`。預期兩個 job 都綠。
- [ ] **Step 7: Commit** `feat(appsscript): Drive upload endpoint for night CSV + node tests`

### Task 3: Core 上傳邏輯 `DriveUpload`

**Files:**
- Create: `Packages/SleepGuardCore/Sources/SleepGuardCore/Upload/DriveUpload.swift`
- Test: `Packages/SleepGuardCore/Tests/SleepGuardCoreTests/DriveUploadTests.swift`

**Interfaces（Produces，Task 4 使用）：**
```swift
public struct UploadConfig: Equatable, Sendable {
    public var enabled: Bool; public var url: String; public var key: String
    public init(enabled: Bool = false, url: String = "", key: String = "")
    public var trimmedURL: String { get }; public var trimmedKey: String { get }
    public var isReady: Bool { get }   // enabled && trimmedURL 以 https:// 開頭 && !trimmedKey.isEmpty
}
public enum UploadReply: Equatable, Sendable { case ok; case failed(String) }
public enum DriveUpload {
    public static let intervalSeconds: Double = 600
    public static let timeoutSeconds: Double = 60
    public static func pingBody(key: String) -> Data
    public static func uploadBody(key: String, name: String, csv: String) -> Data   // name 不含 .csv，body 內為 "<name>.csv"
    public static func reply(status: Int?, body: Data?) -> UploadReply              // status nil = 網路錯誤
    public static func pending(nights: [(name: String, endedAt: Double)], uploaded: [String: Double], limit: Int = 2) -> [String]
    public static func statusText(_ reply: UploadReply, at t: Double, tzOffsetSeconds: Int, isPing: Bool) -> String
}
public struct UploadScheduler: Sendable {
    public init(interval: Double = DriveUpload.intervalSeconds)
    public mutating func reset(at t: Double)      // 開始監測：從 t 起算第一個 10 分鐘
    public mutating func begin(at t: Double) -> Bool   // 到期且沒有進行中 → true 並標記進行中、記錄時間
    public mutating func beginNow() -> Bool       // 停止時：只看有沒有進行中
    public mutating func finish()
}
```

- [ ] **Step 1: 寫失敗測試**：
  - `testConfigTrimsAndRequiresHttps`：`" https://x/ "` 加 `" k "` → ready，trimmed 結果正確；`http://x` → 不 ready；`enabled=false` → 不 ready；key 是空白 → 不 ready。
  - `testUploadBodyFields`：用 `JSONSerialization` 解回後，`key=="k"`、`action=="upload"`、`name=="20261211-0302.csv"`，`data` 的 base64 解回後等於原 CSV（含中文 `"呼吸器"`）。
  - `testPingBody`：`action=="ping"`，而且沒有 `data`。
  - `testReplyMapping`：
    - `(200, {"ok":true})` → `.ok`
    - `(200, {"ok":false,"error":"bad key"})` → `.failed("金鑰錯誤")`
    - `(200, {"ok":false,"error":"bad name"})` → `.failed("bad name")`
    - `(nil, nil)` → `.failed("網路無法連線")`
  - `testHtmlReplyIsFailure`：`(200, "<html>…")` 和 `(500, "{}")` → `.failed("回應格式不對（請確認部署權限為『任何人』）")`。
  - `testSchedulerInterval`：`reset(at:0)`；`begin(at:599)` → false；`begin(at:600)` → true；`finish()`；`begin(at:1199)` → false；`begin(at:1200)` → true。
  - `testInFlightBlocksNewAttempt`：`begin(at:600)` true 之後、還沒 `finish`：`begin(at:5000)` → false、`beginNow()` → false；`finish()` 之後 `beginNow()` → true。
  - `testPendingOnlyRecentTwoAndNewerThanUpload`：三晚 a(endedAt 300)、b(200)、c(100)，`uploaded = ["a": 400, "b": 150]` → `["b"]`（a 已傳過、c 超過 2 晚不看）；`uploaded = [:]` → `["a","b"]`。nights 輸入順序打亂，結果依 endedAt 新到舊。
  - `testStatusText`（`tzOffsetSeconds: 28800`，`t` 對到 03:12）：
    - `.ok` 加 ping → 「連線成功」
    - `.failed("金鑰錯誤")` 加 ping → 「連線失敗：金鑰錯誤」
    - `.ok` → 「上次上傳 03:12 成功」
    - `.failed("網路無法連線")` → 「上次上傳 03:12 失敗：網路無法連線」
- [ ] **Step 2:** `scripts/ci.sh core`。預期 FAIL：編譯錯誤，`UploadConfig` 未定義。先放空殼讓測試能編譯，再跑一次，確認斷言失敗。這個做法照上一輪 Ruling。
- [ ] **Step 3: 實作**。JSON 用 `JSONSerialization`；HH:mm 用 `NightLog.isoString(t, tzOffsetSeconds:)` 的第 11～15 個字元；`reply` 只在 `status == 200` 而且能解成含 `ok` 的物件時，才看 `ok`／`error`。
- [ ] **Step 4:** `scripts/ci.sh core`。預期 PASS，Core 111 → 120。
- [ ] **Step 5: Commit** `feat(core): DriveUpload config/body/reply/scheduler/pending`

### Task 4: App 接上上傳（設定頁、上傳器、時機）＋UI 測試

**Files:**
- Create: `SleepGuard/Services/DriveUploader.swift`、`SleepGuard/Views/UploadSettingsView.swift`
- Modify:
  - `SleepGuard/App/Ports.swift`：protocol `NightUploading`
  - `SleepGuard/Services/Stores.swift`：`UploadStore`
  - `SleepGuard/App/AppEnvironment.swift`：`uploader`、`uploadStore`；UI 測試用 `FakeUploader`
  - `SleepGuard/App/FakeDevices.swift`：`FakeUploader`
  - `SleepGuard/App/AppModel.swift`
  - `SleepGuard/Views/SettingsView.swift`：加一個 `NavigationLink`
  - `SleepGuardUITests/SleepGuardUITests.swift`

**Interfaces:**
- Consumes：Task 3 的全部介面。
- Produces：
```swift
@MainActor protocol NightUploading: AnyObject {
    func ping(url: String, key: String) async -> UploadReply
    func upload(url: String, key: String, name: String, csv: String) async -> UploadReply
}
@MainActor final class UploadStore {          // Keychain service "sleepguard.upload"（帳號 url、key）；enabled／uploaded／status 存 UserDefaults
    func load() -> UploadConfig; func save(_ c: UploadConfig)
    var uploaded: [String: Double] { get set }   // 只留最新 30 筆
    var status: String { get set }               // 預設「尚未上傳」
}
// AppModel 新增：
var uploadConfig: UploadConfig        // didSet 存 UploadStore
private(set) var uploadStatus: String
func testUploadConnection()           // 呼叫 ping，更新 uploadStatus
func uploadPendingNights()            // App 開啟時（RootView .task）呼叫：DriveUpload.pending → 逐一上傳
```
- `DriveUploader`：
  - `URLRequest` 用 POST、`Content-Type: application/json`、`timeoutInterval = DriveUpload.timeoutSeconds`；Apps Script 回 302 時讓 URLSession 自動跟隨。
  - 上傳期間包在 `UIApplication.beginBackgroundTask` 裡，讓停止監測後切到背景也能傳完。
  - 回覆交給 `DriveUpload.reply` 解讀。
- `FakeUploader`：
  - 金鑰 `test-key` → `.ok`，其他金鑰 → `.failed("金鑰錯誤")`。
  - `upload` 規則相同；呼叫次數記在 `uploadCount`。
- AppModel 時機：
  - `start()`：`scheduler.reset(at: t)`。
  - `tick()` 每次 `saveLog()` 之後：如果 `uploadConfig.isReady && scheduler.begin(at: t)`，就開一個 `Task` 上傳目前這晚，完成時 `finish()`，用 `statusText` 更新狀態，成功時把 `uploaded[name] = clock.now()`。
  - `stop()` 在 `saveLog()` 之後：條件相同，但改用 `beginNow()`。
  - 上傳內容讀 `logStore.csvURL(name)` 檔案；讀不到就略過。
- 設定頁畫面識別碼：
  - `uploadSettingsLink`（文字「上傳到 Google Drive」）
  - `uploadEnabledToggle`
  - `uploadURLField`
  - `uploadKeyField`（`SecureField`）
  - `uploadTestButton`（「測試連線」）
  - `uploadStatus`
  - 頁尾說明：「每 10 分鐘上傳當晚紀錄；上傳失敗不影響警報。部署步驟見 repo 的 appsscript/README.md。」

- [ ] **Step 1: 寫失敗的 UI 測試** `testUploadSettingsAndUploadOnStop`：
```swift
let app = launch("normal")
startMonitoring(app); app.buttons["stopButton"].tap()
app.tabBars.buttons["設定"].tap(); el(app, "uploadSettingsLink").tap()
waitLabel(el(app, "uploadStatus"), contains: "尚未上傳")          // 開關關著：完全沒上傳
el(app, "uploadEnabledToggle").tap()
el(app, "uploadURLField").tap(); el(app, "uploadURLField").typeText("https://example.invalid/exec")
el(app, "uploadKeyField").tap(); el(app, "uploadKeyField").typeText("wrong")
el(app, "uploadTestButton").tap()
waitLabel(el(app, "uploadStatus"), contains: "連線失敗：金鑰錯誤")
// 清空金鑰後改填 test-key，再測試一次
waitLabel(el(app, "uploadStatus"), contains: "連線成功")
app.tabBars.buttons["監控"].tap(); startMonitoring(app); app.buttons["stopButton"].tap()
app.tabBars.buttons["設定"].tap(); el(app, "uploadSettingsLink").tap()
waitLabel(el(app, "uploadStatus"), contains: "成功"); waitLabel(el(app, "uploadStatus"), contains: "上次上傳")
```
分頁名稱用 `RootView` 實際的文字。`-resetSettings` 也要清掉 `UploadStore`，包括 Keychain 和 UserDefaults，確保每次測試從「尚未上傳」開始。
- [ ] **Step 2:** 先只加測試和識別碼不存在的情況，跑 `scripts/ci.sh ios`。預期這項 UI 測試在 `uploadSettingsLink` 失敗，其他測試全綠。
- [ ] **Step 3: 實作**上面列的檔案。
- [ ] **Step 4:** `scripts/ci.sh ios`。預期 Core 120/120、UI 8/8、0 警告。
- [ ] **Step 5: Commit** `feat: upload night CSV to Google Drive every 10 min, on stop, and on launch`

### Task 5: 審查、ipa、進度
- [ ] **Step 1:** 派最強模型的子代理，唯讀審查這次的 diff。審查重點：Review Focus 五項、金鑰外洩、警報是否受網路影響。Critical／Important 先寫失敗測試再修，修完再跑 `scripts/ci.sh ios`。
- [ ] **Step 2:** 從通過的 ios run 下載 ipa，存成 `dist/SleepGuard-v<run編號>.ipa`。
- [ ] **Step 3:** 更新 `docs/superpowers/progress.md`，狀態改為 DONE，寫上測試數字和 ipa 名稱。commit 後推上去。
- [ ] **Step 4:** 回報 Kevin：
  - 部署步驟：`appsscript/README.md`。
  - 實機驗證：開始監測 10 分鐘後，看 `G:\我的雲端硬碟\睡眠守護\紀錄\` 有沒有出現檔案，之後每 10 分鐘有沒有更新。
