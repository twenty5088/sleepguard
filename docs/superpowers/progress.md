# SleepGuard 進度斷點

- status: DONE
- last_active: 2026-12-11T22:12:00+08:00
- current: v42：一按開始就建檔、每 5 分鐘存檔後上傳、App 被意外關掉後重開會提示並在紀錄尾端標記 interrupted。ios #42 Core 125/125、UI 9/9、警告 0；安裝檔 dist/SleepGuard-v42.ipa。待 Kevin 部署 Apps Script 與實機驗證。
- plan: docs/superpowers/plans/2026-12-11-night-upload.md
- spec: docs/superpowers/specs/2026-12-11-night-upload-design.md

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
- spec: docs/superpowers/specs/2026-12-10-night-chart-design.md；plan: docs/superpowers/plans/2026-12-10-night-chart.md
- Task 1–3 complete（Core 94→104、UI 5→6）；Opus 審查 0 Critical／4 Important／7 Minor，4 項 Important 皆先寫失敗測試再修（色帶對齊為結構性修正，無像素測試）。
- 最終：ios run #26 通過；Core 108/108、UI 7/7、0 警告；ipa 為 dist/SleepGuard-v26.ipa（檔名＝CI run 編號）。
- 延後的小問題：標題「警報 N 次」含電量提醒、時間格式器重建、拖曳時整張圖重繪、背景解析不隨離頁取消、解析可再省記憶體、缺 +05:30 時區與檔案遺失的測試。
