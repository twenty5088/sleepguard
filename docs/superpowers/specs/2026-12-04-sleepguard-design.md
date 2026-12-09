# SleepGuard（睡眠守護）— 設計文件

日期：2026-12-04
狀態：Kevin 已同意方向（2026-12-04「計畫都沒問題請開始」）
標記說明：【Kevin 決定】是 Kevin 親口說的；【Claude 判斷】是我補的，Kevin 可以推翻。

## 1. 目的與原因
家中孩子晚上睡覺時要戴正壓呼吸器面罩，同時戴 O2Ring S 指夾式血氧戒指。
半夜常發生兩件事：
- 面罩被拔掉
- 血氧下降

家長睡著時不會知道，所以需要一支 iPhone App 在這兩種情況發生時把家長叫醒。

- 【Kevin 決定】要做成 **iPhone App**，**全部由手機監控**，不經過電腦。
- 【Kevin 決定】要同時監控 **O2Ring S**（血氧與心率）和 **Tapo P110M 智慧插座**（量呼吸器耗電，判斷面罩是否被拔掉）。
- 【Kevin 決定】低血氧和偵測到拔面罩時，**手機要發出警報**。
- 【Kevin 決定】手機晚上放在家長睡覺的地方，必須在戒指的藍牙範圍內，實機要測距離。
- 【Kevin 決定】GitHub repo 公開，用雲端 Mac 編譯。程式碼和文件**不放任何個資、病情或帳密**。
- 【Kevin 決定】插座下週到貨。軟體先全部寫好，插座相關功能用單元測試和假裝置驗證，到貨後再實測。

## 2. 目標、非目標、反目標
**目標**
1. App 整晚在背景執行、手機螢幕鎖著時，也能：
   - 每秒讀一次戒指的血氧、心率、配戴狀態；
   - 每幾秒讀一次插座的即時耗電。
2. 出現下列狀況時大聲響鈴，直到家長按「我知道了」：血氧低、心率異常、戒指脫落、戒指斷線、呼吸器停止送氣（推定拔面罩）、插座連不上。
3. 狀況恢復時通知「已恢復」。每晚的數值存成本機紀錄，可以回顧和匯出。

**非目標**
- 不是醫療器材，不做診斷。
- 不上雲，不做帳號系統，不做多手機同步。
- 不控制插座開關，也不改戒指的任何設定。

**反目標**（做到這些就算失敗）
- **沉默失效**：App 被系統關掉、斷線、讀不到資料時卻沒有任何提示。「沒消息」絕不能被當成「沒事」。
- **誤報太多**：家長會因此把 App 關掉。所以每條規則都要有持續時間門檻和冷卻時間。
- 送出任何可能傷害裝置的指令。
- 把健康資料或 Tapo 帳密傳出手機。

## 3. 限制
- Kevin 沒有 Mac，沿用 TalkBridge 的流程：
  - Linux CI 跑核心單元測試；
  - macos-15 CI 跑 Xcode 建置、模擬器測試，產出未簽章 ipa；
  - 用 Sideloadly 搭配免費 Apple ID 安裝，每 7 天自動續簽。
- 免費 Apple ID 拿不到「重大警示（Critical Alerts）」和「時效性通知」權限。所以警報**以 App 自己播放的聲音為主**：音訊類別用 `.playback`，這樣靜音開關打開也會響；通知橫幅是輔助。
- iOS 背景限制：
  - 開啟 `bluetooth-central` 和 `audio` 兩種背景模式；
  - 監控期間持續播放無聲音訊，讓 App 保持執行，計時器和網路請求才能繼續運作；
  - 使用者從多工畫面把 App 滑掉後，就什麼都做不了。
- 戒指同時只能連一台裝置。監控期間 ViHealth 不能連戒指，戒指本身照常記錄。

