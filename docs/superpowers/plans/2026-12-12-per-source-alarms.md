# 每個來源各自警報＋裝置管理＋Google Drive 資料夾 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 戒指、插座、每台呼吸器各自「響警報／只記錄」與聲音；設定頁有裝置管理；紀錄可直接寫進使用者選的 Google Drive 資料夾。

**Architecture:** Core 的 `MonitorSession` 加「靜音種類」與「來源名稱」，App 每個來源各開一個 session（主 session＝戒指＋插座；每台呼吸器一個），由 Core 的 `AlarmMixer` 決定播誰的聲音。上傳加 `UploadMethod`（資料夾／Apps Script），資料夾寫入走 App 層的 `FolderWriter`（安全書籤＋NSFileCoordinator）。

**Tech Stack:** Swift 6、SwiftUI、SwiftPM SleepGuardCore（Linux CI）、XCUITest（macOS CI，`scripts/ci.sh core|ios`）。

**Spec:** `docs/superpowers/specs/2026-12-12-per-source-alarms-design.md`

## Global Constraints
- 反目標：關掉某來源的警報，不能影響其他來源；任一來源斷線或亂資料，不能讓別的來源停止警報；資料夾寫入失敗不能影響警報。
- 只記錄的來源：照常判斷與顯示狀態（含「斷線」），事件寫紀錄並標未響；不響、不通知、不進警報畫面。
- 手機電量提醒：任一來源開著警報才提醒。
- v53 設定保留：已配對機器的 alarms/upload 不變；全域 urgentSound/warningSound 成為每個來源的初始聲音。
- 呼吸器 RPC 白名單不變；配對 4 位數由使用者自己輸入；配對資料只在 Keychain。
- 健康資料不走明文 http；Apps Script 網址／金鑰不寫進任何檔。
- 介面文字一律繁體中文。

## Review Focus
1. 三台同時連線、其中一台斷線（cpapLost）時，另一台拔面罩照樣響且聲音是那台的 → Task 2 UI 測試 `testOtherMachineAlarmsWhileOneLost`。
2. 兩個來源同時響、按「我知道了」後只有一個重響 → 播重響那個來源的聲音 → Task 1 `AlarmMixerTests.testPicksOnlyStillRinging`。
3. 舊版設定 JSON（沒有 ringAlarm／機器沒有聲音欄位）升級後旗標與聲音正確 → Task 1 `testLegacySettingsDecodeKeepsSounds`、`testLegacyMachineDecodes`。
4. 資料夾失效（書籤解析失敗）→ 設定頁顯示「請重新選擇資料夾」，警報照常 → Task 4 `FolderWriter` 失敗路徑回 `.failed("請重新選擇資料夾")`，UI 測試 `testFolderFailureShowsReason`（`-uploadFolderBroken`）。
5. 戒指只記錄＋血氧過低情境 → 監控頁仍顯示讀值，沒有警報畫面、沒有聲音 → Task 2 UI 測試 `testRingRecordOnlyNeverAlarms`。

---

### Task 1: Core — 來源警報設定、靜音、混音

**Files:**
- Create: `Packages/SleepGuardCore/Sources/SleepGuardCore/Alarm/AlarmSource.swift`
- Modify: `Settings.swift`、`MonitorSession.swift`、`Cpap/CpapMachines.swift`、`Log/NightLog.swift`、`Log/NightChart.swift`、`Upload/DriveUpload.swift`
- Test: `Tests/SleepGuardCoreTests/PerSourceAlarmTests.swift`（新）、更新 `CpapMachinesTests.swift`

**Interfaces (Produces):**
- `struct SourceAlarm: Codable, Equatable, Sendable { var alarms: Bool; var urgentSound: AlarmSound; var warningSound: AlarmSound; func sound(for: AlarmLevel) -> AlarmSound }`（.urgent→urgentSound，其餘→warningSound）
- `extension AlarmKind { static let ringKinds: Set<AlarmKind>  // spo2Crit, spo2Low, hrAbnormal, ringOff, ringLost, ringBattery
   static let plugKinds  // therapyStop, therapyNotStarted, plugLost
   static let cpapKinds  // cpapMaskOff, cpapStopped, cpapLost, therapyNotStarted }`
