import Foundation
import XCTest
@testable import SleepGuardCore
import SleepGuardFakes

/// 每個來源各自「響警報／只記錄」、來源名稱前綴、混音挑選（設計 2026-12-12-per-source-alarms）。
final class PerSourceAlarmTests: XCTestCase {
    func r(_ spo2: Int) -> RingReading { RingReading(state: 1, spo2: spo2, motion: 10, heartRate: 80, battery: 80) }

    func notifyTitles(_ out: [MonitorAction]) -> [String] {
        out.compactMap { if case .notify(let t, _) = $0 { return t } else { return nil } }
    }

    func hasSound(_ out: [MonitorAction]) -> Bool {
        out.contains { if case .startAlarmSound = $0 { return true } else { return false } }
    }

    /// 照情境腳本餵 session，回傳全部動作。
    func run(_ s: inout MonitorSession, _ scenario: [FakeStep]) -> [MonitorAction] {
        var out: [MonitorAction] = []
        var i = 0
        for t in 0...FakeScenario.duration {
            while i < scenario.count, scenario[i].time <= TimeInterval(t) {
                switch scenario[i].input {
                case .ring(let reading): out += s.ringReading(reading, at: scenario[i].time)
                case .ringLost: out += s.ringDisconnected(at: scenario[i].time)
                case .watts(let w): out += s.plugSample(watts: w, at: scenario[i].time)
                case .cpap(let c): out += s.cpapSample(c, at: scenario[i].time)
                }
                i += 1
            }
            out += s.tick(at: TimeInterval(t))
        }
        return out
    }

    func testLegacySettingsDecodeKeepsSounds() throws {
        let json = #"{"urgentSound":"birds","warningSound":"bell"}"#
        let s = try JSONDecoder().decode(AlarmSettings.self, from: Data(json.utf8))
        XCTAssertEqual(s.ringAlarm, SourceAlarm(alarms: true, urgentSound: .birds, warningSound: .bell))
        XCTAssertEqual(s.plugAlarm, SourceAlarm(alarms: true, urgentSound: .birds, warningSound: .bell))
        let back = try JSONDecoder().decode(AlarmSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back, s)
    }

    func testSourceAlarmSoundByLevel() {
        let a = SourceAlarm(alarms: true, urgentSound: .siren, warningSound: .bell)
        XCTAssertEqual(a.sound(for: .urgent), .siren)
        XCTAssertEqual(a.sound(for: .warning), .bell)
    }

    func testMutedRingLogsButNeverRings() {
        var s = MonitorSession(settings: AlarmSettings(), muted: AlarmKind.ringKinds)
        s.start(at: 0)
        var out: [MonitorAction] = []
        for t in 100...130 { out += s.ringReading(r(80), at: TimeInterval(t)) }
        XCTAssertTrue(notifyTitles(out).isEmpty)
        XCTAssertFalse(hasSound(out))
        XCTAssertTrue(s.snapshot.ringing.isEmpty)
        XCTAssertTrue(s.snapshot.active.contains(.spo2Crit))
        XCTAssertTrue(s.log.csv().contains("silent:spo2Crit"))
        XCTAssertTrue(s.log.events.isEmpty)
        // 恢復也只寫紀錄，不響恢復提示。
        out = []
        for t in 131...160 { out += s.ringReading(r(97), at: TimeInterval(t)) }
        XCTAssertFalse(out.contains(.playRecoveredChime))
        XCTAssertTrue(notifyTitles(out).isEmpty)
        XCTAssertTrue(s.log.csv().contains("silent-recovered:spo2Crit"))
    }

    func testMutedRingDoesNotSilencePlug() {
        var settings = AlarmSettings(); settings.plugEnabled = true
        var s = MonitorSession(settings: settings, muted: AlarmKind.ringKinds)
        s.start(at: 0)
        for t in 0...100 { _ = s.plugSample(watts: 20, at: TimeInterval(t)) }
        var out: [MonitorAction] = []
        for t in 101...140 { out += s.plugSample(watts: 0, at: TimeInterval(t)) }
        XCTAssertTrue(out.contains(.startAlarmSound(.urgent)))
        XCTAssertTrue(s.snapshot.ringing.contains(.therapyStop))
        XCTAssertNotNil(s.snapshot.ringingSince[.therapyStop])
    }

    func testLabelPrefixesNotification() {
        var s = MonitorSession(settings: AlarmSettings().cpapSession, label: "Kevin")
        s.start(at: 0)
        let out = run(&s, FakeScenario.cpapStop)
        XCTAssertTrue(notifyTitles(out).contains("Kevin：呼吸器停止治療（可能拔面罩）"), "\(notifyTitles(out))")
        XCTAssertTrue(s.snapshot.ringing.contains(.cpapStopped))
        XCTAssertNotNil(s.snapshot.ringingSince[.cpapStopped])
    }

