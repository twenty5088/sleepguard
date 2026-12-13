import Foundation
import XCTest
@testable import SleepGuardCore

/// 電腦中繼的通訊格式（虛構序號 100001／100002，虛構數值）。
final class HubStateTests: XCTestCase {
    static func snapshotJSON(now: Double = 1_765_600_000, t: Double = 1_765_599_998) -> Data {
        Data("""
        {"v":1,"now":\(now),"machines":[
          {"tag":"100001","name":"Kevin","status":"streaming","statusText":"送氣中",
           "batches":[{"t":\(t),"params":{"data":[{"_MKF":[8.0,8.2]},{"_LKF":[0.1,0.2]}],"intervalMs":2000}}],
           "report":{"result":{"_OUD":372,"_PIN":2.4},"readAt":1765599000.0}},
          {"tag":"100002","name":"太太","status":"offline","statusText":"電腦連不到這台","batches":[],"report":null}
        ]}
        """.utf8)
    }

    func testDecodeSnapshot() throws {
        let s = try HubSnapshot.decode(Self.snapshotJSON())
        XCTAssertEqual(s.now, 1_765_600_000)
        XCTAssertEqual(s.machines.map(\.tag), ["100001", "100002"])
        let k = s.machines[0]
        XCTAssertEqual(k.name, "Kevin")
        XCTAssertEqual(k.status, .streaming)
        XCTAssertEqual(k.statusText, "送氣中")
        XCTAssertEqual(k.batches.count, 1)
        XCTAssertEqual(k.batches[0].samples.count, 2)
        XCTAssertEqual(k.batches[0].samples.last?.sample.maskPressure, 8.2)
        XCTAssertEqual(k.batches[0].samples.first?.ageSeconds, 2)
        XCTAssertEqual(k.report?.usageMinutes, 372)
        XCTAssertEqual(k.report?.ahi, 2.4)
        XCTAssertEqual(k.reportReadAt, 1_765_599_000)
        XCTAssertEqual(s.machines[1].status, .offline)
        XCTAssertNil(s.machines[1].report)
    }

    func testDecodeRejectsGarbage() {
        XCTAssertThrowsError(try HubSnapshot.decode(Data("[]".utf8))) { XCTAssertEqual($0 as? HubError, .badReply) }
    }

    func testFeedDedups() throws {
        var feed = HubFeed()
        XCTAssertEqual(feed.since, 0)
        let s = try HubSnapshot.decode(Self.snapshotJSON())
        let first = feed.accept(s)
        XCTAssertEqual(first["100001"]?.map(\.sample.maskPressure), [8.0, 8.2])
        XCTAssertEqual(first["100001"]?.map(\.t), [1_765_599_996, 1_765_599_998])
        XCTAssertEqual(feed.since, 1_765_599_998)
        XCTAssertTrue(feed.accept(s)["100001", default: []].isEmpty)
        let later = try HubSnapshot.decode(Self.snapshotJSON(now: 1_765_600_002, t: 1_765_600_000))
        XCTAssertEqual(feed.accept(later)["100001"]?.count, 2)
    }

    func testFeedResetsWhenHubClockGoesBack() throws {
        var feed = HubFeed()
        _ = feed.accept(try HubSnapshot.decode(Self.snapshotJSON()))
        // 電腦校時往回 1 小時：新資料的時間比上次還早。
        let back = try HubSnapshot.decode(Self.snapshotJSON(now: 1_765_596_400, t: 1_765_596_398))
        XCTAssertEqual(feed.accept(back)["100001"]?.count, 2)
        XCTAssertEqual(feed.since, 1_765_596_398)
    }

