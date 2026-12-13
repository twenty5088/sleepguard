# 呼吸器前一晚報告 Implementation Plan

**Goal:** 藍牙 Get 讀呼吸器前一晚報告，顯示在即時頁與單台設定頁。
**Spec:** docs/superpowers/specs/2026-12-13-cpap-report-design.md

## Global Constraints
- 只送白名單 RPC；報告只用 `Get`。公開 repo 測試數值用虛構值，不放 Kevin 的實際數字。

## Review Focus
1. 尚未串流就要求報告 → 不送任何封包。
2. 機器回錯誤（InvalidObject）→ 不當機、串流繼續、沒有報告。
3. 只有部分欄位 → 缺的顯示「—」；_OUD 與 _PIN 都沒有 → 視為沒有報告。
4. 沒監控時設定頁仍顯示上次報告與讀取時間。
5. 每 10 分鐘重讀，不會每 5 秒狂送。

### Task 1: Core
- Create `Cpap/CpapReport.swift`：`CpapReport{usageMinutes:Int?, ahi, apneaIndex, hypopneaIndex, obstructiveIndex, centralIndex, leak95:Double?}`（Codable）、`static keys`、`init?(result:)`、`fields:[CpapLiveField]`（ids usage, ahi, apneaHypopnea, obstructiveCentral, leak95）、`static readText(readAt:now:)`。
- Modify `As11Link`：`Output.report`、`requestReport() -> Output`（只有 streaming 才送 Get）、`.get` 回應解析成報告、`.get` 錯誤忽略。
- Tests `CpapReportTests`、`As11LinkTests`（假機器回 Get）。

### Task 2: App
- `CpapSource.onReport`；`CpapClient` 串流開始讀一次、`watch()` 每 600 秒重讀；`FakeCpap` 第一筆數值時給虛構報告。
- `CpapReportStore`（UserDefaults `cpapReports`，[machineId: {report, readAt}]，測試環境 reset）。
- `AppModel.cpapReports`、`CpapReportSection` 放在 `CpapLiveView` 與 `CpapMachineView`；ids `report_<id>`、`cpapReportAge`。
- UI test `testCpapReportShown`：cpapLeak 監控 → 即時頁滑到 report_ahi 有數字 → 停止監控 → 設定頁該台仍有 report_usage。
