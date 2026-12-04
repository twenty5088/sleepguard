# SleepGuard 進度斷點

- status: IN_PROGRESS
- last_active: 2026-12-04T23:41:33+08:00
- current: Task 8-13 app 已實作，等 macOS CI 綠燈；之後 Task 14 整體審查＋ipa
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
