# SleepGuard 進度斷點

- status: WAITING_KEVIN
- last_active: 2026-12-13T22:48:54+08:00
- current: 電腦端安裝完成（祕密 Gist、hub_setup 已設、防火牆 8765 LocalSubnet、看門狗 n8n-keepalive.ps1 會補開 start_hub.ps1，實測補開成功）；兩台 worker 串流中、區網與外網 ping/state 200、Gist 加密 200。hub_setup 密碼下限改 8 字（Kevin 要求）。等 Kevin 手機 v82 實測（家裡 Wi-Fi、行動網路）與整夜測試。
- plan: docs/superpowers/plans/2026-12-13-pc-hub.md
- spec: docs/superpowers/specs/2026-12-13-pc-hub-design.md
- 前一案（三台呼吸器分開紀錄）：DONE，ios #53，plan 2026-12-12-cpap-multi.md
- 前前一案（呼吸器藍牙單台）：DONE，ios #48，plan 2026-12-12-cpap-ble.md

## 本案（per-source-alarms）紀錄
- Pre-flight: Task 2/3/4 皆吃 Task 1 介面；Task 3 吃 Task 2 的 cpapRows；無衝突。
- Ruling: 主檔不再含呼吸器，故主檔上傳只看上傳總開關（設計「主檔上傳開關保留」即總開關）— 主檔只剩血氧＋插座，沒有獨立開關的需要 — 若 Kevin 想只傳呼吸器不傳血氧，要再加開關。
- Task 1: Ruling: 既有 DriveUploadTests 改為明確指定 method .appsScript — 設計把預設改成資料夾，舊測試測的是 Apps Script 規則 — 無。
- Task 1: Ruling: acknowledgeAll 只在有「會響」的警報時才動作 — 只記錄的警報確認後不該送停止聲音／寫 acknowledged — 若只記錄的也要記確認時間，紀錄少一列。
- Task 1: complete（commits fb788f1..1e29f44；core CI → 204/204）

## 完成紀錄
- Task 1: complete（smoke 1）
- Task 2: complete（OxyII 12）
- Task 3: complete（KLAP 8，向量與 python-kasa 逐位元組一致）
- Task 4: complete（Tapo 8，含 authFailed）
- Task 5: complete（Settings 4、TherapyDetector 6）
- Task 6: complete（AlarmEngine 24）
- Task 7: complete（MonitorSession 10、NightLog 4；Core 共 78）
  - Ruling: Fakes 介面改為 `FakeStep{time,input}` 陣列＋`FakeScenario.duration`/`named(_:)`，比計畫的 tuple 陣列好用於 UI 測試模式。
  - Ruling: MonitorSnapshot 多了 startedAt、wattsAt；MonitorSession 多了 update(settings:)，NightLog 多了 append(note:)。
- Task 8-12: implemented（App 外殼、RingClient、TapoClient、警報音／看門狗／檢查清單、設定／紀錄／校準畫面）。UI 測試 4 項；紅燈已確認（stub app 4/4 fail）。
  - Ruling: 不做 CoreBluetooth 狀態還原（監控狀態無法跨 App 重啟還原，改靠看門狗通知）。
  - Ruling: 警報音與無聲保活合併在 AlarmPlayer（同一個 AVAudioSession，.playback＋.mixWithOthers）。
- Task 13: complete（圖示、PhysicalDeviceTestPlan.md 16 項）
- Task 14: complete。Opus 唯讀審查 1 Critical／3 Important／5 Minor：
  - C1（偶發無效讀值使血氧計時歸零）先寫失敗測試再修。
  - I1 輪詢暴增、I2 保活心跳、I3 未設定插座不警報，以及 M2–M5 都已修正。
  - M1（藍牙狀態還原、背景掃描）不做，理由見 Task 8 的 Ruling。
  - 最終結果：ios run #7 通過；Core 80/80、UI 4/4、0 警告；ipa 為 dist/SleepGuard-v7.ipa。

## 夜間紀錄圖表（2026-12-10）
- spec: docs/superpowers/specs/2026-12-12-cpap-ble-design.md
- Task 1–3 complete（Core 94→104、UI 5→6）；Opus 審查 0 Critical／4 Important／7 Minor，4 項 Important 皆先寫失敗測試再修（色帶對齊為結構性修正，無像素測試）。
- 最終：ios run #26 通過；Core 108/108、UI 7/7、0 警告；ipa 為 dist/SleepGuard-v26.ipa（檔名＝CI run 編號）。
- 延後的小問題：標題「警報 N 次」含電量提醒、時間格式器重建、拖曳時整張圖重繪、背景解析不隨離頁取消、解析可再省記憶體、缺 +05:30 時區與檔案遺失的測試。

