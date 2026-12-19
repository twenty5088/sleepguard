import Foundation
import XCTest
@testable import SleepGuardCore

/// 監控中可以暫時關掉某個來源的警報聲（Kevin 2026-12-19）：關掉時不響、不通知、照樣記錄；時間到自動恢復。
final class SoundSilenceTests: XCTestCase {
    private func low(_ spo2: Int = 80) -> RingReading { RingReading(state: 1, spo2: spo2, motion: 10, heartRate: 80, battery: 80) }

    private func titles(_ out: [MonitorAction]) -> [String] {
        out.compactMap { if case .notify(let t, _) = $0 { return t } else { return nil } }
    }

    private func hasSound(_ out: [MonitorAction]) -> Bool {
        out.contains { if case .startAlarmSound = $0 { return true } else { return false } }
    }

    private func ringSession() -> MonitorSession {
        var s = MonitorSession(settings: AlarmSettings())
        s.start(at: 0)
        return s
    }

    // MARK: 關聲音計時

    func testTimedSilenceExpires() {
        var m = SoundSilencer()
        m.silence(["ring"], for: .minutes30, at: 1000)
        XCTAssertTrue(m.isSilenced("ring"))
        XCTAssertFalse(m.isSilenced("plug"))
        XCTAssertEqual(m.endsAt("ring"), 2800)
        XCTAssertFalse(m.expire(at: 2799))
        XCTAssertTrue(m.expire(at: 2800))
        XCTAssertFalse(m.isSilenced("ring"))
    }

    func testHourAndUntilStop() {
        var m = SoundSilencer()
        m.silence(["a"], for: .hour1, at: 0)
        m.silence(["b"], for: .untilStop, at: 0)
        XCTAssertEqual(m.endsAt("a"), 3600)
        XCTAssertNil(m.endsAt("b"))
        XCTAssertTrue(m.expire(at: 1_000_000))
        XCTAssertFalse(m.isSilenced("a"))
        XCTAssertTrue(m.isSilenced("b"))
        m.reset()
        XCTAssertFalse(m.isSilenced("b"))
    }

    func testRestoreOnlyThatSource() {
        var m = SoundSilencer()
        m.silence(["a", "b"], for: .hour1, at: 0)
        m.restore(["a"])
        XCTAssertFalse(m.isSilenced("a"))
        XCTAssertTrue(m.isSilenced("b"))
    }

    func testOnlyAdultsSkipConfirm() {
        XCTAssertFalse(RingWearer.needsSilenceConfirm(name: "Kevin"))
        XCTAssertFalse(RingWearer.needsSilenceConfirm(name: "太太"))
        XCTAssertTrue(RingWearer.needsSilenceConfirm(name: "兒子"))
        XCTAssertTrue(RingWearer.needsSilenceConfirm(name: "ResMed 111111"))
        XCTAssertTrue(RingWearer.needsSilenceConfirm(name: nil))
    }

    // MARK: 監控核心

    func testSilencingWhileRingingStopsSoundAndKeepsActive() {
        var s = ringSession()
        for t in 100...130 { _ = s.ringReading(low(), at: Double(t)) }
        XCTAssertTrue(s.snapshot.ringing.contains(.spo2Crit))
        let out = s.setSilenced(AlarmKind.ringKinds, at: 131)
        XCTAssertTrue(out.contains(.stopAlarmSound))
        XCTAssertTrue(s.snapshot.ringing.isEmpty)
        XCTAssertTrue(s.snapshot.active.contains(.spo2Crit))
    }

    func testSilencedAlarmIsLoggedButNotNotified() {
        var s = ringSession()
        _ = s.setSilenced(AlarmKind.ringKinds, at: 1)
        var out: [MonitorAction] = []
        for t in 100...130 { out += s.ringReading(low(), at: Double(t)) }
        XCTAssertTrue(titles(out).isEmpty)
        XCTAssertFalse(hasSound(out))
        XCTAssertTrue(s.log.csv().contains("silent:spo2Crit"))
    }