## 4. 已驗證的事實
**O2Ring S（2026-12-04 在 Windows 實機測過）**
- 藍牙名稱是 `S8-AW <序號>`。依參考文件，錄製模式時也可能叫 `T8520_xxxx`。
- 不需要配對。
- 使用 OxyII 服務：
  - 服務 `E8FB0001-A14B-98F9-831B-4E2941D01248`
  - 寫入 `E8FB0002-…`
  - 通知 `E8FB0003-…`
- 封包格式：`A5 cmd ~cmd flag seq len_lo len_hi payload crc8`。CRC-8 多項式 0x07、初值 0，計算範圍是整個封包，不含最後的 CRC 位元組。
- 讀即時值的指令是 `0x04`，酬載為空。回覆酬載的位元組位置：
  - [5] 狀態：0＝沒戴，1＝配戴中，3＝檔案開啟中
  - [6] SpO2
  - [7] 動作量
  - [8] 心率
  - [13] 電量
- 實測：連續 30 秒收到 30 筆，校驗 0 錯誤。
- 實測原始回覆的範例在 `docs/reference/o2ring-s-samples.md`，作為測試資料。
- 協定來源：nglessner/o2ring-s-protocol（MIT）。
- **禁止送出**：`0xE3`（清除紀錄）、`0xEE`（關機到插 USB 才醒）。程式採白名單，**只允許 `0x04`**。

**Tapo P110M（還沒有實機，依 python-kasa 0.10.2 的 KLAP 實作）**
- 用 HTTP 連 `http://<IP>/app`。
- 認證雜湊：`auth = SHA256(SHA1(email) + SHA1(password))`。
- handshake1：POST 16 位元組的 local_seed。回應是 remote_seed（16）加 server_hash（32），其中 server_hash 應等於 `SHA256(local + remote + auth)`。cookie 帶 `TP_SESSIONID` 和 `TIMEOUT`。
- handshake2：POST `SHA256(remote + local + auth)`。
- 金鑰推導：
  - `key = SHA256("lsk"+local+remote+auth)[:16]`
  - `ivfull = SHA256("iv"+local+remote+auth)`，iv 基底取 `ivfull[:12]`，seq 取 `ivfull` 最後 4 位元組，視為 big-endian 有號整數
  - `sig = SHA256("ldk"+local+remote+auth)[:28]`
- 每次請求：
  1. `seq += 1`，`iv = ivbase + seq`（4 位元組 big-endian 有號）
  2. 用 AES-128-CBC 搭配 PKCS7 加密
  3. 請求本體是 `SHA256(sig + seq + ciphertext)` 加上 `ciphertext`，POST 到 `/app/request?seq=<seq>`
  4. 回應去掉前 32 位元組後，用同一組 iv 解密
- 請求 JSON 是 `{"method":"get_energy_usage","request_time_milis":…,"terminal_uuid":…}`，回應 `result.current_power` 單位是 mW。如果沒有這個欄位，改送 `get_current_power`，回應單位是 W。
- 只送讀取類的方法：`get_energy_usage`、`get_current_power`、`get_device_info`。**白名單以外一律禁止**，所以絕不會開關插座。

## 5. 做法比較
| 做法 | 優點 | 缺點 | 結果 |
|---|---|---|---|
| A. iPhone App 直接連戒指和插座（本案） | 不用電腦；警報就在家長身邊 | iOS 背景限制要用技巧克服；手機和戒指的距離有限 | 【Kevin 選】 |
| B. 電腦當主機，手機只收推播 | 電腦整晚穩定，距離不受限 | 推播要經過雲端，或自己架伺服器；Kevin 要全部由手機做 | 不採用 |
| C. 只用 ViHealth App 的內建警報 | 什麼都不用寫 | 無法結合插座；查不到手機警報會出聲的證據 | 不採用 |