- `AlarmSettings.ringAlarm: SourceAlarm`、`plugAlarm: SourceAlarm`（解碼缺欄位 → alarms true、聲音＝解碼後的 urgentSound/warningSound）
- `AlarmSettings.mainSession: AlarmSettings`（cpapEnabled=false）、`cpapSession: AlarmSettings`（ringEnabled=false, plugEnabled=false, cpapEnabled=true）
- `AlarmSettings.mainMuted(anyAlarmOn: Bool) -> Set<AlarmKind>`：!ringAlarm.alarms→ringKinds；!plugAlarm.alarms→plugKinds；!anyAlarmOn→[.phoneBattery]
- `CpapMachine.urgentSound: AlarmSound?`、`warningSound: AlarmSound?`（缺→nil）；`func alarm(defaults: AlarmSettings) -> SourceAlarm`；`var mutedKinds: Set<AlarmKind>`（alarms ? [] : cpapKinds）
- `CpapMachines.setAlarms(_:_:)` 改為不互斥；`setSounds(_ id:, urgent:, warning:)`；`alarmMachines: [CpapMachine]`；刪除 `alarmMachine`、`recordOnly`、`effective(_:)`
- `AlarmSettings.anyAlarmOn(machines: CpapMachines) -> Bool`（ringEnabled&&ringAlarm.alarms || plugEnabled&&plugAlarm.alarms || machines.list 任一 alarms）
- `MonitorSession.init(settings:muted:label:)`、`update(settings:muted:)`；`MonitorSnapshot.ringingSince: [AlarmKind: Double]`
- `NightLog.append(event:at:muted:)`：muted 只寫列，文字 `silent:<kind>[ detail]` / `silent-recovered:<kind>`，不進 `events`
- `NightChart.AlarmMark.silent: Bool`（解析 `silent:`）
- `struct RingingAlarm: Equatable, Sendable { source: String; kind: AlarmKind; since: Double; sound: AlarmSound }`；`enum AlarmMixer { static func pick(_: [RingingAlarm]) -> RingingAlarm? }`：等級最高 → since 最早 → 陣列先後
- `UploadMethod: String, Codable { case folder, appsScript }`；`UploadConfig.method`（預設 .folder）、`folderName: String`；`isReady`：folder→enabled && !folderName.isEmpty；appsScript→原規則

- [ ] **Step 1: 寫失敗測試**（`PerSourceAlarmTests`）
  - `testLegacySettingsDecodeKeepsSounds`：JSON `{"urgentSound":"birds","warningSound":"bell"}` 解碼 → `ringAlarm == SourceAlarm(alarms: true, urgentSound: .birds, warningSound: .bell)`，plugAlarm 同。
  - `testMutedRingLogsButNeverRings`：muted=ringKinds，戒指連續 SpO2 80 超過 spo2CritSeconds → actions 不含 `.notify`／`.startAlarmSound`；`snapshot.ringing` 空；`snapshot.active` 含 `.spo2Crit`；`log.csv()` 含 `silent:spo2Crit`；`log.events` 空。
  - `testMutedRingDoesNotSilencePlug`：同一 session muted=ringKinds，插座送氣後掉到 0 W 超過 stopSeconds → 含 `.startAlarmSound(.urgent)`、ringing 含 `.therapyStop`。
  - `testLabelPrefixesNotification`：label "Kevin"、cpapSession 設定，壓力從送氣掉到 0 → notify title == "Kevin：呼吸器停止治療（可能拔面罩）"；`ringingSince[.cpapStopped] == 觸發時間`。
  - `testMainMutedRules`：ringAlarm.alarms=false → 含 ringKinds 不含 plugKinds；anyAlarmOn=false → 含 .phoneBattery。
  - `AlarmMixerTests`：`testUrgentBeatsEarlierWarning`、`testSameLevelEarliestWins`、`testPicksOnlyStillRinging`（只剩一個 → 回它）、`testEmptyIsNil`。
  - `testNightChartParsesSilent`：CSV 一列 event `silent:cpapMaskOff` → alarms 一筆 silent=true。
  - `testUploadReadyByMethod`：folder+folderName "紀錄"+enabled → true；folder 空名 → false；appsScript 照舊。
  - CpapMachinesTests：`testAlarmsNotExclusive`（兩台都 setAlarms true → alarmMachines.count 2）；`testLegacyMachineDecodes`（無聲音欄位 → `alarm(defaults:)` 用設定的聲音）；`testMachineSoundsOverride`；刪除依賴 `effective`／互斥的舊測試。
