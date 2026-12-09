# SleepGuard 進度斷點

- status: DONE
- last_active: 2026-12-09T21:13:03+08:00
- current: v8 耗電門檻依實測修正（送氣 ≥10 W、停止 <5 W）；下一步 Kevin 照 docs/PhysicalDeviceTestPlan.md 實機測試
- plan: docs/superpowers/plans/2026-12-04-sleepguard.md
- spec: docs/superpowers/specs/2026-12-04-sleepguard-design.md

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
