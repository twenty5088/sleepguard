# 睡眠守護 SleepGuard

夜間監測輔助 iPhone App。手機用藍牙讀取 O2Ring S 血氧戒指，並透過家中 Wi‑Fi 讀取 Tapo P110M 智慧插座的耗電，用來判斷呼吸器是否停止送氣。遇到下列情況會大聲響鈴：

- 血氧偏低
- 心率異常
- 戒指脫落或斷線
- 呼吸器停止送氣（可能拔面罩）
- 插座連不上

> ⚠️ 本 App **不是醫療器材**，不能用來診斷，也不能取代醫療照護；所有門檻請和醫師討論後設定。
> 所有資料只存在手機本機，不會上傳任何雲端服務。

## 安裝
到 GitHub Actions 的 `ios` workflow 下載未簽章的 ipa，再用 Sideloadly 以 Apple ID 簽章、安裝到 iPhone。

## 參考
- O2Ring S 藍牙協定：[nglessner/o2ring-s-protocol](https://github.com/nglessner/o2ring-s-protocol)（MIT）
- Tapo 本地 KLAP 協定：[python-kasa](https://github.com/python-kasa/python-kasa)（GPL-3.0，本專案只參考演算法、未複製程式碼）