- [ ] **Step 2: 跑 core CI 確認紅**：`scripts/ci.sh core` → 編譯失敗（找不到 SourceAlarm 等）。
- [ ] **Step 3: 實作上列介面。** MonitorSession.apply：muted 的 raised/recovered 用 `log.append(event:at:muted:true)`，不產生 notify/chime/聲音，repeated 忽略；refresh 時 ringing 濾掉 muted；ringingSince 在 raised/repeated（非 muted）記 t，不在 ringing 的刪除。
- [ ] **Step 4: 跑 core CI 綠**（全部 core 測試通過）。
- [ ] **Step 5: Commit**（測試與實作可分兩個 commit：紅、綠）。

### Task 2: App — 每台一個 session、混音、來源名稱、開始前檢查

**Files:** Modify `SleepGuard/App/AppModel.swift`、`Ports.swift`、`Services/AlarmPlayer.swift`、`Services/DeviceChecks.swift`、`App/AppEnvironment.swift`、`App/FakeDevices.swift`、`Views/MonitorView.swift`；Test `SleepGuardUITests/SleepGuardUITests.swift`

**Interfaces:**
- Consumes：Task 1 全部。
- Produces：`AlarmOutput.startAlarm(_ level: AlarmLevel, sound: AlarmSound)`（取代 setSounds＋startAlarm(level)）；`AppModel.cpapRows: [CpapRow]`（含所有已配對機器，`CpapRow.recordOnly: Bool`）；`AppModel.ringingTitles: [String]`（警報畫面用，含來源前綴）；`final class CpapRun { machine, source, session }`。
- UI 測試參數：`-cpap`（兒子，響警報）、`-cpapExtra`（Kevin，只記錄）、`-cpapExtraAlarms`（Kevin 也響警報）、`-cpapExtraLost`（Kevin 那台假呼吸器不送資料）、`-ringRecordOnly`。

- [ ] **Step 1: 寫失敗 UI 測試**
  - `testRingRecordOnlyNeverAlarms`：`-ringRecordOnly`、情境 lowSpO2 → 監控頁有血氧讀值；等過觸發時間，`alarmBanner` 不出現。
  - `testOtherMachineAlarmsWhileOneLost`：`-cpap -cpapExtra -cpapExtraAlarms -cpapExtraLost`、情境 cpapMaskOff（兒子那台拔面罩）→ 警報畫面出現含「兒子：」的標題。
  - `testRecordOnlyMachinesNeverAlarm`／`testRecordOnlyMachineShowsRowAlarmMachineStillAlarms` 改為新的列：兒子那列也在 `cpapRow`（不再有單一 cpapStatusText 列）。
- [ ] **Step 2: 跑 `scripts/ci.sh ios` 確認新測試因正確原因失敗。**
- [ ] **Step 3: 實作。** 主 session 用 `settings.mainSession` + `mainMuted(anyAlarmOn:)`；每台機器 `CpapRun`，session 用 `settings.cpapSession`、`machine.mutedKinds`、label＝machine.name。所有事件後呼叫 `reconcileSound()`：蒐集各 session `snapshot.ringing`×`ringingSince` → `RingingAlarm`（sound＝該來源 `SourceAlarm.sound(for: kind.level)`）→ `AlarmMixer.pick` → 與目前播放相同就不動、不同就 `startAlarm`、nil 就 `stopAlarm`。session 的 start/stop sound 動作不再直接執行。`acknowledge` 確認全部 session。saveLog：主檔＝主 session；每台有資料才存附檔；上傳名單＝主檔（上傳總開關）＋upload 勾選的附檔。開始前檢查：已配對但無配對資料的機器——響警報的 ok:false、只記錄的 ok:nil；`anyAlarmOn==false` → 「今晚不會響任何警報」ok:nil。
- [ ] **Step 4: iOS CI 綠。**
- [ ] **Step 5: Commit。**

### Task 3: App — 裝置管理畫面

**Files:** Create `SleepGuard/Views/DeviceViews.swift`（RingDeviceView、PlugDeviceView、SoundPickers 共用元件）、`SleepGuard/Views/CpapMachineView.swift`；Modify `CpapSetupView.swift`（清單＋新增）、`SettingsView.swift`（最上方「裝置」區，移除全域聲音選單）、`NightChartView.swift`（分頁名稱規則、silent 標記灰色）；Test UI 測試。

**Interfaces:** Consumes Task 1 `SourceAlarm`、`CpapMachines.setSounds`；Task 2 `AppModel.cpapRows`。識別碼：`deviceRing`、`devicePlug`、`deviceCpap`、`cpapMachineRow`、`cpapAddButton`、`machineAlarmToggle`、`machineUrgentSound`、`ringAlarmToggle`、`plugAlarmToggle`。