    func testRestoringRingsAtOnceWhenStillAbnormal() {
        var s = ringSession()
        _ = s.setSilenced(AlarmKind.ringKinds, at: 1)
        for t in 100...130 { _ = s.ringReading(low(), at: Double(t)) }
        let out = s.setSilenced([], at: 131)
        XCTAssertTrue(hasSound(out))
        XCTAssertTrue(titles(out).contains(AlarmKind.spo2Crit.title))
        XCTAssertTrue(s.snapshot.ringing.contains(.spo2Crit))
        XCTAssertEqual(s.snapshot.ringingSince[.spo2Crit], 131)
        let csv = s.log.csv()
        XCTAssertTrue(csv.contains("sound-off:ring"))
        XCTAssertTrue(csv.contains("sound-on:ring"))
        XCTAssertTrue(csv.contains("raised:spo2Crit"))
    }

    func testRestoringIsQuietWhenRecovered() {
        var s = ringSession()
        _ = s.setSilenced(AlarmKind.ringKinds, at: 1)
        for t in 100...130 { _ = s.ringReading(low(), at: Double(t)) }
        for t in 131...200 { _ = s.ringReading(low(97), at: Double(t)) }
        XCTAssertEqual(s.setSilenced([], at: 201), [])
        XCTAssertTrue(s.snapshot.ringing.isEmpty)
    }

    func testSilencedRingDoesNotSilencePlug() {
        var settings = AlarmSettings(); settings.plugEnabled = true
        var s = MonitorSession(settings: settings)
        s.start(at: 0)
        _ = s.setSilenced(AlarmKind.ringKinds, at: 0)
        for t in 0...100 { _ = s.plugSample(watts: 20, at: Double(t)) }
        var out: [MonitorAction] = []
        for t in 101...140 { out += s.plugSample(watts: 0, at: Double(t)) }
        XCTAssertTrue(hasSound(out))
    }

    /// 按「我知道了」只確認有在響的；被關掉聲音的那個恢復聲音時仍要響。
    func testAcknowledgeDoesNotSwallowSilencedAlarm() {
        var settings = AlarmSettings(); settings.plugEnabled = true
        var s = MonitorSession(settings: settings)
        s.start(at: 0)
        _ = s.setSilenced(AlarmKind.ringKinds, at: 0)
        for t in 0...100 { _ = s.plugSample(watts: 20, at: Double(t)) }
        for t in 101...140 {
            _ = s.plugSample(watts: 0, at: Double(t))
            _ = s.ringReading(low(), at: Double(t))
        }
        _ = s.acknowledgeAll(at: 141)
        XCTAssertTrue(s.snapshot.ringing.isEmpty)
        XCTAssertTrue(hasSound(s.setSilenced([], at: 142)))
        XCTAssertTrue(s.snapshot.ringing.contains(.spo2Crit))
    }

    func testRecordOnlySourceStaysSilentAfterRestore() {
        var s = MonitorSession(settings: AlarmSettings(), muted: AlarmKind.ringKinds)
        s.start(at: 0)
        _ = s.setSilenced(AlarmKind.ringKinds, at: 1)
        for t in 100...130 { _ = s.ringReading(low(), at: Double(t)) }
        XCTAssertFalse(hasSound(s.setSilenced([], at: 131)))
        XCTAssertTrue(s.snapshot.ringing.isEmpty)
    }

    func testStartClearsSilence() {
        var s = ringSession()
        _ = s.setSilenced(AlarmKind.ringKinds, at: 1)
        _ = s.stop(at: 2)
        s.start(at: 1000)
        XCTAssertTrue(s.silenced.isEmpty)
        var out: [MonitorAction] = []
        for t in 1100...1130 { out += s.ringReading(low(), at: Double(t)) }
        XCTAssertTrue(hasSound(out))
    }
}
