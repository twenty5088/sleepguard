import XCTest
@testable import SleepGuardCore

final class OxyIITests: XCTestCase {
    /// 2026-12-04 實測回覆酬載前 14 bytes（見 docs/reference/o2ring-s-samples.md）＋10 bytes 補零＋PPG 樣本數 0。
    static let samplePayload: [UInt8] = hex("AD0100000201622D58000000004D") + [UInt8](repeating: 0, count: 10) + [0x00, 0x00]

    static func hex(_ s: String) -> [UInt8] {
        var out: [UInt8] = []
        var i = s.startIndex
        while i < s.endIndex {
            let j = s.index(i, offsetBy: 2)
            out.append(UInt8(s[i..<j], radix: 16)!)
            i = j
        }
        return out
    }

    /// 組一個裝置→App 的回覆封包（flag 0x01）。
    static func replyFrame(opcode: UInt8 = 0x04, seq: UInt8 = 0, payload: [UInt8], corruptCRC: Bool = false) -> [UInt8] {
        let len = payload.count
        var f: [UInt8] = [0xA5, opcode, ~opcode, 0x01, seq, UInt8(len & 0xFF), UInt8(len >> 8)] + payload
        var crc = OxyII.crc8(f)
        if corruptCRC { crc ^= 0xFF }
        f.append(crc)
        return f
    }

    func testCrcKnownVector() {
        XCTAssertEqual(OxyII.crc8([0xA5, 0xE1, 0x1E, 0x00, 0x02, 0x00, 0x00]), 0xBF)
    }

    func testLiveRequestFrame() {
        let f = OxyII.liveRequest(seq: 0)
        XCTAssertEqual(Array(f.prefix(7)), [0xA5, 0x04, 0xFB, 0x00, 0x00, 0x00, 0x00])
        XCTAssertEqual(f.count, 8)
        XCTAssertEqual(f[7], OxyII.crc8(Array(f.prefix(7))))
    }

    func testLiveRequestSeqIsEncoded() {
        XCTAssertEqual(OxyII.liveRequest(seq: 0x2A)[4], 0x2A)
    }

    func testForbiddenOpcodes() {
        for op: UInt8 in [0xE3, 0xEE, 0x00, 0x01, 0xF1, 0xFF, 0xC0] {
            XCTAssertThrowsError(try OxyII.encode(opcode: op, seq: 0), "0x\(String(op, radix: 16)) 必須被擋") { error in
                XCTAssertEqual(error as? OxyIIError, .forbiddenOpcode(op))
            }
        }
        XCTAssertNoThrow(try OxyII.encode(opcode: 0x04, seq: 1))
    }

    func testParseRealSample() {
        var a = FrameAssembler()
        let frames = a.feed(Self.replyFrame(payload: Self.samplePayload))
        XCTAssertEqual(frames.count, 1)
        XCTAssertEqual(frames.first?.opcode, 0x04)
        let r = RingReading.parse(livePayload: frames[0].payload)
        XCTAssertEqual(r, RingReading(state: 1, spo2: 98, motion: 45, heartRate: 88, battery: 77))
        XCTAssertEqual(r?.isWorn, true)
        XCTAssertEqual(r?.spo2Valid, true)
    }

    func testParseShortPayloadIsNil() {
        XCTAssertNil(RingReading.parse(livePayload: [UInt8](repeating: 0, count: 13)))
    }

    func testNotWornState() {
        var p = Self.samplePayload
        p[5] = 0
        p[6] = 0
        let r = RingReading.parse(livePayload: p)!
        XCTAssertFalse(r.isWorn)
        XCTAssertFalse(r.spo2Valid)
    }

    func testSpo2ValidityRange() {
        for (v, ok) in [(0, false), (49, false), (50, true), (100, true), (127, false), (255, false)] {
            XCTAssertEqual(RingReading(state: 1, spo2: v, motion: 0, heartRate: 80, battery: 50).spo2Valid, ok, "spo2 \(v)")
        }
    }

    func testSplitAcrossPackets() {
        let frame = Self.replyFrame(payload: Self.samplePayload)
        var a = FrameAssembler()
        var got: [OxyFrame] = []
        var i = 0
        while i < frame.count {
            got += a.feed(Array(frame[i..<min(i + 5, frame.count)]))
            if i + 5 < frame.count { XCTAssertTrue(got.isEmpty) }
            i += 5
        }
        XCTAssertEqual(got.count, 1)
    }

    func testResyncAfterGarbage() {
        let good = Self.replyFrame(payload: Self.samplePayload)
        let bad = Self.replyFrame(payload: Self.samplePayload, corruptCRC: true)
        var a = FrameAssembler()
        let frames = a.feed([0x00, 0x13, 0x37] + good + bad + good)
        XCTAssertEqual(frames.count, 2)
        XCTAssertEqual(a.badFrames, 1)
    }

    func testTwoFramesInOneNotification() {
        let good = Self.replyFrame(payload: Self.samplePayload)
        var a = FrameAssembler()
        XCTAssertEqual(a.feed(good + good).count, 2)
    }

    func testBadComplementIsRejected() {
        var f = Self.replyFrame(payload: Self.samplePayload)
        f[2] = 0x00
        f[f.count - 1] = OxyII.crc8(Array(f.dropLast()))
        var a = FrameAssembler()
        XCTAssertEqual(a.feed(f).count, 0)
        XCTAssertEqual(a.badFrames, 1)
    }
}