- [ ] **Step 1: 寫失敗 UI 測試**
  - `testDevicesSectionListsAll`：`-cpap -cpapExtra` → 設定頁看到 deviceRing、devicePlug、deviceCpap（標籤含「2/3」）。
  - `testMachineDetailTogglesAlarm`：進呼吸器 → 點 Kevin 那台 → 打開 machineAlarmToggle → 返回清單該列顯示「響警報」。
  - `testRingAlarmToggleInDevicePage`：進戒指頁關掉 ringAlarmToggle → 重開 App（不重設）仍為關。
  - `testAlarmSoundChoicePersists` 改到戒指頁的聲音選單。
  - `testNightSwitchesPerson` 分頁改為「血氧／插座」「兒子」「Kevin」。
- [ ] **Step 2: iOS CI 紅。**
- [ ] **Step 3: 實作。** 新增頁說明找不到機器的原因（正被 myAir 或別支手機連著／不在配對模式／太遠）。分頁名稱：附檔 tag 對應目前清單名稱 → summary.machineName → 「呼吸器 <tag>」；主檔有呼吸器數值→「主紀錄」，否則「血氧／插座」。
- [ ] **Step 4: iOS CI 綠。**
- [ ] **Step 5: Commit。**

### Task 4: Google Drive 資料夾寫入

**Files:** Create `SleepGuard/Services/FolderWriter.swift`；Modify `Ports.swift`（`NightFolderWriting`）、`Stores.swift`（UploadStore 存 method、folderName；書籤存 UserDefaults `uploadFolderBookmark`）、`AppModel.swift`（依 method 分流）、`UploadSettingsView.swift`、`AppEnvironment.swift`、`FakeDevices.swift`、`appsscript/README.md`；Test UI 測試。

**Interfaces:**
- `protocol NightFolderWriting { func choose(_ url: URL) -> Result<String, UploadFailure>`（回資料夾名稱）`; func write(name: String, csv: String) async -> UploadReply; func writeTest() async -> UploadReply }`
- `FolderWriter`：書籤解析（stale→重建）、`startAccessingSecurityScopedResource`、`NSFileCoordinator(writingItemAt:options:.forReplacing)` 寫 `<name>.csv`；解析失敗→`.failed("請重新選擇資料夾")`；寫入錯誤→`.failed("寫入失敗：<原因>")`；寫入包 background task。
- UploadStore.load：沒有 method 鍵時，有網址→appsScript，否則 folder。
- UI 測試參數：`-uploadFolderReady`（假寫入器、folderName「紀錄」）、`-uploadFolderBroken`（假寫入器一律回請重新選擇）。

- [ ] **Step 1: 寫失敗 UI 測試**
  - `testFolderUploadWritesNight`：`-uploadFolderReady`，跑一晚後停止 → 設定 → 上傳頁 `uploadStatus` 含「成功」，且顯示資料夾「紀錄」。
  - `testFolderFailureShowsReason`：`-uploadFolderBroken`，停止後 → `uploadStatus` 含「請重新選擇資料夾」；過程中警報照常（同情境 testLowSpO2 會響）。
  - `testFolderTestButton`：`-uploadFolderReady`，按「寫入測試檔」→ 狀態「寫入成功」。
  - 既有 `testUploadSettingsAndUploadOnStop` 改為先選「Apps Script（進階）」方式。
- [ ] **Step 2: iOS CI 紅。**
- [ ] **Step 3: 實作**（`.fileImporter(allowedContentTypes: [.folder])`；畫面寫清楚前提：iPhone 已裝並登入 Google Drive App、檔案 App 開啟 Google Drive 位置；README 加資料夾方式）。
- [ ] **Step 4: iOS CI 綠；`node --test tests/gs/upload.test.js` 仍 10/10。**
- [ ] **Step 5: Commit。**

### Task 5: 最終審查、修正、安裝檔
- [ ] 最強模型子代理唯讀整體審查（附 Review Focus 與 Rulings）。
- [ ] Critical／Important：先寫失敗測試再修；Minor 記入 progress。
- [ ] `scripts/ci.sh ios` 綠 → `python scripts/download_ipa.py <run>` → `dist/SleepGuard-v<N>.ipa`。
- [ ] progress.md 標 DONE、記憶更新。
