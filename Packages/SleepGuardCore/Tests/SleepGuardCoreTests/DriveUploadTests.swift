import Foundation
import XCTest
@testable import SleepGuardCore

final class DriveUploadTests: XCTestCase {
    private func json(_ d: Data) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]
    }

    // MARK: 設定

    func testConfigTrimsAndRequiresHttps() {
        let c = UploadConfig(enabled: true, method: .appsScript, url: " https://x/exec \n", key: " k ")
        XCTAssertTrue(c.isReady)
        XCTAssertEqual(c.trimmedURL, "https://x/exec")
        XCTAssertEqual(c.trimmedKey, "k")
        XCTAssertFalse(UploadConfig(enabled: true, method: .appsScript, url: "http://x/exec", key: "k").isReady)
        XCTAssertFalse(UploadConfig(enabled: false, method: .appsScript, url: "https://x/exec", key: "k").isReady)
        XCTAssertFalse(UploadConfig(enabled: true, method: .appsScript, url: "https://x/exec", key: "  ").isReady)
        XCTAssertFalse(UploadConfig().isReady)
    }

    // MARK: 請求

    func testUploadBodyFields() {
        let csv = "time,spo2,hr,motion,state,watts,event\n2026-12-11T03:02:47+08:00,,,,,10.9,呼吸器\n"
        let o = json(DriveUpload.uploadBody(key: "k", name: "20261211-0302", csv: csv))
        XCTAssertEqual(o["key"] as? String, "k")
        XCTAssertEqual(o["action"] as? String, "upload")
        XCTAssertEqual(o["name"] as? String, "20261211-0302.csv")
        let data = (o["data"] as? String).flatMap { Data(base64Encoded: $0) }
        XCTAssertEqual(data.flatMap { String(data: $0, encoding: .utf8) }, csv)
    }

    func testPingBody() {
        let o = json(DriveUpload.pingBody(key: "k"))
        XCTAssertEqual(o["key"] as? String, "k")
        XCTAssertEqual(o["action"] as? String, "ping")
        XCTAssertNil(o["data"])
    }

    // MARK: 回覆

    func testReplyMapping() {
        XCTAssertEqual(DriveUpload.reply(status: 200, body: Data(#"{"ok":true}"#.utf8)), .ok)
        XCTAssertEqual(DriveUpload.reply(status: 200, body: Data(#"{"ok":true,"size":12}"#.utf8)), .ok)
        XCTAssertEqual(DriveUpload.reply(status: 200, body: Data(#"{"ok":false,"error":"bad key"}"#.utf8)), .failed("金鑰錯誤"))
        XCTAssertEqual(DriveUpload.reply(status: 200, body: Data(#"{"ok":false,"error":"bad name"}"#.utf8)), .failed("bad name"))
        XCTAssertEqual(DriveUpload.reply(status: nil, body: nil), .failed("網路無法連線"))
    }

    func testHtmlReplyIsFailure() {
        let bad = DriveUploadReplyText.badFormat
        XCTAssertEqual(bad, "回應格式不對（請確認部署權限為『任何人』）")
        XCTAssertEqual(DriveUpload.reply(status: 200, body: Data("<html><body>Sign in</body></html>".utf8)), .failed(bad))
        XCTAssertEqual(DriveUpload.reply(status: 500, body: Data("{}".utf8)), .failed(bad))
        XCTAssertEqual(DriveUpload.reply(status: 200, body: Data("[1,2]".utf8)), .failed(bad))
        XCTAssertEqual(DriveUpload.reply(status: 200, body: Data("{}".utf8)), .failed(bad))
    }

    // MARK: 排程

    /// Kevin 2026-12-11：每 5 分鐘存一次檔，存完就上傳（上傳間隔＝存檔間隔）。
    func testSchedulerInterval() {
        XCTAssertEqual(NightLog.saveIntervalSeconds, 300)
        XCTAssertEqual(DriveUpload.intervalSeconds, NightLog.saveIntervalSeconds)
        var s = UploadScheduler()
        s.reset(at: 0)
        XCTAssertFalse(s.begin(at: 299))
        XCTAssertTrue(s.begin(at: 300))
        s.finish()
        XCTAssertFalse(s.begin(at: 599))
        XCTAssertTrue(s.begin(at: 600))
    }

    func testInFlightBlocksNewAttempt() {
        var s = UploadScheduler()
        s.reset(at: 0)
        XCTAssertTrue(s.begin(at: 600))
        XCTAssertFalse(s.begin(at: 5000))
        XCTAssertFalse(s.beginNow())
        s.finish()
        XCTAssertTrue(s.beginNow())
    }

    // MARK: 補傳

    func testPendingOnlyRecentTwoAndNewerThanUpload() {
        let nights: [(name: String, endedAt: Double)] = [("c", 100), ("a", 300), ("b", 200)]
        XCTAssertEqual(DriveUpload.pending(nights: nights, uploaded: ["a": 400, "b": 150]), ["b"])
        XCTAssertEqual(DriveUpload.pending(nights: nights, uploaded: [:]), ["a", "b"])
        XCTAssertEqual(DriveUpload.pending(nights: [], uploaded: [:]), [])
    }

    // MARK: 狀態文字

    func testStatusText() {
        let t = NightLog.parseISO("2026-12-11T03:12:30+08:00")!
        XCTAssertEqual(DriveUpload.statusText(.ok, at: t, tzOffsetSeconds: 28800, isPing: true), "連線成功")
        XCTAssertEqual(DriveUpload.statusText(.failed("金鑰錯誤"), at: t, tzOffsetSeconds: 28800, isPing: true),
                       "連線失敗：金鑰錯誤")
        XCTAssertEqual(DriveUpload.statusText(.ok, at: t, tzOffsetSeconds: 28800, isPing: false), "上次上傳 03:12 成功")
        XCTAssertEqual(DriveUpload.statusText(.failed("網路無法連線"), at: t, tzOffsetSeconds: 28800, isPing: false),
                       "上次上傳 03:12 失敗：網路無法連線")
    }

    /// 審查 Important 1：上一輪還在傳時按停止，等那輪結束後要馬上再傳一次（最後一段紀錄不能漏）。
    func testStopDuringFlightRunsAgainAfterFinish() {
        var s = UploadScheduler()
        s.reset(at: 0)
        XCTAssertTrue(s.begin(at: 600))
        XCTAssertFalse(s.beginOrQueue())   // 正在傳：不疊加，但排隊
        XCTAssertTrue(s.finish())          // 結束時告訴呼叫端「再傳一次」
        XCTAssertFalse(s.beginNow())       // 再傳那次仍算進行中
        XCTAssertFalse(s.finish())         // 沒有排隊了
        XCTAssertTrue(s.beginNow())
    }

    /// 審查 Minor 1（升級）：開始監測的 reset 不能清掉進行中的上傳，否則會疊加。
    func testResetKeepsInFlight() {
        var s = UploadScheduler()
        s.reset(at: 0)
        XCTAssertTrue(s.begin(at: 600))
        s.reset(at: 700)
        XCTAssertFalse(s.beginNow())
        XCTAssertFalse(s.begin(at: 1300))
        XCTAssertFalse(s.finish())
        XCTAssertTrue(s.begin(at: 1300))
    }
}