## 6. 系統設計
### 6.1 模組
- **`SleepGuardCore`**（Swift 套件，純邏輯，可在 Linux 測試；只依賴 apple/swift-crypto 做 SHA 和 AES-CBC）
  - `OxyII`：CRC8、封包編碼（白名單）、`FrameAssembler`（處理被切成多段的通知）、`RingReading` 解析。
  - `Klap`：認證雜湊、兩段 handshake 的雜湊、`KlapSession` 加解密（含 seq）、`TapoRequest` 白名單、耗電解析。
  - `AlarmEngine`：吃時間序列事件，輸出警報和恢復事件。時間由外部傳入，方便測試。
  - `TherapyDetector`：從耗電推定呼吸器是「送氣中」還是「已停止」。
  - `NightLog`：CSV 紀錄格式與每晚摘要。
  - `Settings`：門檻設定與預設值，以 Codable 存檔。
- **`SleepGuardFakes`**：假戒指和假插座，給單元測試和 UI 測試模式用。
- **App（iOS）**
  - `RingClient`（CoreBluetooth）
  - `TapoClient`（URLSession）
  - `MonitorController`（整合，@MainActor）
  - `AlarmPlayer`（AVAudioSession＋循環警報音）
  - `KeepAlive`（無聲音訊）
  - `Watchdog`（預先排好的「監控中斷」本機通知）
  - `CredentialStore`（Keychain）
  - SwiftUI 畫面

### 6.2 戒指連線（RingClient）
1. 開始監控時掃描。名稱開頭是 `S8-AW` 或 `T8520`，或廣播的服務 UUID 符合，就算找到；記住裝置 identifier。
2. 連線後找服務和特徵，訂閱通知。
3. **由回覆驅動輪詢**：收到 0x04 回覆、或距上次送出已 1.5 秒，就再送下一個 0x04。這樣在背景中，每次收到通知都會喚醒 App 繼續運作。
4. 斷線時立刻呼叫 `connect`（iOS 的連線請求不會逾時，戒指回到範圍內就會自動連上），同時通知 AlarmEngine「斷線」。
5. 使用 `CBCentralManagerOptionRestoreIdentifierKey` 做狀態還原。

### 6.3 插座讀取（TapoClient）
- 每 5 秒讀一次，可在 2～10 秒之間調整。handshake 在 24 小時內或收到錯誤碼前都沿用；失敗就重新 handshake。
- 連續失敗超過 30 秒，通知 AlarmEngine「插座連不上」。
- Info.plist 要加：
  - `NSLocalNetworkUsageDescription`
  - `NSAppTransportSecurity` 底下的 `NSAllowsLocalNetworking = YES`（因為插座只有 http）
- IP 由 Kevin 在設定裡輸入，建議在路由器固定這個 IP。Tapo 帳號密碼由 Kevin 自己輸入，存在 Keychain。

### 6.4 呼吸器狀態推定（TherapyDetector）
- 狀態有四種：`unknown`、`running`、`stopped`、`unreachable`。
- **送氣中**：耗電 ≥ `runWatts` 持續 `runSeconds`。預設 10 W、10 秒（2026-12-09 實測修正，原 4 W）。
- **已停止**：先前是送氣中，之後耗電 < `stopWatts` 持續 `stopSeconds`。預設 5 W、20 秒（2026-12-09 實測：待機 2.5–3.6 W、送氣 18–70 W，原 2 W 會讓拔面罩永遠偵測不到）。
- 【Claude 判斷】以上預設值是猜的，因為還不知道 AirCurve 11 送氣和待機時各耗多少電。設定頁會有「即時耗電」顯示和「校準精靈」，到貨後實測一晚，再依數據調整（例如送氣中平均值的 30% 當作停止門檻）。
- 拔面罩後機器要靠 SmartStop 才會停止，**必須在呼吸器上開啟 SmartStop**。面罩被棉被蓋住或折到時機器不會停，這種情況插座偵測不到，只能靠血氧警報當最後防線。App 說明頁會寫清楚這點。