    /// 100001 一台、多個批次（每批 2 筆：年齡 2 秒、0 秒）。
    static func batchesJSON(now: Double, ts: [Double]) -> Data {
        let batches = ts.map { #"{"t":\#($0),"params":{"data":[{"_MKF":[8.0,8.2]}],"intervalMs":2000}}"# }.joined(separator: ",")
        return Data(#"{"v":1,"now":\#(now),"machines":[{"tag":"100001","name":"A","status":"streaming","statusText":"","batches":[\#(batches)],"report":null}]}"#.utf8)
    }

    /// 電腦時鐘往回跳、緩衝區還留著跳之前（現在看來是「未來」）的批次：只收新的，之後也不可重播舊批次。
    func testFeedSkipsFutureBatchesAfterClockJump() throws {
        var feed = HubFeed()
        _ = feed.accept(try HubSnapshot.decode(Self.snapshotJSON()))
        let mixed = try HubSnapshot.decode(Self.batchesJSON(now: 1_765_596_400, ts: [1_765_596_398, 1_765_599_998]))
        XCTAssertEqual((feed.accept(mixed)["100001"] ?? []).map(\.t), [1_765_596_396, 1_765_596_398])
        XCTAssertEqual(feed.since, 1_765_596_398)
        let next = try HubSnapshot.decode(Self.batchesJSON(now: 1_765_596_402, ts: [1_765_596_398, 1_765_596_402, 1_765_599_998]))
        XCTAssertEqual((feed.accept(next)["100001"] ?? []).map(\.t), [1_765_596_400, 1_765_596_402])
    }

    /// 電腦緩衝區裡超過 10 秒的舊樣本不當成「現在」的數值。
    func testRecentDropsOldSamples() throws {
        var feed = HubFeed()
        let snap = try HubSnapshot.decode(Self.batchesJSON(now: 1_765_600_000, ts: [1_765_599_970, 1_765_600_000]))
        let list = feed.accept(snap)["100001"] ?? []
        XCTAssertEqual(list.count, 4)
        XCTAssertEqual(HubFeed.recent(list, now: snap.now).count, 2)
    }

    func testWrongPasswordIsAuthFailure() throws {
        let box = try HubCrypto.seal(Self.snapshotJSON(), keys: HubKeys(password: "right"))
        XCTAssertThrowsError(try HubCrypto.open(box, keys: HubKeys(password: "wrong"))) { XCTAssertEqual($0 as? HubError, .auth) }
    }

    func testLocationDecode() throws {
        let keys = HubKeys(password: "test-pass")
        let box = try HubCrypto.seal(Data(#"{"tunnel":"https://abc.trycloudflare.com","lan":"http://192.168.0.9:8765","at":1765600000}"#.utf8), keys: keys)
        let loc = try HubLocation.decode(gistContent: #"{"v":1,"box":"\#(box)"}"#, keys: keys)
        XCTAssertEqual(loc, HubLocation(tunnel: "https://abc.trycloudflare.com", lan: "http://192.168.0.9:8765", at: 1_765_600_000))
        XCTAssertThrowsError(try HubLocation.decode(gistContent: "{}", keys: keys)) { XCTAssertEqual($0 as? HubError, .badReply) }
    }

    func testGistFileContentFromAPI() {
        let api = Data(#"{"id":"x","files":{"sleepguard_hub.json":{"content":"{\"v\":1,\"box\":\"QQ==\"}"}}}"#.utf8)
        XCTAssertEqual(HubLocation.gistFileContent(api), #"{"v":1,"box":"QQ=="}"#)
        XCTAssertNil(HubLocation.gistFileContent(Data(#"{"files":{}}"#.utf8)))
    }

    func testRouteOrder() {
        let loc = HubLocation(tunnel: "https://t", lan: "http://b", at: 0)
        XCTAssertEqual(HubRoute.order(savedLAN: "http://a", location: loc), ["http://a", "http://b", "https://t"])
        XCTAssertEqual(HubRoute.order(savedLAN: "http://b", location: loc), ["http://b", "https://t"])
        XCTAssertEqual(HubRoute.order(savedLAN: "http://a", location: nil), ["http://a"])
        XCTAssertEqual(HubRoute.order(savedLAN: " ", location: HubLocation(tunnel: nil, lan: "", at: 0)), [])
        XCTAssertEqual(HubRoute.order(savedLAN: "http://a/", location: HubLocation(tunnel: nil, lan: "http://a", at: 0)), ["http://a"])
    }
}
