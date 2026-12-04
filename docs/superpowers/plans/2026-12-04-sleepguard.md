# SleepGuard Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** An iPhone app that, all night with the phone locked, reads an O2Ring S (BLE) and a Tapo P110M plug (LAN), and sounds a loud alarm on low SpO2, abnormal HR, ring off/lost, ventilator stop (mask removed), plug lost.

**Architecture:** All decision logic lives in a pure Swift package `SleepGuardCore` (Linux-testable, TDD on GitHub Actions `swift:6.2`). The iOS app is a thin shell: CoreBluetooth / URLSession / AVAudioSession adapters feed timestamped events into Core's `MonitorSession`, which returns state + alarm actions. Built with XcodeGen on `macos-15`, unsigned ipa, Sideloadly install.

**Tech Stack:** Swift 6 (strict concurrency), SwiftUI + Observation, CoreBluetooth, AVFoundation, UserNotifications, Security (Keychain), apple/swift-crypto 3.x (`Crypto`, `_CryptoExtras`), XcodeGen, GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-12-04-sleepguard-design.md`

## Global Constraints
- Repo `twenty5088/sleepguard`, public. No personal data, medical details, credentials anywhere in repo.
- Bundle id `com.twenty5088.sleepguard`; display name `睡眠守護`; iOS deployment target 18.0; iPhone only, portrait.
- `SWIFT_VERSION 6.0`, `SWIFT_STRICT_CONCURRENCY complete`; App build must have 0 compiler warnings.
- All UI text Traditional Chinese (Taiwan).
- O2Ring: only opcode `0x04` may ever be encoded; anything else throws. Never `0xE3`/`0xEE`.
- Tapo: only methods `get_energy_usage`, `get_current_power`, `get_device_info` may be encoded.
- No network except the plug's LAN IP. Credentials only in Keychain; never logged.
- Core never calls `Date()`; time is always passed in (`TimeInterval` seconds).
- Linux XCTest: test methods in `@MainActor` classes must be `async`; loops in tests must be bounded; CI jobs have `timeout-minutes`.
- Files written by Windows Python use `newline='\n'`; `.gitattributes` `* text=auto eol=lf`.

## Review Focus
1. BLE notification arrives split across packets, or with junk before `0xA5` → assembler resyncs, no crash, next good frame parses. (Task 2 test `testResyncAfterGarbage`)
2. Finger moving gives SpO2 `0`, `127` or `255` → counted as invalid (RING_OFF path), never as SPO2_LOW. (Task 6 test `testInvalidSpO2NeverTriggersLow`)
3. App suspended and resumes with a 5-minute time gap → no SPO2_LOW fired from the stale pre-gap reading; RING_LOST fires because last reading is old. (Task 6 test `testTimeGapUsesLastReadingTime`)
4. Tapo replies with session/security error mid-night → one re-handshake, PLUG_LOST only after 60 s of continuous failure. (Task 7 test `testPlugErrorsShorterThanWindowDoNotAlarm`; Task 10 `TapoClient` re-handshake rule)
5. User taps 停止監控 while alarm ringing → alarm stops, watchdog cancelled; next start begins a new 60 s warm-up. (Task 7 test `testStopClearsAlarmsAndRestartWarmsUp`)

---

### Task 1: Repo scaffold + Linux CI

**Files:**
- Create: `.gitattributes`, `.gitignore` (copy from `C:\Users\Kevin\talkbridge`), `README.md` (zh-TW, purpose + not-a-medical-device + install via Sideloadly)
- Create: `Packages/SleepGuardCore/Package.swift`, `Sources/SleepGuardCore/Version.swift`, `Sources/SleepGuardFakes/Fakes.swift`, `Tests/SleepGuardCoreTests/SmokeTests.swift`
- Create: `.github/workflows/core.yml`, `scripts/ci.sh`, `scripts/ci.py`, `scripts/download_ipa.py`, `scripts/pick_simulator.sh` (adapt from TalkBridge: rename paths/artifact names)
- Create: `docs/superpowers/progress.md` (status / last_active / current)

**Interfaces:**
- Produces: package products `SleepGuardCore`, `SleepGuardFakes`; dependency `.package(url: "https://github.com/apple/swift-crypto.git", "3.0.0"..<"4.0.0")` with products `Crypto` and `_CryptoExtras` on target `SleepGuardCore`. Platforms `.iOS(.v18), .macOS(.v15)`.

- [ ] Step 1: Write `SmokeTests.testVersion`: `XCTAssertEqual(SleepGuardCore.version, "1.0")`.
- [ ] Step 2: `git init`, create public GitHub repo via API (token from `git credential fill`), push; `bash scripts/ci.sh core` → expected FAIL (no `version`).
- [ ] Step 3: Add `public enum SleepGuardCore { public static let version = "1.0" }`.
- [ ] Step 4: `bash scripts/ci.sh core` → PASS (also proves swift-crypto resolves on Linux).
- [ ] Step 5: Commit `chore: scaffold SleepGuardCore + Linux CI`.

### Task 2: OxyII codec (ring protocol)

**Files:** Create `Sources/SleepGuardCore/Ring/OxyII.swift`, `Ring/RingReading.swift`; Test `Tests/SleepGuardCoreTests/OxyIITests.swift`

**Interfaces:**
- Produces:
  - `public enum OxyII { static func crc8(_ bytes: [UInt8]) -> UInt8; static func liveRequest(seq: UInt8) -> [UInt8]; static func encode(opcode: UInt8, seq: UInt8) throws -> [UInt8] }` — `encode` throws `OxyIIError.forbiddenOpcode(UInt8)` for anything ≠ `0x04`.
  - `public struct OxyFrame: Equatable { let opcode: UInt8; let seq: UInt8; let payload: [UInt8] }`
  - `public struct FrameAssembler { mutating func feed(_ bytes: [UInt8]) -> [OxyFrame]; private(set) var badFrames: Int }` — buffers until `7 + len + 1` bytes; drops bytes before `0xA5`; frames with bad `~cmd` or CRC are counted in `badFrames` and skipped.
  - `public struct RingReading: Equatable, Sendable { let state: UInt8; let spo2: Int; let motion: Int; let heartRate: Int; let battery: Int; var isWorn: Bool { state == 1 || state == 3 }; var spo2Valid: Bool { (50...100).contains(spo2) } }`, `static func parse(livePayload: [UInt8]) -> RingReading?` (nil if payload < 14 bytes). Offsets from payload start: state[5], spo2[6], motion[7], hr[8], battery[13].

- [ ] Step 1: Tests:
  - `testCrcKnownVector`: `crc8([0xA5,0xE1,0x1E,0x00,0x02,0x00,0x00]) == 0xBF`.
  - `testLiveRequestFrame`: `liveRequest(seq: 0)` has bytes `[0xA5,0x04,0xFB,0x00,0x00,0x00,0x00, crc]` where crc = `crc8` of first 7.
  - `testForbiddenOpcodes`: `encode(opcode:)` throws for `0xE3`, `0xEE`, `0x00`, `0xF1`, `0xFF`.
  - `testParseRealSample`: build a frame with opcode 0x04, flag 0x01, payload = hex `AD0100000201622D58000000004D` + 12 zero bytes + `[0x00,0x00]`; feed to assembler → one frame; `RingReading.parse` → state 1, spo2 98, motion 45, hr 88, battery 77, `isWorn`.
  - `testSplitAcrossPackets`: same frame fed in chunks of 5 bytes → exactly one frame after last chunk.
  - `testResyncAfterGarbage`: `[0x00,0x13,0x37]` + frame + frame-with-bad-crc + frame → 2 frames, `badFrames == 1`.
  - `testTwoFramesInOneNotification`: concatenated → 2 frames.
- [ ] Step 2: `scripts/ci.sh core` → FAIL (undefined).
- [ ] Step 3: Implement.
- [ ] Step 4: `scripts/ci.sh core` → PASS.
- [ ] Step 5: Commit `feat(core): OxyII codec with opcode whitelist`.

### Task 3: KLAP crypto (Tapo local protocol)

**Files:** Create `Sources/SleepGuardCore/Plug/Klap.swift`; Test `Tests/SleepGuardCoreTests/KlapTests.swift`, `Tests/SleepGuardCoreTests/Fixtures/klap_vectors.json` (generated offline from python-kasa 0.10.2, already in scratchpad; copy as resource or inline constants).

**Interfaces:**
- Produces:
  - `public enum Klap { static func authHash(email: String, password: String) -> [UInt8]; static func handshake1ServerHash(local: [UInt8], remote: [UInt8], auth: [UInt8]) -> [UInt8]; static func handshake2Payload(local:remote:auth:) -> [UInt8] }`
  - `public struct KlapSession: Sendable { init(local: [UInt8], remote: [UInt8], auth: [UInt8]); private(set) var seq: Int32; mutating func encrypt(_ plaintext: [UInt8]) throws -> (body: [UInt8], seq: Int32); func decrypt(_ body: [UInt8], seq: Int32) throws -> [UInt8] }` — seq increments with `&+=` (wraps); iv = ivBase(12) + seq big-endian 4 bytes; AES-128-CBC PKCS7 via `_CryptoExtras.AES._CBC`; body = SHA256(sig + seqBE + ct) + ct; decrypt drops first 32 bytes.
- Formulas: exactly spec §4.

- [ ] Step 1: Tests using vectors (email `user@example.com`, password `correct horse`, local `00..0f`, remote `10..1f`):
  - `testAuthHash` == `b117f522…f7f5`; `testHandshake1Hash` == `321f4f89…ff95`; `testHandshake2Payload` == `16f72bac…4352`.
  - `testStartSeq`: `KlapSession(...).seq == 1714446391`.
  - `testEncryptMatchesKasa`: encrypt msg1 → seq 1714446392, body == `payload1`; encrypt msg2 → seq 1714446393, body == `payload2`.
  - `testDecryptRoundTrip`: `decrypt(payload1, seq: 1714446392)` == msg1 bytes.
  - `testSeqWraps`: session with seq forced to `Int32.max` (internal init for tests) → next encrypt seq == `Int32.min`, no crash.
- [ ] Step 2: CI → FAIL. Step 3: Implement. Step 4: CI → PASS. Step 5: Commit `feat(core): KLAP handshake hashes and session crypto`.

### Task 4: Tapo request/response

**Files:** Create `Sources/SleepGuardCore/Plug/TapoMessages.swift`; Test `TapoMessagesTests.swift`

**Interfaces:**
- Produces:
  - `public enum TapoMethod: String, CaseIterable { case getEnergyUsage = "get_energy_usage", getCurrentPower = "get_current_power", getDeviceInfo = "get_device_info" }` (the type is the whitelist; no string-taking encoder exists).
  - `public enum TapoMessages { static func request(_ m: TapoMethod, timeMillis: Int64, terminalUUID: String) -> [UInt8]; static func parsePowerWatts(_ json: [UInt8], method: TapoMethod) throws -> Double }`
  - `public enum TapoError: Error, Equatable { case deviceError(code: Int), missingPower, badJSON }`

- [ ] Step 1: Tests: request JSON decodes with keys `method`, `request_time_milis`, `terminal_uuid`; `{"error_code":0,"result":{"current_power":12345}}` with `.getEnergyUsage` → 12.345; same with `.getCurrentPower` and `{"current_power":12}` → 12.0; `{"error_code":-1012}` → `.deviceError(-1012)`; energy reply without `current_power` → `.missingPower`; garbage → `.badJSON`.
- [ ] Steps 2–5 as usual. Commit `feat(core): Tapo message whitelist and power parsing`.

### Task 5: Settings + TherapyDetector

**Files:** Create `Sources/SleepGuardCore/Settings.swift`, `Plug/TherapyDetector.swift`; Test `SettingsTests.swift`, `TherapyDetectorTests.swift`

**Interfaces:**
- Produces:
  - `public struct AlarmSettings: Codable, Equatable, Sendable` with defaults (spec §6.5, §10): `ringEnabled=true, plugEnabled=false, warmupSeconds=60, spo2Low=90, spo2LowSeconds=10, spo2Crit=85, spo2CritSeconds=5, spo2RecoverMargin=2, recoverSeconds=10, hrLow=50, hrHigh=150, hrSeconds=15, hrRecoverMargin=5, ringOffSeconds=30, ringWornRecoverSeconds=5, ringLostSeconds=30, plugLostSeconds=60, therapyNotStartedSeconds=600, runWatts=4.0, runSeconds=10, stopWatts=2.0, stopSeconds=20, plugPollSeconds=5, repeatUrgentSeconds=120, repeatWarningSeconds=300, phoneBatteryLow=0.30, ringBatteryLow=15, logRetentionNights=30`. Decoding missing keys falls back to defaults (custom `init(from:)`).
  - `public enum TherapyState: Equatable, Sendable { case unknown, running, stopped, unreachable }`
  - `public struct TherapyDetector { init(settings: AlarmSettings); mutating func feed(watts: Double?, at t: TimeInterval) -> TherapyState; var state: TherapyState }` — `nil` watts = unreachable sample; becomes `.unreachable` only after `plugLostSeconds` of nil; `.stopped` only reachable from `.running`.

- [ ] Step 1: Tests: defaults equal spec numbers; decode `{}` → defaults; detector: 9 s at 5 W → unknown, 10 s → running; running then 1 W for 19 s → running, 20 s → stopped; brief dip 1 W for 5 s then 5 W → stays running; never running + 0 W → stays unknown; nil for 59 s → previous state, 60 s → unreachable; after stopped, 10 s at 5 W → running.
- [ ] Steps 2–5. Commit `feat(core): settings defaults and therapy detector`.

### Task 6: AlarmEngine

**Files:** Create `Sources/SleepGuardCore/Alarm/AlarmEngine.swift`, `Alarm/AlarmKind.swift`; Test `AlarmEngineTests.swift`

**Interfaces:**
- Produces:
  - `public enum AlarmLevel: Int, Comparable, Codable, Sendable { case reminder, warning, urgent }`
  - `public enum AlarmKind: String, Codable, CaseIterable, Sendable { case spo2Low, spo2Crit, hrAbnormal, ringOff, ringLost, therapyStop, therapyNotStarted, plugLost, phoneBattery, ringBattery }` with `level: AlarmLevel` (`.urgent`: spo2Low, spo2Crit, therapyStop; `.warning`: hrAbnormal, ringOff, ringLost, therapyNotStarted, plugLost; `.reminder`: phoneBattery, ringBattery) and `title: String` (zh-TW, e.g. `血氧偏低`, `血氧過低`, `心率異常`, `戒指脫落`, `戒指斷線`, `呼吸器停止送氣（可能拔面罩）`, `呼吸器尚未開始送氣`, `插座連不上`, `手機電量低且未充電`, `戒指電量低`).
  - `public enum EngineInput: Sendable { case ring(RingReading), ringDisconnected, therapy(TherapyState, watts: Double?), phoneBattery(level: Double, charging: Bool) }`
  - `public enum AlarmEvent: Equatable, Sendable { case raised(AlarmKind, detail: String), repeated(AlarmKind), recovered(AlarmKind) }`
  - `public struct AlarmEngine { init(settings: AlarmSettings, startedAt: TimeInterval); mutating func handle(_ input: EngineInput, at t: TimeInterval) -> [AlarmEvent]; mutating func tick(at t: TimeInterval) -> [AlarmEvent]; mutating func acknowledge(_ kind: AlarmKind, at t: TimeInterval); var active: Set<AlarmKind>; var ringing: Set<AlarmKind> }`
- Rules: each condition tracks `conditionSince`; raise when held ≥ its seconds and `t ≥ startedAt + warmupSeconds` (ringLost and therapyNotStarted also wait for warm-up); `ringing` = raised and not acknowledged; after acknowledge, `.repeated` when still active and `repeatUrgent/WarningSeconds` elapsed since ack; recovery needs its hysteresis condition held (spec §10.4); `.reminder` kinds raise once per activation and are never in `ringing`. SpO2 conditions evaluate only readings with `spo2Valid && isWorn`; invalid readings feed ringOff instead. ringLost measured from last reading time in `tick`. Ring rules disabled when `ringEnabled == false`; plug rules when `plugEnabled == false`.

- [ ] Step 1: Tests (fixed `t`, readings once per second via helper `feed(spo2:, from:, to:)`):
  - `testNoAlarmDuringWarmup`: spo2 80 from t=0..59 → no events.
  - `testSpo2LowAfter10s`: after warm-up, spo2 89 for 9 s → none; 10th → `.raised(.spo2Low, …)`, in `ringing`.
  - `testSpo2CritAfter5s`: spo2 84 → `.spo2Crit` at 5 s (and `.spo2Low` at 10 s).
  - `testHysteresis`: active spo2Low; spo2 91 for 20 s → no recovery; 92 for 10 s → `.recovered(.spo2Low)`.
  - `testAcknowledgeThenRepeat`: ack at T; still 88 → `.repeated(.spo2Low)` at T+120, not before.
  - `testInvalidSpO2NeverTriggersLow`: spo2 0/127/255 state 1 for 60 s → no spo2Low; ringOff raised at 30 s.
  - `testRingOffAndRecover`: state 0 for 30 s → ringOff; worn valid 5 s → recovered.
  - `testTimeGapUsesLastReadingTime`: spo2 88 for 5 s at t=100..104, then `tick(at: 400)` → `.raised(.ringLost)` and no spo2Low.
  - `testHeartRateBounds`: hr 45 for 15 s → hrAbnormal; hr 151 for 15 s → hrAbnormal; recover needs 55…145 for 10 s.
  - `testTherapyStop`: `.therapy(.stopped, …)` after warm-up → immediate `.raised(.therapyStop)`; `.running` → recovered.
  - `testTherapyNotStarted`: plug enabled, therapy `.unknown` until t=600 → `.raised(.therapyNotStarted)`; disabled plug → none.
  - `testPlugLost`: `.therapy(.unreachable, nil)` → `.raised(.plugLost)`.
  - `testRemindersDoNotRing`: phone 0.2 not charging → `.raised(.phoneBattery)`, not in `ringing`; ring battery 10 → ringBattery.
  - `testRingDisabled`: `ringEnabled=false` → ring inputs produce nothing.
- [ ] Steps 2–5. Commit `feat(core): alarm engine with hysteresis, warm-up and repeat`.

### Task 7: MonitorSession (orchestrator) + NightLog + Fakes

**Files:** Create `Sources/SleepGuardCore/MonitorSession.swift`, `Log/NightLog.swift`, `Sources/SleepGuardFakes/FakeScenarios.swift`; Test `MonitorSessionTests.swift`, `NightLogTests.swift`

**Interfaces:**
- Consumes: `AlarmEngine`, `TherapyDetector`, `RingReading`, `AlarmSettings`.
- Produces:
  - `public struct MonitorSnapshot: Equatable, Sendable { var isMonitoring: Bool; var lastReading: RingReading?; var lastReadingAt: TimeInterval?; var ringConnected: Bool; var therapy: TherapyState; var watts: Double?; var ringing: [AlarmKind]; var active: [AlarmKind] }`
  - `public enum MonitorAction: Equatable, Sendable { case startAlarmSound(AlarmLevel), stopAlarmSound, notify(title: String, body: String), playRecoveredChime }`
  - `public struct MonitorSession { init(settings: AlarmSettings); mutating func start(at:) ; mutating func stop(at:) -> [MonitorAction]; mutating func ringReading(_ r: RingReading, at:) -> [MonitorAction]; mutating func ringDisconnected(at:) -> [MonitorAction]; mutating func plugSample(watts: Double?, at:) -> [MonitorAction]; mutating func phoneBattery(level:charging:at:) -> [MonitorAction]; mutating func tick(at:) -> [MonitorAction]; mutating func acknowledgeAll(at:) -> [MonitorAction]; var snapshot: MonitorSnapshot; var log: NightLog }` — maps engine events to actions: raised/repeated urgent|warning → `notify` + `startAlarmSound(highest level)`; when `ringing` becomes empty → `stopAlarmSound`; recovered → `notify` + `playRecoveredChime`; reminders → `notify` only. Inputs while not monitoring are ignored.
  - `public struct NightLog: Sendable { init(startedAt: TimeInterval); mutating func append(reading:at:), append(watts:at:), append(event: AlarmEvent, at:); func csv() -> String; var minSpO2: Int?; var events: [(TimeInterval, AlarmEvent)] }` — CSV header `time,spo2,hr,motion,state,watts,event`; times ISO-8601 local formatted by a passed `DateFormatter`-free function `isoString(_ t: TimeInterval, tzOffsetSeconds: Int)`.
  - Fakes: `public struct FakeScenario { static let normalNight: [(TimeInterval, FakeInput)]; static let lowSpO2: …; static let maskOff: … }`, `public enum FakeInput { case ring(RingReading), ringLost, watts(Double?) }`.

- [ ] Step 1: Tests: `testLowSpO2ProducesSoundAndNotify`; `testAcknowledgeStopsSound`; `testRecoveryChime`; `testStopClearsAlarmsAndRestartWarmsUp` (stop → `[.stopAlarmSound]`, snapshot.ringing empty; restart at t → no alarm before t+60); `testPlugErrorsShorterThanWindowDoNotAlarm` (therapy running, nil watts 59 s → none, 60 s → plugLost warning); `testInputsIgnoredWhenNotMonitoring`; `testCsvHeaderAndRow`; `testMinSpO2IgnoresInvalid`; `testFakeScenariosDriveExpectedAlarms` (maskOff → therapyStop raised; lowSpO2 → spo2Low raised; normalNight → none).
- [ ] Steps 2–5. Commit `feat(core): monitor session, night log, fake scenarios`.

### Task 8: iOS app shell + macOS CI + UI test mode

**Files:** Create `project.yml`, `SleepGuard/Resources/Info.plist`, `SleepGuard/App/SleepGuardApp.swift`, `App/AppModel.swift` (`@Observable @MainActor`, owns `MonitorSession`, 1 s tick timer, applies `MonitorAction`s through protocols), `App/Ports.swift`, `Views/MonitorView.swift`, `Views/AlarmOverlay.swift`, `Views/RootView.swift` (TabView 監控 / 紀錄 / 設定), `SleepGuardUITests/SleepGuardUITests.swift`, `.github/workflows/ios.yml`.

**Interfaces:**
- Produces (in `Ports.swift`): `protocol RingSource: AnyObject { var onReading: ((RingReading) -> Void)? {get set}; var onDisconnected: (() -> Void)? {get set}; var onConnected: (() -> Void)? {get set}; func start(); func stop() }`; `protocol PlugSource: AnyObject { var onWatts: ((Double?) -> Void)? {get set}; func start(); func stop() }`; `protocol AlarmOutput: AnyObject { func startAlarm(_ level: AlarmLevel); func stopAlarm(); func chime(); func notify(title: String, body: String) }`; `protocol KeepAliveControl: AnyObject { func begin(); func end() }`; `protocol WatchdogControl: AnyObject { func arm(); func disarm() }`.
- UI test mode: launch argument `-uitest` → AppModel wired to fake ring/plug driven by `FakeScenario` with accelerated clock (env `SCENARIO=lowSpO2|maskOff|normal`) and a recording `AlarmOutput`.
- Info.plist: `UIBackgroundModes` = `bluetooth-central`, `audio`; `NSBluetoothAlwaysUsageDescription` = `睡眠守護需要藍牙連接血氧戒指，整晚讀取血氧與心率。`; `NSLocalNetworkUsageDescription` = `睡眠守護需要連到家中的智慧插座，讀取呼吸器耗電以判斷面罩是否被拔掉。`; `NSAppTransportSecurity/NSAllowsArbitraryLoads = YES`; zh-Hant; portrait.
- Accessibility ids: `startButton`, `stopButton`, `spo2Value`, `hrValue`, `ringStatus`, `therapyStatus`, `alarmOverlay`, `ackButton`.

- [ ] Step 1: UI tests: `testStartShowsReadings` (normal → `spo2Value` shows a number within 5 s); `testLowSpO2ShowsAlarmAndAck` (lowSpO2 → `alarmOverlay` exists, tap `ackButton` → overlay gone); `testMaskOffAlarm` (maskOff → overlay label contains `呼吸器停止送氣`). Generous waits (≥15 s).
- [ ] Step 2: `scripts/ci.sh ios` → FAIL (views missing). Step 3: Implement. Step 4: `scripts/ci.sh ios` → PASS, warnings 0. Step 5: Commit `feat(app): shell, monitor screen, alarm overlay, UI test mode`.

### Task 9: RingClient (CoreBluetooth)

**Files:** Create `SleepGuard/Services/RingClient.swift`

**Interfaces:** Consumes `OxyII`, `FrameAssembler`, `RingReading`; conforms to `RingSource`.
- Behavior (spec §6.2): `CBCentralManager` with restore id `sleepguard.central`; scan with `nil` services (names `S8-AW*`/`T8520*` or advertised service `E8FB0001-…`); remember `identifier` in UserDefaults and try `retrievePeripherals` first; on connect discover service/characteristics, `setNotifyValue(true)` on `E8FB0003`; write `OxyII.liveRequest(seq:)` with `.withoutResponse` on each received frame and from a 1.5 s fallback timer; on disconnect call `onDisconnected` and immediately `connect` again; `willRestoreState` re-attaches.
- [ ] Step 1: No unit test possible without hardware; verification = CI build with 0 warnings + Physical test items P1–P4 (Task 13).
- [ ] Step 2: Implement; `scripts/ci.sh ios` → PASS. Step 3: Commit `feat(app): CoreBluetooth ring client`.

### Task 10: TapoClient (LAN)

**Files:** Create `SleepGuard/Services/TapoClient.swift`, `Services/CredentialStore.swift`

**Interfaces:** Consumes `Klap`, `KlapSession`, `TapoMessages`; conforms to `PlugSource`.
- `protocol PlugTransport { func handshake() async throws; func call(_ m: TapoMethod) async throws -> [UInt8] }` with `KlapTransport(host: String, email: String, password: String)` (URLSession ephemeral, timeout 4 s, cookie `TP_SESSIONID` kept manually, verify handshake1 server hash else throw `TapoError.authFailed`). Add `authFailed` to `TapoError` in Core (Task 4 file) with a test.
- Poll loop every `plugPollSeconds`: `getEnergyUsage`; on `.missingPower` switch permanently to `getCurrentPower`; on any error → re-handshake once then emit `nil`.
- `CredentialStore`: Keychain generic password, service `sleepguard.tapo`, accounts `email`/`password`; host IP in UserDefaults.
- [ ] Step 1: Core test `testAuthFailedEquatable` in TapoMessagesTests; CI core PASS.
- [ ] Step 2: Implement; `scripts/ci.sh ios` → PASS. Step 3: Commit `feat(app): Tapo KLAP client and keychain credentials`.

### Task 11: Alarm audio, keep-alive, watchdog, phone checks

**Files:** Create `SleepGuard/Services/AlarmPlayer.swift`, `Services/KeepAlive.swift`, `Services/Watchdog.swift`, `Services/DeviceChecks.swift`, `SleepGuard/Resources/alarm.wav`, `Resources/chime.wav`, `Resources/silence.wav`, `scripts/make_sounds.py`

**Interfaces:**
- `AlarmPlayer: AlarmOutput` — session category `.playback` (no mixWithOthers while alarming), loop `alarm.wav` at volume 1.0; notifications via `UNUserNotificationCenter` (request auth on first start); observes `AVAudioSession.interruptionNotification` (on `.ended` reactivate and resume) and `routeChangeNotification`.
- `KeepAlive: KeepAliveControl` — loops `silence.wav` at volume 0 with `.mixWithOthers` while monitoring; restarts after interruption.
- `Watchdog: WatchdogControl` — every 30 s replace pending notification id `sleepguard.watchdog` with trigger 180 s, title `⚠️ 睡眠守護已停止運作`, body `請立刻打開 App 確認監控狀態。`; `disarm` removes it.
- `DeviceChecks` — `struct PreflightItem { title: String; ok: Bool }`; `func preflight() -> [PreflightItem]` covering: 充電中, 媒體音量 ≥ 50%, 輸出為手機喇叭, 藍牙已開, 通知已允許, 簽章到期日（> 2 天）from `embedded.mobileprovision` `ExpirationDate`; plus static reminders (ViHealth 已關閉, 呼吸器 SmartStop 已開, 睡眠專注模式允許本 App, Tapo 第三方相容性已開).
- `make_sounds.py`: alarm = alternating 880/1320 Hz 0.25 s each for 3 s, 44.1 kHz mono 16-bit; chime = 660→990 Hz 0.6 s; silence = 1 s zeros.
- [ ] Step 1: Core already covers decisions; verification = CI build 0 warnings + Physical P5–P9.
- [ ] Step 2: Implement + wire into AppModel (`start` → keepAlive.begin, watchdog.arm, ring/plug start; `stop` → reverse; phone battery observed via `UIDevice.batteryLevelDidChangeNotification` → `session.phoneBattery`). CI PASS. Step 3: Commit `feat(app): alarm audio, keep-alive, watchdog, preflight`.

### Task 12: Settings, history, calibration screens

**Files:** Create `SleepGuard/Views/SettingsView.swift`, `Views/PlugSetupView.swift`, `Views/CalibrationView.swift`, `Views/HistoryView.swift`, `Views/PreflightView.swift`, `Views/HelpView.swift`, `SleepGuard/Services/SettingsStore.swift`, `Services/LogStore.swift`

**Interfaces:**
- `SettingsStore` persists `AlarmSettings` JSON in UserDefaults key `alarmSettings`.
- `LogStore` writes each night's `NightLog.csv()` to `Documents/nights/<yyyyMMdd-HHmm>.csv` on stop and every 5 min; prunes beyond `logRetentionNights`; History lists nights (date, min SpO2, event count) with `ShareLink` export.
- Calibration: shows live watts + rolling 60 s mean; button 「以目前為送氣中」 sets `stopWatts = max(0.5, mean*0.3)`, `runWatts = max(stopWatts+1, mean*0.6)`.
- Preflight sheet shown on 開始監控; user can start anyway.
- Help page text: not a medical device; SmartStop must be on; mask under blanket is not detectable → rely on SpO2 alarm; don't swipe the app away; keep phone charging.
- UI test: `testSettingsPersist` (change spo2Low stepper to 89, relaunch → 89).
- [ ] Steps: test → CI FAIL → implement → CI PASS → commit `feat(app): settings, plug setup, calibration, history, preflight`.

### Task 13: Icon, docs, physical test plan

**Files:** Create `design/icon/make_icon.py`, `SleepGuard/Resources/Assets.xcassets/AppIcon.appiconset/*`, `docs/PhysicalDeviceTestPlan.md`, update `README.md`
- Physical plan items: P1 first connect to ring; P2 locked screen 30 min continuous readings; P3 ring removed → 戒指脫落 ≤ 35 s; P4 walk out of range → 戒指斷線, back → auto reconnect; P5 silent switch on → alarm still audible; P6 incoming call during monitoring → keep-alive resumes; P7 swipe app away → watchdog notification within ~3.5 min; P8 Bluetooth headphones connected → route warning; P9 low battery reminder; P10 Tapo setup + live watts; P11 calibration; P12 SmartStop mask-off → 呼吸器停止送氣 alarm; P13 full night log export.
- [ ] Build passes; commit `docs: physical device test plan, icon`.

### Task 14: Whole-branch review and ipa
- [ ] Dispatch read-only reviewer (most capable model) over full repo vs spec; Critical/Important → failing test first → fix.
- [ ] `scripts/ci.sh core` and `scripts/ci.sh ios` both green; record test counts; `python scripts/download_ipa.py` → `dist/SleepGuard-v<N>.ipa`.
- [ ] Update `docs/superpowers/progress.md` status DONE.
