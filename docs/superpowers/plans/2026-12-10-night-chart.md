# 夜間紀錄圖表 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 紀錄分頁點某一晚 → 詳細頁顯示整晚血氧曲線、90／85 門檻線、警報時間點、底部送氣色帶。

**Architecture:** Core 新增純函式 `NightChart.parse(csv:settings:)`（Linux CI 可測），把 NightLog CSV 解析成降採樣血氧點、送氣區段、警報標記；App 新增 `NightChartView` 用 Swift Charts 畫，`HistoryView` 加導覽。UI 測試用 `-seedNight` 寫入一晚假資料。

**Tech Stack:** Swift 6、XCTest、SwiftUI、Swift Charts（iOS 18）、XcodeGen（project.yml）、GitHub Actions（`scripts/ci.sh core|ios`）。

**Spec:** `docs/superpowers/specs/2026-12-10-night-chart-design.md`

## Global Constraints
- 不改 NightLog 寫檔格式與 MonitorSession 記錄邏輯。
- Core 不用 Foundation 日期格式器（Linux／iOS 結果一致）。
- 有效血氧＝`RingReading.isWorn && spo2Valid`（state 1/3、50…100）。
- 降採樣 30 秒一桶取最低值；送氣 ≥ `runWatts`、停止 < `stopWatts`、中間沿用前一狀態（初始停止）；watts 間隔 > 30 秒＝無資料。
- 警報只取 `raised:`，過濾 `level == .reminder`；urgent 紅、warning 橘。
- 本機沒有 Swift：所有紅／綠燈都用 `scripts/ci.sh core`（Linux）或 `scripts/ci.sh ios`（macOS）驗證。
- 公開 repo：假資料不得含個資。

## Review Focus
1. 只有表頭或空字串的 CSV（監控剛開始就停）→ 空圖表、不當機，畫面顯示「這晚沒有血氧資料」。→ Task 1 `testEmptyCsv`
2. CSV 檔不見（被保留天數清掉、或 json 在 csv 不在）→ 詳細頁顯示「無法讀取這晚的紀錄」。→ Task 3 view 分支（UI 不另測，審查時看）
3. 截斷或欄位不足的行、時間無法解析的行 → 略過，其他照畫。→ Task 1 `testSkipsBrokenLines`
4. 負時區或非 +08:00 時區 → 換算正確 epoch。→ Task 1 `testParseIsoRoundTrip`
5. 第一筆耗電落在 5～10 W 中間 → 視為停止，之後升到 ≥10 W 才變送氣。→ Task 2 `testTherapyHysteresis`

---

### Task 1: Core — 時間解析與血氧降採樣

**Files:**
- Modify: `Packages/SleepGuardCore/Sources/SleepGuardCore/Log/NightLog.swift`（加 `parseISO`）
- Create: `Packages/SleepGuardCore/Sources/SleepGuardCore/Log/NightChart.swift`
- Test: `Packages/SleepGuardCore/Tests/SleepGuardCoreTests/NightChartTests.swift`

**Interfaces:**
- Produces:
  - `NightLog.parseISO(_ s: Substring) -> Double?`（`isoString` 的反函式，`yyyy-MM-ddTHH:mm:ss±hh:mm`）
  - ```swift
    public struct NightChart: Equatable, Sendable {
        public struct SpO2Point: Equatable, Sendable { public let time: Double; public let spo2: Int; public let segment: Int }
        public enum Therapy: String, Equatable, Sendable { case running, stopped, noData }
        public struct TherapySpan: Equatable, Sendable { public let start: Double; public let end: Double; public let state: Therapy }
        public struct AlarmMark: Equatable, Sendable { public let time: Double; public let kind: AlarmKind }
        public let start: Double?     // 第一筆可解析行的時間
        public let end: Double?       // 最後一筆
        public let spo2: [SpO2Point]
        public let therapy: [TherapySpan]   // Task 2 前先回傳 []
        public let alarms: [AlarmMark]      // Task 2 前先回傳 []
        public static func parse(csv: String, settings: AlarmSettings, bucketSeconds: Double = 30, wattsGapSeconds: Double = 30) -> NightChart
    }
    ```
  - 所有 init 為 public memberwise（測試要直接建構期望值）。