## 呼吸器藍牙即時讀取（2026-12-12）
- Kevin 指示「趁 token 重置前盡量完成大部分 App 程式，藍牙連線等重置後再測」：設計文件與計畫照寫，但未等核准就動工（依 Kevin 指示）。
- Core：BigUInt／Montgomery、SRP-6a、FIG 封包、AES-CBC、白名單 RPC、StreamData 解析、CpapDetector、3 種新警報、CSV 加 5 欄、圖表漏氣／呼吸頻率、每晚摘要、As11Link 握手（含模擬呼吸器測試）。Core 125→173 全綠、0 警告。
  - Ruling: 測試分兩批紅燈（協定＋判斷一批、握手一批），不逐 task 紅燈，以節省 CI 次數。
  - Ruling: 配對碼是送出 StartKeyExchange 後才顯示在機器螢幕，As11Link 加 awaitingPasskey 階段與 submitPasskey()。
  - Ruling: 數值單位（漏氣 L/s、潮氣量 L）未經真機確認，暫依 SD 卡 EDF；門檻可在設定調整。
- App：CpapClient（CoreBluetooth、切段寫入、握手逾時重連、配對失效不重連）、CpapScanner、CpapSetupView、CpapPairingStore（Keychain sleepguard.cpap）、監控頁「呼吸器藍牙」列、設定門檻、紀錄頁摘要與圖表、UI 測試 cpapLeak／seedNight cpap。
- 最終審查（Opus 子代理，唯讀）：1 Critical＋5 Important 全數修正（d0739b4）：送氣中完全沒資料 2×停止秒數算停止治療（緊急）；漏氣恢復需低於門檻 8 成 10 秒；資料中斷 >10 秒計時重來；配對要等 StartStream 加密回應解開才儲存；連線失敗指數退避、藍牙綁定被移除改要求重新配對；驗證錯誤連續 3 次才封鎖；極端數值當無值。
  - Ruling: 審查修正的測試與實作同一次提交，沒有先看紅燈——當時 iOS CI 佔用中、為省一次 CI；成本：測試若本來就會通過無法察覺（各測試都斷言修正前不會出現的新行為，風險低）。
  - Ruling: 配對模式加上 40 秒卡住檢查（等配對碼時除外）、斷線即回報失敗，而非沿用 monitor 專屬。
  - Final: minor (deferred): 每筆樣本的 ageSeconds 未使用（同批都以收到時間記錄）。
  - Final: minor (deferred): 背景掃描用 withServices:nil，retrievePeripherals 找不到時鎖屏下掃不到；待真機確認機器是否廣播 FD56。
  - Final: Ruling(審查無法判斷): SRP 細節、StreamData 格式、單位、HeartBeat 是否需回覆——都只能真機驗證，已列入 Kevin 測試步驟。
- iOS CI 第一次失敗：CBUUID 靜態常數在 Swift 6 不是 Sendable → As11Gatt 加 @MainActor（a 修正）。ios #48 綠：core 179、ui 11、0 警告。