    func testRecordOnlyMachineSessionNeverRings() {
        let m = CpapMachine(id: "x", name: "太太", bleName: "ResMed 989519", alarms: false)
        var s = MonitorSession(settings: AlarmSettings().cpapSession, muted: m.mutedKinds, label: m.name)
        s.start(at: 0)
        let out = run(&s, FakeScenario.cpapStop)
        XCTAssertFalse(hasSound(out))
        XCTAssertTrue(notifyTitles(out).isEmpty)
        XCTAssertTrue(s.snapshot.active.contains(.cpapStopped))
        XCTAssertTrue(s.log.csv().contains("silent:cpapStopped"))
    }

    func testSessionSettingsSplit() {
        // 血氧門檻改成分人（電腦中繼設計）：主監控用今晚配戴者的門檻。
        var s = AlarmSettings(); s.plugEnabled = true; s.cpapEnabled = true
        s.thresholds[s.ringWearer] = SpO2Thresholds(low: 88, lowSeconds: 10, crit: 85, critSeconds: 5)
        XCTAssertFalse(s.mainSession.cpapEnabled)
        XCTAssertTrue(s.mainSession.plugEnabled)
        XCTAssertEqual(s.mainSession.spo2Low, 88)
        XCTAssertTrue(s.cpapSession.cpapEnabled)
        XCTAssertFalse(s.cpapSession.ringEnabled)
        XCTAssertFalse(s.cpapSession.plugEnabled)
    }

    func testMainMutedRules() {
        var s = AlarmSettings()
        XCTAssertEqual(s.mainMuted(anyAlarmOn: true), [])
        s.ringAlarm.alarms = false
        let m = s.mainMuted(anyAlarmOn: true)
        XCTAssertTrue(m.isSuperset(of: AlarmKind.ringKinds))
        XCTAssertTrue(m.isDisjoint(with: AlarmKind.plugKinds))
        XCTAssertTrue(s.mainMuted(anyAlarmOn: false).contains(.phoneBattery))
    }

    func testAnyAlarmOn() {
        var s = AlarmSettings(); s.ringEnabled = true; s.plugEnabled = false
        var m = CpapMachines()
        XCTAssertTrue(s.anyAlarmOn(machines: m))
        s.ringAlarm.alarms = false
        XCTAssertFalse(s.anyAlarmOn(machines: m))
        _ = m.upsert(id: "a", bleName: "ResMed 1")   // 第一台預設響警報
        XCTAssertTrue(s.anyAlarmOn(machines: m))
        m.setAlarms("a", on: false)
        s.plugEnabled = true
        XCTAssertTrue(s.anyAlarmOn(machines: m))
    }

    func testNightChartParsesSilent() {
        let csv = """
        time,spo2,hr,motion,state,watts,event
        2026-12-12T22:00:00+08:00,,,,,,silent:cpapMaskOff
        2026-12-12T22:00:05+08:00,,,,,,raised:spo2Low SpO2 89%
        """
        let chart = NightChart.parse(csv: csv, settings: AlarmSettings())
        XCTAssertEqual(chart.alarms.count, 2)
        XCTAssertEqual(chart.alarms.first { $0.kind == .cpapMaskOff }?.silent, true)
        XCTAssertEqual(chart.alarms.first { $0.kind == .spo2Low }?.silent, false)
    }

    func testUploadReadyByMethod() {
        var c = UploadConfig(enabled: true)
        XCTAssertEqual(c.method, .folder)
        XCTAssertFalse(c.isReady)
        c.folderName = "紀錄"
        XCTAssertTrue(c.isReady)
        c.enabled = false
        XCTAssertFalse(c.isReady)
        var a = UploadConfig(enabled: true, url: "https://x/exec", key: "k")
        a.method = .appsScript
        XCTAssertTrue(a.isReady)
        a.url = "http://x/exec"
        XCTAssertFalse(a.isReady)
    }
}

final class AlarmMixerTests: XCTestCase {
    func a(_ src: String, _ k: AlarmKind, _ since: Double, _ sound: AlarmSound = .classic) -> RingingAlarm {
        RingingAlarm(source: src, kind: k, since: since, sound: sound)
    }

    func testUrgentBeatsEarlierWarning() {
        let w = a("戒指", .ringOff, 10, .bell)
        let u = a("兒子", .cpapMaskOff, 50, .siren)
        XCTAssertEqual(AlarmMixer.pick([w, u]), u)
    }

    func testSameLevelEarliestWins() {
        let k = a("Kevin", .cpapStopped, 30, .birds)
        let s = a("兒子", .cpapMaskOff, 20, .siren)
        XCTAssertEqual(AlarmMixer.pick([k, s]), s)
    }

    func testPicksOnlyStillRinging() {
        // 兩個都響過、按「我知道了」後只有太太那台重響：清單只剩它，就播它的聲音。
        let wife = a("太太", .cpapStopped, 400, .marimba)
        XCTAssertEqual(AlarmMixer.pick([wife]), wife)
    }

    func testEmptyIsNil() {
        XCTAssertNil(AlarmMixer.pick([]))
    }
}