- [ ] **Step 1: 寫失敗測試** `NightChartTests.swift`（輔助：用 `NightLog` 的 append 產 CSV，`start=1_765_000_000`、tz 28800）
  - `testParseIsoRoundTrip`：對 `0`、`1733300000`、`1735689599` 以 tz `28800`、`-18000`、`0`，`NightLog.parseISO(Substring(NightLog.isoString(t, tzOffsetSeconds: tz))) == t`；`parseISO("garbage") == nil`；`parseISO("2026-12-10T23:00:00") == nil`（缺時區）。
  - `testEmptyCsv`：`parse(csv: "")` 與只有表頭 → `spo2 == []`、`therapy == []`、`alarms == []`、`start == nil`。
  - `testBucketsTakeMinimum`：t=s+0…59 每秒讀值 97，但 s+12 為 86、s+40 為 91 → `spo2 == [SpO2Point(time: s, spo2: 86, segment: 0), SpO2Point(time: s+30, spo2: 91, segment: 0)]`。
  - `testInvalidAndGapsBreakLine`：s+0…29 值 95；s+30…89 state 0（沒戴）值 60；s+90…119 值 0（無效）；s+120…149 值 93 → 兩點，`segment` 分別 0 與 1（中間缺桶）。
  - `testSkipsBrokenLines`：合法 CSV 中間插入 `"oops"`、`"2026-13-xx,95,80,1,1,,"`、少欄位的 `"1970-01-01T08:00:05+08:00,95"` → 結果與未插入時相同。
- [ ] **Step 2:** `scripts/ci.sh core` → 預期 FAIL：`NightChart`、`parseISO` 未定義（編譯錯）。
- [ ] **Step 3: 實作** `parseISO`（days_from_civil，Hinnant 演算法；欄位用固定位置切，長度必須 25，任何非數字回 nil）與 `NightChart.parse` 的血氧部分。
  - 每行 `split(separator: ",", omittingEmptySubsequences: false)`，不足 7 欄或時間解析失敗就略過。
  - spo2 與 state 欄皆有值時組成 `RingReading`，有效才進桶。桶索引 `Int((t - start) / bucketSeconds)`，點時間 `start + idx * bucketSeconds`；與前一點索引差 > 1 → `segment += 1`。
- [ ] **Step 4:** `scripts/ci.sh core` → 預期全綠（既有 94 + 新 5）。
- [ ] **Step 5: Commit** `feat(core): NightChart parses night CSV into downsampled SpO2 points`（含 test，訊息末行署名）。

### Task 2: Core — 送氣區段與警報標記

**Files:**
- Modify: `Packages/SleepGuardCore/Sources/SleepGuardCore/Log/NightChart.swift`
- Modify: `Packages/SleepGuardCore/Sources/SleepGuardFakes/`（新增 `FakeNight.swift`）
- Test: `Packages/SleepGuardCore/Tests/SleepGuardCoreTests/NightChartTests.swift`

**Interfaces:**
- Consumes: Task 1 的 `NightChart`。
- Produces: `NightChart.therapy`、`NightChart.alarms` 填值；`public enum FakeNight { public static func make(startedAt: Double) -> NightLog }`（UI 測試種資料用，Task 3 使用）。

- [ ] **Step 1: 寫失敗測試**
  - `testTherapySpans`：watts 在 s+0,5,10 為 15；s+15,20 為 3；s+25 為 15 → `[TherapySpan(s, s+15, .running), TherapySpan(s+15, s+25, .stopped)]`（最後一筆不產生區段；同狀態相鄰合併；區段為 `[t_i, t_{i+1}]` 用 t_i 的判定狀態）。
  - `testTherapyHysteresis`：7,7,15,7,3,7 W 每 5 秒 → stopped(s..s+10)、running(s+10..s+20)、stopped(s+20..s+25)。
  - `testTherapyGapIsNoData`：s+0 為 15、s+5 為 15、s+100 為 15、s+105 為 15 → running(s..s+5)、noData(s+5..s+100)、running(s+100..s+105)。
  - `testAlarmsOnlyRaisedNonReminder`：events `raised(.spo2Crit,"SpO2 84%")`@s+10、`repeated(.spo2Crit)`@s+20、`recovered(.spo2Crit)`@s+30、`raised(.therapyStop,"")`@s+40、`raised(.phoneBattery,"")`@s+50、note `acknowledged`@s+60、`raised:unknownKind` 手寫行 → `alarms == [AlarmMark(s+10, .spo2Crit), AlarmMark(s+40, .therapyStop)]`。
  - `testFakeNightHasDipStopAndAlarms`：`parse(FakeNight.make(startedAt: s).csv())` → `spo2.map(\.spo2).min()! <= 85`、therapy 含 `.running` 與 `.stopped`、alarms 含 `.spo2Crit`。