## 三台呼吸器（2026-12-12-cpap-multi）
- Ruling: Task 1、2 的紅燈一起跑（Core 在雲端、gs 在本機），省一次 CI。
Task 1: complete (core 188/188)
Task 2: complete (gs 10/10)
- Task 3: Ruling: App 層（多台配對儲存、監控、紀錄頁）沒有單元測試可跑（Keychain／CoreBluetooth／SwiftUI），以 3 個新 UI 測試驗證：只記錄的機器有自己一列且警報機器照常響、全部只記錄時漏氣不響、紀錄頁切換人。
- Task 3: Ruling: 只記錄的機器整晚沒收到資料就不建附檔（避免紀錄頁多一個空白的人）；代價：看不出「那台整晚沒連上」，只能從監控頁當下看。
- Task 3: Ruling: 刪除警報機器後不自動把警報轉給別台（Kevin 要自己勾）；開始前檢查會提示「每台都只記錄」。
- Task 3: complete（ios #51：core 188／ui 14／0 警告）
- Final: 審查（opus，唯讀）：Critical 0、Important 2、Minor 5。
- Final: fixed I1 警報那台關上傳時主檔仍上傳 — testAlarmMachineUploadOffKeepsNightLocal RED（#52，只有這項失敗、對照組通過）→ GREEN 見下一次 CI
- Final: Ruling: I2 舊版配對轉移可能弄丟（Keychain 暫時讀不到時刪了舊資料）— 修正為讀回確認或確定沒有才刪；Keychain 失敗無法在 UI 測試模擬，沒有紅燈測試 — 代價：修正若有誤只能真機發現（Kevin 手機的 v48 配對）
- Final: Ruling: M1 升為 Important（開始前檢查說「不會響警報」但整晚響斷線）並修正；DeviceChecks 在 UI 測試被 FakeChecks 取代，沒有紅燈測試 — 代價同上
- Final: minor (deferred): M2 重新配對時藍牙名稱沒數字會讓檔名代號改變，Drive 上多一個系列
- Final: minor (deferred): M3 清單已滿仍顯示配對成功（設定頁已先擋）
- Final: minor (deferred): M4 舊紀錄的主紀錄分頁用「現在」警報機器的名字
- Final: minor (deferred): M5 主檔 json 寫入失敗時附檔不會被刪
- Final: fixed I1 — testAlarmMachineUploadOffKeepsNightLocal RED(#52)→GREEN(#53)，suite core 188/188、ui 16/16
- Task 2: Ruling: 紅燈與綠燈合併成一次 iOS CI — Task 1 拿掉 alarmMachine/recordOnly/effective 後 App 本來就編不過，單獨跑紅燈只會看到同樣的編譯錯誤 — 若新測試其實寫錯，要到綠燈那次才發現。
- Task 2: Ruling: UploadStore.load() 暫時固定 method .appsScript — 資料夾方式與舊設定轉換在 Task 4 — Task 4 忘了改會讓資料夾方式讀不回來（Task 4 測試會抓到）。
- Task 2: Ruling: 紀錄頁主分頁暫用第一台警報機名稱 — 分頁命名規則在 Task 3 — 無。
- Task 2: Ruling: 主檔（血氧＋插座）一律照上傳總開關；呼吸器數值改存在各台自己的附檔 — 依 spec C — 舊版「警報那台關上傳時主檔也不上傳」的行為取消。
- Task 2: iOS CI 8b8ee43 → core 204/204、UI 17/18；唯一失敗 testAlarmMachineUploadOffKeepsNightLocal（舊規則，依上方 Ruling 改寫，綠燈隨 Task 3 一起驗）。
- Task 3+4: Ruling: 兩個任務的失敗測試合併成一次紅燈 CI（測試檔單獨 commit）— 每次 iOS CI 約 20 分鐘 — 若某任務的測試寫錯，要到綠燈那次才看得出是哪一個任務。
- Task 3+4: 紅燈 CI 1165876 → core 204/204、UI 13/24；失敗 11 個＝預期清單（DevicesSection、MachineDetail、RingAlarmToggle、AlarmSoundChoicePersists、NightSwitchesPerson、UploadSettingsAndUploadOnStop、兩個上傳紀錄、三個資料夾）。
- Task 3+4: Ruling: 兩個任務的實作合併一個 commit、一次綠燈 CI — Stores.swift 同時含兩任務的修改 — 審查時較難分辨哪段屬哪個任務。
- Task 4: Ruling: NightFolderWriting.choose 回 Result<String, FolderError>（計畫寫 UploadFailure，但專案沒有這個型別）— 只是命名 — 無。
- Task 2: Ruling: 上傳紀錄測試改用 UI 測試專用的 uploadLog（列出假上傳器收到的檔名）— 主檔照總開關上傳後，只看狀態文字分不出呼吸器附檔有沒有上傳 — 正式版不顯示。
- Task 3+4: 綠燈 CI #58 編譯失敗 2 處（Ports 重複 @MainActor、AlarmMark 要寫 NightChart.AlarmMark），已修。
- Task 3: complete (commits 8b8ee43..b780330, tests: scripts/ci.sh ios run #59 → core 204/204, UI 24/24, warnings 0)
- Task 4: complete (commits 8b8ee43..b780330, tests: CI run #59 同上；node --test tests/gs/upload.test.js → 10/10)
- Final review (Opus): Critical 0、Important 2（測試警報音 3 秒後停掉真警報聲；資料夾寫入卡住沒有時限、背景工作沒有到期處理）、Minor 5。
- Final: Ruling: 兩個 Important 的紅燈合併一次 CI；Deadline 先放「不設時限」的暫時實作，讓核心測試因為「沒有逾時」而失敗、不是編譯失敗 — 省一輪 25 分鐘 — 無。
- Final: 紅燈 CI #60 測試檔編譯錯（async 裡不能用 Thread.sleep），改 usleep 重跑。
- Final: 紅燈 CI #61 → core 205/207，失敗 2 個＝DeadlineTests 的逾時兩項（拿到 7／完成、耗時 3 秒），原因正確；UI 因 core 失敗沒跑。
- Final: Ruling: 先只修寫檔逾時（Deadline＋FolderWriter 背景時間到期處理）再跑一次，讓測試警報音的 UI 測試能親眼看到紅燈 — 安全功能不能只看程式碼就算修好 — 多一輪 CI。
- Final: fixed 資料夾寫入卡住沒有時限 — DeadlineTests（3 項）RED→GREEN（CI #61 紅 → #62 core 207/207）。
- Final: CI #62 → UI 24/25，唯一失敗 testTestSoundDoesNotSilenceCpapAlarm「警報畫面還在，聲音卻是：stop」＝正確原因。
- Final: fixed 測試警報音停掉真警報聲 — testTestSoundDoesNotSilenceCpapAlarm RED→GREEN（CI #62 紅 → #63 綠）。
- Final: minor (deferred): 從沒連上的只記錄呼吸器仍會產生只有事件的附檔（與先前 Ruling「沒有資料列就不產生附檔」不一致）。
- Final: minor (deferred): 監控中改「響警報／只記錄」要下次開始才生效，但聲音選擇立刻生效、設定頁文字也立刻變。
- Final: minor (deferred): v53 關掉呼吸器藍牙的使用者升級後會被強制監控，連不到時整晚跳斷線警告。
- Final: minor (deferred): 資料夾失效後設定頁仍顯示舊資料夾名稱，只有上傳頁狀態列提示重新選擇。
- Final: minor (deferred): 一台斷線的 UI 測試沒檢查播的是哪一台的聲音；混音只在核心層測。
- Task 5: complete (CI #63 → core 207/207、UI 25/25、warnings 0；IPA dist/SleepGuard-v63.ipa 2,971,055 bytes)

## 呼吸器即時數據頁（2026-12-13，plan docs/superpowers/plans/2026-12-13-cpap-live.md）
- Ruling: 核心與 UI 的紅燈合併一次 CI；核心型別先放空的暫時實作，讓核心測試因數值錯而失敗、不是編譯失敗 — 省一輪 — 無。
- 紅燈 core CI #79 → 211 個跑、23 個斷言失敗，全在 CpapLiveTests 4 項（拿到空陣列／空字串）＝原因正確。
- Ruling: 核心綠＋UI 紅一輪、UI 綠一輪（核心失敗時 UI 不會跑）— 安全起見每個新測試都要親眼看到紅燈 — 多一輪 CI。
- UI 紅燈 CI #65 → core 211/211、UI 24/26；失敗 testCpapLivePage（找不到 cpapLivePage）、testFolderTestButton（找不到「雲端資料夾（OneDrive 等）」）＝原因正確。
- 綠燈 CI #66 → core 211/211、UI 25/26；testCpapLivePage 只差 cpapLiveChart（List 裡 .contain 的識別碼被吃掉），改 .combine 重跑。
- 綠燈 CI #67 仍缺 cpapLiveChart：判斷是 List 只產生畫面內的列（圖表與設定入口在下方），測試加 swipeUntil 往上滑。Ruling: 改測試而非改版面 — 實機使用者本來就會往下滑 — 若原因不是這個，下一輪會再失敗。
- 證實：CI #67 xcresult 的畫面樹只有可見的 Cell（y=151 起），折線圖段落不在樹裡＝List 延遲產生；swipeUntil 修法對症。
- 綠燈 CI #68 → core 211/211、UI 26/26、warnings 0 → dist/SleepGuard-v68.ipa（3,004,171 bytes）。審查：改動小，作者自查 Review Focus 5 項（未派最強模型審查）。

## 呼吸器前一晚報告（2026-12-13）
- Kevin：「是1.3，開始做進App」。spec docs/superpowers/specs/2026-12-13-cpap-report-design.md；plan docs/superpowers/plans/2026-12-13-cpap-report.md。
- Ruling: 不在 As11Link 自動送 Get，由 CpapClient 串流開始後呼叫 requestReport — 既有握手測試斷言指令序列不變 — 若漏呼叫就沒報告（UI 測試會抓到）。
- Ruling: 一次 Get 7 個變數，任一不存在整批失敗就沒報告 — Kevin 韌體 7 個都有 — 別的韌體可能整批讀不到（不影響警報）。
- Ruling: 公開 repo 測試用虛構數值，不放 Kevin 實測值。
- 紅燈 CI #85 編譯失敗：測試假機器裡區域變數 encrypted 遮住同名函式，改 self.encrypted（測試碼錯，不算紅燈）。
- 紅燈 core CI #86 → 219 個跑、12 個斷言失敗，全在 CpapReportTests 與 testRequestReportWhileStreaming（空值／沒送 Get）＝原因正確。
- CI #71（ios）core 218/219：上一個修改腳本中途斷言失敗，只套用一半（回覆分支沒改、畫面測試沒加），補上。
- 紅燈 UI CI #72 → core 219/219，UI 26/27，只有 testCpapReportShown 找不到 report_ahi（畫面未接）＝原因正確。接著套 App 接線。

## 電腦中繼（2026-12-13）
- plan: docs/superpowers/plans/2026-12-13-pc-hub.md ／ spec: docs/superpowers/specs/2026-12-13-pc-hub-design.md
- Kevin 核准設計與計畫，執行方式：我自己做（inline）。
- Pre-flight：T2 用 T1 印出的 VECTOR；T3 用 T2 的 HubKeys/HubCrypto/HubError；T5 用 T3 全部＋T4 CpapLink；T8 Gist 格式要與 T3 HubLocation.decode 一致；T7 狀態檔格式＝T8 server 輸入。共用契約已寫死在計畫，無衝突。
- Ruling（計畫內已記）：AES-CBC＋HMAC 取代 GCM（.NET 4.8 無 AesGcm）；CSV 檔名用序號 tag（同手機規則）。
- Task 1: complete — hub_selftest 8/8 全部通過。VECTOR box=U0dIMQABAgMEBQYHCAkKCwwNDg+GlVv0MwGazaRZl1hfxD6htdFXDb1iOQdKi95hyDhCgqHoW2q5Ih5Q+fHGaIceG1kQmAC1Ab2lmqOlCbsR2da2（password=test-pass, iv=00..0f, json={"v":1,"now":1.5}）。Ruling: PBKDF2 在 C# 也自己寫，不依賴 Rfc2898DeriveBytes 的 SHA256 多載 — 避免 .NET 版本差異 — 代價：多 30 行，向量已驗證。
- Task 7（電腦 worker）程式完成：hub_selftest 23/23 全部通過（含夜間切檔 10 項、worker 編譯、白名單不含配對）。實機 5 分鐘（Step 5）待 Kevin 同意。
  - Ruling: `NightCsv.FileFor` 的壓力參數用 `double?`（不是 double）— 該批沒有 _MKF 時傳 null，不開檔也不關檔 — 錯了的代價：無。
  - Ruling: PowerShell 把 `[ref]$null` 傳成空字串，FileFor 把 "" 當成還沒開檔 — 自我檢查實際踩到 — 錯了的代價：無。
  - Ruling: worker 白名單再拿掉 StartKeyExchange／ConfirmKeyExchange（設計只說不自動配對，這裡做成程式上不可能配對）— 配對仍用 cpap_test.ps1 -Pair — 錯了的代價：無。
  - Ruling: 連線中斷判定加「30 秒沒收到串流」（除了藍牙斷線）— 實測串流每 2 秒一批，30 秒沒資料代表連線已死 — 錯了的代價：多一次重連。
- 報告 iOS CI #73：core 219/219，UI 26/27；testCpapReportShown 找不到 cpapReportAge（清單延遲產生，捲到 AHI 那列時下一行還沒建）→ 測試改成先捲到該列。
- Task 8（電腦 server／通道／Gist）程式完成：hub_selftest 40/40 全部通過（含合併狀態、since 過濾、20 秒逾時→offline、404、Gist 格式、通道網址解析、本機 127.0.0.1 真 HTTP、所有腳本語法）。Kevin 設定步驟（Step 5）待同意。
  - Ruling: server 的 HTTP、通道、Gist 全部寫在 C#（HubServer.cs），PowerShell 只負責載入 — PowerShell 事件在背景執行緒不可靠 — 錯了的代價：無。
  - Ruling: 機器清單放本機 `<HubDir>\machines.txt`（序號尾數,名字,配對檔），不進 git — 公開 repo 不能有真實序號 — 錯了的代價：Kevin 要多建一個檔（我可代寫，只含序號與名字）。
  - Ruling: hub_setup 密碼至少 10 字 — 信封放在公開網路上，PBKDF2 10 萬次之外再擋弱密碼 — 錯了的代價：Kevin 要想長一點的密碼。
  - 【Kevin 決定】2026-12-13 改為至少 8 字（Kevin 覺得 10 字太長）；手機端本來就不限長度。
  - Ruling: 通道沿用 Invest 的做法（改名 cloudflared-sleep.exe 免被 bike-guard 一起關、--no-autoupdate、Tunnel not found×3 重開、5→300 秒退避）。

## 電腦中繼 Task 2–5（2026-12-13）
- Task 2–4: complete（commits 172772a..3c572d9；core #92 Linux：241 中只剩 Task 5 新增的 2 個紅，Hub 加密向量、快照、路線、分人門檻全過）
- Task 2–4: Ruling: 舊測試 testSessionSettingsSplit 改設 thresholds[配戴者] — 設計改成血氧門檻分人，主監控讀配戴者門檻；舊的單一 spo2Low 只剩舊資料轉換用 — 若錯：設定頁舊的門檻 stepper 目前改的是舊欄位、不影響警報，Task 6 必須把 stepper 改綁分人門檻
- Task 5: 紅燈 7f0b7cf（core #92：HubLinkTests 2 個因空殼失敗）；綠燈 f62b717
- Task 5: Ruling: UI 紅燈不另跑一輪 iOS — 五個 UI 測試用的代號（cpapLinkHub、hubSettingsLink、cpapViewLive、-hubFake）在紅燈 commit 時 App 原始碼一個都沒有（grep 為空），而且核心紅燈時 iOS 流程不會跑到 UI — 若錯：測試本身寫錯會到綠燈才發現
- Task 5: Ruling: 核心加 CpapMachines.setLink 與 MonitorSession(renamed:)／displayTitle — 設計第 67 行要求電腦那台斷線警報寫「連不到家裡電腦」 — 若錯：多一個核心參數
- Task 5: Ruling: 電腦那台的前一晚報告「讀取時間」用手機收到的時間，不用電腦讀到的時間 — CpapSource.onReport 介面不帶時間 — 若錯：報告年齡最多差 10 分鐘
- Task 5: Ruling: Gist 重讀冷卻 90 秒 — GitHub 未登入每小時 60 次 — 若錯：通道網址換了之後最多 90 秒連不上（上班時只看、不警報）
- Task 5: complete（iOS #77 run 49096194454：core 241/241、UI 32/32，含 5 個家裡電腦流程）
- Task 6: 紅燈 633e575（core #94：RingWearerTitleTests 3 個斷言因空殼失敗）；綠燈 1ab350d
- Task 6: Ruling: 戒指警報標題做成「血氧戒指（名字）：警報」，用 MonitorSession.renamed 而不是另開欄位 — 跟電腦那台斷線改名同一套 — 若錯：通知標題比較長
- Task 6: Ruling: 夜間紀錄的配戴者存在 LogStore.Summary（json）而不是 CSV — CSV 欄位給 OneDrive／電腦共用，不加欄 — 若錯：只看 CSV 不知道那晚誰戴
- Task 6: Ruling: 夜間圖表與監控頁顏色改用配戴者門檻（計畫沒寫）— 否則改分人門檻後圖上的線還是舊值 — 若錯：無
- Task 6: Ruling: 推 core 紅燈時意外觸發 iOS 並取消第 6 步的完整測試（同一個取消群組）；第 6 步那輪 core 243/243 已過，UI 改由最終這輪一起驗 — 若錯：第 6 步 UI 問題晚一輪發現
- Final review (Opus 子代理，唯讀)：Critical 1、Important 3、Minor 8。
- Final: fixed C1 電腦時鐘往回跳時舊批次每兩輪重播、拔面罩警報被蓋掉 — HubStateTests.testFeedSkipsFutureBatchesAfterClockJump RED→GREEN；電腦端 selftest「clock went back: future-stamped state is offline」RED→GREEN；worker 丟掉未來時間批次、「30 秒沒資料」改用 Stopwatch（只有編譯檢查，無單元測試）
- Final: fixed I1 電腦緩衝區的舊樣本被當成現在的數值 — HubStateTests.testRecentDropsOldSamples RED→GREEN（App 用 HubFeed.recent，10 秒）
- Final: fixed I2 worker 重開同一晚另開新檔 — selftest「restart resumes same night file」RED→GREEN，selftest 43/43
- Final: fixed I3 只填 Gist ID、密碼不對時冷卻期間改說「還沒設定位址」 — UI testHubGistBadPasswordStays（紅燈未單獨跑 UI，Ruling 同 Task 5）
- Final: minor (deferred): worker 重連時 >20 秒沒寫狀態檔，狀態會暫時顯示「電腦的連線程式沒有在跑」
- Final: minor (deferred): 補資料時同一時間戳多筆樣本進圖表與手機紀錄（I1 修正後最多 10 秒份）
- Final: minor (deferred): 設定頁門檻編輯預設是兒子，不是今晚配戴者（註解寫錯）
- Final: minor (deferred): machines.txt 序號要填完整數字，只填尾數會每晚「家裡電腦沒有這台」（安裝時由我寫，填完整）
- Final: minor (deferred): Keychain 開機未解鎖時讀密碼失敗會被記住到 App 重開
- Final: minor (deferred): 開始前檢查沒有檢查家裡電腦的密碼／位址，且對電腦那台仍套用手機帳密檢查
- Final: minor (deferred): start_hub.ps1 預設路徑含使用者名稱
- Final: minor (deferred): start_hub.ps1 防重複啟動的比對在路徑有空白時會失效
- Final: Ruling: testRingWearerChosen 在 #81 失敗是測試本身找錯列（UI 測試時鐘從 0 起算，這晚日期是 1970、排最後，firstMatch 拿到別的測試留下的紀錄）— 改成先清測試紀錄夾、用文字找自己那列；App 不改 — 若錯：無（#81 其他 34 個 UI、核心 245 全過）
- Task 6: complete（ios #82：core 245/245、UI 35/35）
- Task 9: 程式部分完成 — ios #82 run 49103379453 全綠（core 245、UI 35、無警告），IPA dist/SleepGuard-v82.ipa（3,152,821 bytes）；電腦 selftest 43/43
- Task 9: 待 Kevin：電腦端安裝（Gist、hub_setup.ps1 密碼、machines.txt、防火牆 8765、不睡眠、看門狗）與實機測試

## 實機測試修正（2026-12-13 晚）
- Ruling: iPhone 看到的藍牙名稱是「ResMed Device」（沒有序號），手機 tag 對不上電腦的序號 — 加 CpapMachine.hubTag＋設定頁「電腦上的哪一台」選單（清單向電腦要），HubCpapSource 用 hubKey — 錯了的代價：選錯台會看到另一個人的數值（選單有名字可對照）。
- Ruling: 監控中呼吸器設定頁整頁鎖住，Kevin 以為開關壞了 — 頂端加「監控中不能修改，先停止監控」— 錯了的代價：無。
- Ruling: 插座網路錯誤改白話（PlugErrorText）— Kevin 同意。
- Ruling: 為了推紅燈，取消了插座白話那次的 ios 跑（綠燈改由下一次完整跑涵蓋）— 錯了的代價：少一次獨立驗證。
- Ruling: 手機藍牙「連線中」改「嘗試連線中…」，送出連線要求 30 秒沒連上改寫「連不上：呼吸器可能正被家裡電腦或其他手機連著」（CpapConnectText）— Kevin 同意 — 錯了的代價：真的只是慢的時候會先看到連不上，連上後自動恢復。
- Ruling: 監控中呼吸器設定頁原本整個 Form 停用，連捲動都不行（UI 測試 testCpapLivePage 抓到）→ 改成 Form 裡的 Group 停用、Form 可捲動 — 錯了的代價：無（只影響能不能捲動）。
