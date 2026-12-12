# 三台呼吸器分開紀錄 實作計畫

> 執行方式：superpowers:executing-plans（Kevin 先前指定，本人逐 task 執行、最後一次整體審查）。

**Goal:** 一支手機同時連三台 AirCurve 11，只有一台警報，每台每晚各一個紀錄檔，紀錄頁可切換。
**Architecture:** Core 加純值型別 `CpapMachines`／`NightFileName`（Linux 可測）；App 的配對儲存改多台、每台一個 CpapClient；警報機器走既有 MonitorSession，其餘各自 NightLog。
**Tech Stack:** Swift 6、SwiftUI、CoreBluetooth、SwiftPM（swift-crypto）、Node test（Apps Script）。
**Spec:** docs/superpowers/specs/2026-12-12-cpap-multi-design.md

## Global Constraints
- 只送既有白名單內的讀取類指令；配對金鑰只存 Keychain（AfterFirstUnlockThisDeviceOnly），不進紀錄、不上傳。
- 檔名只用 ASCII：主檔 `yyyyMMdd-HHmm`，附檔 `yyyyMMdd-HHmm-<tag>`，tag 為 `[0-9a-z]{1,12}`。
- 最多 3 台；警報機器最多 1 台。
- 只記錄的機器不得產生任何警報、通知或聲音。

## Review Focus
1. 只記錄的機器斷線、資料異常：不能影響警報機器與 MonitorSession。
2. 沒有警報機器但總開關開著：不能響「呼吸器藍牙斷線」或用呼吸器判斷「未開始送氣」。
3. v48 舊配對資料轉換：轉一次、不重複、轉完舊 Keychain 項目清掉。
4. 刪舊紀錄：附檔跟著刪，列表不出現附檔。
5. 同一台重新配對：清單不重複、名稱與勾選保留。

### Task 1: Core `CpapMachines`、`NightFileName`（`Cpap/CpapMachines.swift`）
- 測試 `CpapMachinesTests`：
  - `testFirstMachineAlarmsAndUploads`：upsert 第一台 → alarms/upload true，name == bleName；第二台 → false/false。
  - `testUpsertSameIdKeepsNameAndFlags`：rename 後再 upsert 同 id（新 bleName）→ 數量不變、name 保留、bleName 更新。
  - `testAlarmIsExclusive`：setAlarms(b, on: true) → a.alarms false；alarmMachine?.id == b。
  - `testMaxThree`：第 4 台 upsert 回 false、數量 3。
  - `testRemove`、`testCodableRoundTrip`（含舊 JSON 缺 upload 欄位時預設 false）。
  - `testTag`：bleName "ResMed 791518" → "791518"；"ResMed" ＋ id "3C2EF5F7-…" → "3c2ef5f7"；超過 12 位數取末 12 位。
  - `testEffectiveSettings`：cpapEnabled 且有警報機器 → true；沒有警報機器 → false；總開關關 → false。
  - `testNightFileName`：extra("20261212-2200","791518") == "20261212-2200-791518"；isExtra 主檔 false、附檔 true；base(of: 附檔) == 主檔名。
- 介面：`public struct CpapMachine: Codable, Equatable, Identifiable, Sendable { id, name, bleName, alarms, upload; var tag: String }`；`public struct CpapMachines: Codable, Equatable, Sendable { list; static let maxCount = 3; mutating func upsert(id:bleName:) -> Bool; setAlarms(_ id:on:); setUpload(_:on:); rename(_:to:); remove(_:); var alarmMachine: CpapMachine?; var recordOnly: [CpapMachine]; func effective(_ s: AlarmSettings) -> AlarmSettings }`；`public enum NightFileName { static func extra(base:tag:) -> String; static func isExtra(_:) -> Bool; static func base(of:) -> String }`。

### Task 2: Apps Script 檔名規則（`appsscript/Code.template.gs`、`tests/gs/upload.test.js`）
- 測試：`20261212-2200-791518.csv` 接受；`20261212-2200-ABC.csv`、`20261212-2200-.csv`、`../x.csv` 拒絕。
- `NAME_RE = /^\d{8}-\d{4}(-[0-9a-z]{1,12})?\.csv$/`。

### Task 3: App 多台（Stores、CpapClient、AppEnvironment、AppModel、FakeDevices、Views、UI 測試）
- `CpapPairingStore`：machines（UserDefaults `cpapMachines` JSON）、`credentials(for:)`、`save(_:for:)`、`addPaired(id:bleName:)`、`forget(_:)`、`migrateLegacy()`。
- `CpapClient(store:mode:)`：`.monitor(device:)`／`.pair(device:)`；配對成功 `save(c, for: id)`＋`addPaired`。
- `AppEnvironment.makeCpap: (CpapMachine) -> CpapSource`；UI 測試 `-cpapMachines` 先放兩台假機器（兒子警報、Kevin 只記錄）。
- `AppModel`：開始時依 `effective` 建 session；每台一個 source；只記錄機器各一個 NightLog，存檔與上傳跟主檔同時；`cpapRows`（名稱＋狀態）。
- `LogStore`：list 排除附檔；`extras(of:)`；prune 連附檔一起刪；附檔 Summary 帶 `machineName`。
- 畫面：`CpapMachinesView`（清單、改名、警報／上傳開關、忘記、新增→既有配對流程）；監控頁只記錄機器各一列；紀錄頁切換人。
- UI 測試：`testRecordOnlyMachineShowsRowAndNoAlarm`（兩台假機器，Kevin 列顯示「送氣中」；cpapLeak 情境只出現一個警報且標題不含 Kevin）、`testNightSwitchesPerson`（seed 主檔＋附檔，切到 Kevin 看到 cpapCharts）。
- 既有 UI 測試全數維持通過。