- [ ] **Step 2:** `scripts/ci.sh core` → 預期 FAIL（therapy／alarms 為空、FakeNight 未定義）。
- [ ] **Step 3: 實作**
  - 送氣：依時間排序 watts 樣本，狀態初始 stopped；逐筆更新後，與下一筆間隔 > `wattsGapSeconds` 產生 `.noData`，否則用當筆狀態；相鄰同狀態合併。
  - 警報：event 以 `raised:` 開頭，取到第一個空白前為 kind，`AlarmKind(rawValue:)` 失敗或 `.level == .reminder` 略過。
  - `FakeNight.make`：2 小時、每秒讀值（基準 96±1，第 45～47 分鐘降到 84）；每 5 秒 watts（平時 18 W、第 46～50 分鐘 3 W）；在下探處 append `raised(.spo2Crit)`、停電處 `raised(.therapyStop)`、之後 `recovered`。純計算，不含個資。
- [ ] **Step 4:** `scripts/ci.sh core` → 全綠。
- [ ] **Step 5: Commit** `feat(core): therapy spans and alarm marks for night chart; FakeNight`。

### Task 3: App — 圖表詳細頁、導覽與 UI 測試

**Files:**
- Create: `SleepGuard/Views/NightChartView.swift`
- Modify: `SleepGuard/Views/SettingsView.swift`（`HistoryView`）
- Modify: `SleepGuard/App/AppEnvironment.swift`（`-seedNight`）
- Test: `SleepGuardUITests/SleepGuardUITests.swift`

**Interfaces:**
- Consumes: `NightChart.parse`、`FakeNight.make`、`LogStore.save(_:endedAt:retention:)`、`LogStore.csvURL(_:)`、`HistoryView.title(_:)`。
- Produces: `struct NightChartView: View { let summary: LogStore.Summary; let csvURL: URL; let settings: AlarmSettings }`。
- Accessibility identifiers：清單列 `nightRow`；圖表 `nightChart`；警報清單列 `alarmRow`；錯誤／空狀態文字 `nightChartMessage`。

- [ ] **Step 1: 寫失敗 UI 測試** `testHistoryShowsNightChart`：`launch("normal", extra: ["-seedNight"])` → 點 tab「紀錄」→ `app.buttons["nightRow"].firstMatch` 等 20 秒存在後點 → `el(app,"nightChart")` 存在（20 秒）→ `el(app,"alarmRow")` 的 label 含「血氧過低」。
- [ ] **Step 2: 加 `-seedNight`**（uitest 分支）：建 logStore 後 `if arguments.contains("-seedNight")`，以 `now - 3h` 為起點 `FakeNight.make` 存檔（`endedAt: start + 7200`, `retention: 14`）。這一步不含畫面，所以 UI 測試會因找不到 `nightRow` 失敗。
- [ ] **Step 3:** `scripts/ci.sh ios` → 預期新測試 FAIL 在 `nightRow` 不存在，其他 5 項 PASS。
- [ ] **Step 4: 實作**
  - `HistoryView`：每列包 `NavigationLink { NightChartView(...) }`，識別碼 `nightRow`；列內 ShareLink 加 `.buttonStyle(.borderless)` 避免觸發導覽。
  - `NightChartView`：`.task` 背景讀檔（`String(contentsOf:encoding:.utf8)`），失敗 →「無法讀取這晚的紀錄」；`spo2` 空 →「這晚沒有血氧資料」（皆 `nightChartMessage`）。
  - 上方摘要：`HistoryView.title`、時長、最低血氧、警報次數。
  - 主圖（高約 260）：`LineMark(x: Date, y: spo2, series: segment)`；`RuleMark(y: spo2Low)` 黃虛線、`RuleMark(y: spo2Crit)` 紅線；警報 `RuleMark(x:)` urgent 紅／warning 橘；y 軸 `domain: max(50, 最低-5)...100`；`chartXSelection` 顯示時間／血氧／送氣狀態。識別碼 `nightChart`。
  - 送氣色帶（同 x 範圍、高約 24）：`RectangleMark(xStart:xEnd:)`，running 綠、stopped 灰、noData 透明＋圖例。
  - 下方「警報」清單：每筆 `HH:mm 標題`（`AlarmKind.title`），識別碼 `alarmRow`；沒有就顯示「這晚沒有警報」。
  - 工具列 ShareLink 匯出 CSV。
- [ ] **Step 5:** `scripts/ci.sh ios` → Core 104、UI 6 全 PASS、0 警告。
- [ ] **Step 6: Commit** `feat: night chart detail page (SpO2, thresholds, alarms, therapy band)`。

### Task 4: 審查、ipa 與進度

- [ ] **Step 1:** 派最強模型子代理唯讀審查本次 diff（對照 spec 與 Review Focus）；Critical／Important 先寫失敗測試再修，再跑 `scripts/ci.sh ios`。
- [ ] **Step 2:** 從通過的 ios run 下載 ipa artifact，存成 `dist/SleepGuard-v15.ipa`。
- [ ] **Step 3:** 更新 `docs/superpowers/progress.md`（status DONE、current、測試數字、ipa），commit `docs: progress night chart (v15 ipa)`。