### 6.5 警報規則（AlarmEngine，所有數值都可在設定調整）
| 代碼 | 狀況 | 預設條件 | 等級 |
|---|---|---|---|
| SPO2_LOW | 血氧低 | 有效 SpO2 < 90，持續 ≥ 10 秒 | 緊急 |
| SPO2_CRIT | 血氧很低 | 有效 SpO2 < 85，持續 ≥ 5 秒 | 緊急 |
| HR_ABN | 心率異常 | HR < 50 或 > 150，持續 ≥ 15 秒 | 警告 |
| RING_OFF | 戒指脫落 | 狀態＝0，或 SpO2 無效（0 或 >100），持續 ≥ 30 秒 | 警告 |
| RING_LOST | 戒指斷線 | 連續 ≥ 30 秒沒有讀值 | 警告 |
| THERAPY_STOP | 呼吸器停止送氣 | TherapyDetector 從送氣中變成已停止 | 緊急 |
| PLUG_LOST | 插座連不上 | 連續 ≥ 60 秒讀不到 | 警告 |
| PHONE_BATT | 手機沒接電 | 電量 < 30% 且沒有充電 | 提醒 |
| RING_BATT | 戒指電量低 | < 15% | 提醒 |

- 【Kevin 決定】血氧門檻待醫師確認，App 裡可以自己調。
- **緊急與警告**：循環播放警報音，加上本機通知，直到家長按「我知道了」。
- **按下「我知道了」後**：同一條件持續期間，`repeatAfter` 分鐘後會再響，預設 緊急 2 分鐘、警告 5 分鐘。
- **條件解除**：發「已恢復」通知，短音一次。
- **提醒**：只發通知，不循環播放。
- 插座功能沒有啟用時，THERAPY_STOP 和 PLUG_LOST 都不會觸發。戒指功能也可以單獨關閉。
- **監控剛開始的 60 秒**是暖機期：還沒戴好、還沒開機，都不算異常。

### 6.6 防止沉默失效
- **看門狗**：監控期間每 30 秒，重新排一個 3 分鐘後才會跳出的本機通知「⚠️ 睡眠守護已停止運作，請打開 App」。App 正常運作時這個通知永遠會被延後；如果 App 被系統關掉，3 分鐘後就會跳出來。
- 監控中把螢幕常亮設為選項，預設關閉。主畫面顯示「最後一次收到資料：幾秒前」。
- 開始監控前的檢查清單：
  - 接上充電器
  - 媒體音量 ≥ 50%（音量不足就顯示警告）
  - 藍牙已開
  - ViHealth 已關閉
  - 呼吸器 SmartStop 已開

### 6.7 畫面
- **監控**：
  - 大字顯示 SpO2、心率；
  - 戒指狀態（配戴中／沒戴／斷線）和電量；
  - 呼吸器狀態（送氣中／已停止／未知）和即時瓦數；
  - 「開始監控／停止監控」按鈕；
  - 警報中時，整個畫面換成紅色，顯示警報原因和「我知道了」大按鈕。
- **紀錄**：每晚一筆，列出事件和最低血氧，可以用分享面板匯出 CSV。匯出要使用者自己按，不會自動上傳。
- **設定**：
  - 各項門檻；
  - Tapo 的 IP、帳號、密碼（存 Keychain）、輪詢秒數；
  - 啟用或停用戒指、插座；
  - 「測試警報音」；
  - 插座校準精靈；
  - 說明與限制。
- 介面一律使用繁體中文。

### 6.8 資料與隱私
- 紀錄存在 App 的 Documents，保留 30 晚，可調整。
- 不使用任何網路服務，只連家裡區網的插座。
- Tapo 帳密只存在 Keychain，不寫進紀錄或 log。

## 7. 測試策略
- **Core**：嚴格 TDD，在 Linux CI 上跑 `swift test`。
  - 用實測的原始封包當測試向量。
  - KLAP 的測試向量用本機 python-kasa 的演算法離線產生，固定的種子對應固定的輸出，寫進測試。
  - AlarmEngine 用模擬時間序列，涵蓋每條規則的觸發、未達持續時間、冷卻與重響、恢復、暖機期。
- **App**：在 macos CI 編譯，0 警告；XCUITest 在 UI 測試模式（假裝置）驗證：
  - 開始監控會顯示讀值；
  - 模擬低血氧會出現紅色警報畫面，按「我知道了」後關閉；
  - 設定可以儲存。
