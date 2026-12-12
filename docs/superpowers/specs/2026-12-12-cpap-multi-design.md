# 三台呼吸器分開紀錄 設計（2026-12-12）

## 目的
家裡三台 AirCurve 11（兒子、Kevin、太太）。【Kevin 決定】只有兒子那台需要警報，Kevin 與太太的只記錄；三人的紀錄要分開。同一支手機（兒子房間）一次連三台。先用 Kevin 那台實測，沒問題再加太太與兒子。

前提：v48 的單台呼吸器藍牙（As11Link 握手、CpapDetector、三種警報、紀錄圖表）已完成；2026-12-12 電腦實測 Kevin 那台（791518）：單位與 App 假設一致，拔面罩 4～6 秒機器自動停（SmartStop），之後壓力 0.1～0.2、其他欄位空白但串流持續。

## 目標／非目標
- 目標：呼吸器清單（最多 3 台）、每台各自配對與命名、每台勾選「警報」與「上傳」、監控時三台同時連線、每台每晚各一個 CSV、紀錄頁可切換看誰。
- 非目標：AHI 讀取（另案，等真機測試 SubscribeEvent）；多支手機分工；改警報規則。
- 反目標：只記錄的機器斷線或數值異常，絕不能響警報或干擾兒子的警報。

## 設計
### 呼吸器清單（Core `CpapMachines`，App 存 UserDefaults JSON）
- `CpapMachine { id（藍牙識別碼 UUID 字串）, name（使用者取名）, bleName（ResMed 791518）, alarms, upload }`。
- 新增配對成功時加入；名稱預設為藍牙名稱，可改。同一台重新配對只更新、不重複。
- 【Claude 判斷】警報機器最多一台：勾選某台警報時，其他台自動取消（MonitorSession 只有一套呼吸器警報）。第一台加入時預設警報開、上傳開；之後加入的預設警報關、上傳關（太太與 Kevin 的健康資料上不上雲由 Kevin 決定）。
- 最多 3 台；刪除只清手機上的配對資料，不對機器送指令。
- 配對金鑰存 Keychain（service `sleepguard.cpap`，account `<id>.clientId`／`<id>.key`）。v48 的單台配對資料（account `clientId`／`key` 與 UserDefaults `cpapPeripheralID`）開 App 時自動轉成清單第一台（警報開）。

### 監控
- 「呼吸器藍牙」總開關（既有 `cpapEnabled`）開啟時，開始監控就連所有已配對的機器。
- 警報機器的數值照舊進 MonitorSession（同一個夜間檔，含血氧與插座）。
- 只記錄的機器：各自一個 NightLog（只有呼吸器列），跟主檔同時建立、同時每 5 分鐘存檔、停止時一起結束；不進 MonitorSession。
- 【Claude 判斷】沒有勾選警報的機器時，MonitorSession 的呼吸器警報（含斷線、未開始送氣用呼吸器判斷）視同關閉（Core `CpapMachines.effective(settings)`）。
- 監控頁：警報機器維持「呼吸器藍牙」一列；只記錄的每台一列「<名稱>：送氣中／待機／未連線」，只顯示、不警報。

### 檔案與上傳
- 主檔名不變 `yyyyMMdd-HHmm`；只記錄的機器 `yyyyMMdd-HHmm-<tag>`，tag 取藍牙名稱裡的數字（791518），沒有數字用識別碼前 8 碼小寫英數（Core `CpapMachine.tag`）。檔名只用 ASCII，Drive 上也好辨認。
- 紀錄列表只列主檔；進入某晚後，上方切換「<警報機器名稱或「血氧」> ｜ Kevin ｜ 太太」（同一開頭的附檔）。附檔也有 .json 摘要。刪舊紀錄時附檔一起刪。
- 上傳：主檔照舊；附檔只有該機器「上傳」開啟才傳。Apps Script 檔名規則放寬為 `^\d{8}-\d{4}(-[0-9a-z]{1,12})?\.csv$`（Kevin 尚未部署，直接改範本）。

## 介面（給計畫用）
- Core：`CpapMachine`、`CpapMachines`（`upsert(id:bleName:)`、`setAlarms(_:on:)`、`setUpload`、`rename`、`remove`、`alarmMachine`、`recordOnly`、`effective(_ settings:)`、`maxCount = 3`）、`NightFileName`（`extra(base:tag:)`、`isExtra`、`base(of:)`）。
- App：`CpapPairingStore`（多台）、`CpapClient(store:mode:)` 的 mode 帶 machine id、`AppEnvironment.makeCpap: (CpapMachine) -> CpapSource`、`LogStore.extras(of:)`、`CpapMachinesView`（取代 CpapSetupView）、紀錄頁切換。

## 留給實作
畫面排版、文字細節、UI 測試假資料內容。