- **實機測試計畫**：`docs/PhysicalDeviceTestPlan.md`，涵蓋背景鎖屏運作、距離、拔戒指、關閉藍牙、插座校準、App 被滑掉時看門狗會跳通知。

## 8. 留給實作者決定
- 檔案細部結構、SwiftUI 版面細節。
- 警報音：用程式產生 WAV，高低交替音，約 3 秒循環。
- App 圖示：簡單的盾牌加月亮，用程式產生。

## 9. 風險
1. **P110M 韌體可能不是 KLAP**，而是舊的 AES／securePassthrough 協定。到貨後如果 handshake1 失敗，再補做另一種協定。程式要預留傳輸層介面。
2. **iOS 背景長時間運作**：用無聲音訊保持執行是常見做法，但仍要實機整晚測試。
3. **耗電門檻**要實測校準。
4. **戒指錄製模式**：依參考文件，錄製模式下 OxyII 服務可能不穩定。2026-12-04 戴著實測時可以正常讀取，仍需整晚實測。

## 10. Builder check 後的補充（2026-12-04）
1. **位元組位置怎麼算**：一律從**酬載開頭**起算，也就是整個封包的第 7 個位元組之後。2026-12-04 Windows 實測就是用 `p = 7` 解析，數值和戒指螢幕一致。實測的回覆範例在 `docs/reference/o2ring-s-samples.md`。
2. **看門狗通知可能沒聲音**：本機通知會受靜音開關和專注模式影響。開始監控前的檢查清單要加兩項：
   - 「睡眠」專注模式要把 SleepGuard 加入允許清單；
   - 響鈴開關要打開。
   主力警報仍是 App 自己播放的聲音。【Claude 判斷】
3. **呼吸器一直沒開始送氣**：新增規則 `THERAPY_NOT_STARTED`，等級為警告。插座功能啟用、暖機期結束後，如果 10 分鐘內都沒進入「送氣中」就提醒，避免整晚停在「未知」而沒有任何提示。【Claude 判斷】
4. **恢復的判定加遲滯**，避免數值在門檻附近時一直「警報、恢復」來回跳：
   - 血氧：≥ 門檻＋2，持續 10 秒才算恢復；
   - 心率：回到 (下限＋5, 上限−5) 之間，持續 10 秒；
   - 戒指：配戴中且讀值有效，持續 5 秒；
   - 斷線：重新收到讀值即恢復；
   - 呼吸器：重新進入「送氣中」即恢復。
   這些數值都可以在設定調整。【Claude 判斷】
5. **裝置**：Kevin 的 iPhone 17，iOS 26.6。deployment target 設 iOS 18，和 TalkBridge 一樣。使用 Swift 6 和 Observation。
6. **音訊**：
   - 處理音訊中斷（來電、Siri）和輸出裝置改變：中斷結束後要重新啟動無聲音訊和警報。
   - 如果輸出裝置不是手機內建喇叭（例如接了藍牙耳機），主畫面要顯示警告，檢查清單也要列入。【Claude 判斷】
7. **簽章到期**：App 讀取 `embedded.mobileprovision` 的到期日，剩 2 天以內就在主畫面顯示警告，避免簽章過期、App 打不開時沒人發現。【Claude 判斷】
8. **swift-crypto**：AES-CBC 要用 `_CryptoExtras` 模組的 `AES._CBC`，版本固定在 3.x。
9. **ATS**：網址是 `http://192.168.x.x` 這種 IP 位址，`NSAllowsLocalNetworking` 不一定涵蓋。這個 App 唯一的網路對象就是區網裡的插座，所以直接設 `NSAllowsArbitraryLoads = YES`。【Claude 判斷】
10. **Tapo 設定**：插座到貨後的檢查清單要加：在 Tapo App 開啟「第三方相容性（Third-Party Compatibility）」，並在路由器固定插座的 IP。傳輸層預留介面，以後可以加入其他 handshake 方式。
